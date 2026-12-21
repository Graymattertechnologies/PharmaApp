"""Business logic service for Module 4: Suppliers, Purchase Orders & Goods Receipt.

Adheres to:
- Router -> Service -> Repository -> Database modular-monolith pattern.
- Complete PO lifecycle (Create, Read, Update, Line-Item Management, Status Transitions, Goods Receipt).
- Real inventory integration via inventory_batches_stock_ledger.
- Strict validation for suppliers, medicines, quantities, rates, expiry dates.
- Full audit history and logical deletion.
"""

from datetime import date, datetime, timezone
import uuid
from typing import Any, Dict, List, Optional, Tuple
from fastapi import HTTPException, status

from app.common.exceptions import DatabaseNotConfiguredException
from app.modules.inventory_batches_stock_ledger.schemas import InwardItemInput, InwardStockRequest
from app.modules.inventory_batches_stock_ledger.service import InventoryService, is_date_expired
from app.modules.suppliers_purchase_orders.models import AuditFields, now_utc
from app.modules.suppliers_purchase_orders.repository import SupplierPORepository
from app.modules.suppliers_purchase_orders.schemas import (
    GoodsReceiptCreate,
    GoodsReceiptOut,
    POLineItem,
    POLineItemInput,
    POLineItemUpdate,
    PurchaseOrderCreate,
    PurchaseOrderOut,
    PurchaseOrderStatus,
    PurchaseOrderStatusUpdate,
    PurchaseOrderUpdate,
    ReceiptLineItemInput,
    StockTransactionRecord,
    SupplierCreate,
    SupplierOut,
    SupplierUpdate,
)


class InMemoryStore:
    """In-memory datastore for unit tests or environments where PostgreSQL is unconfigured."""

    def __init__(self):
        self.suppliers: dict[str, dict[str, Any]] = {}
        self.purchase_orders: dict[str, dict[str, Any]] = {}
        self.goods_receipts: dict[str, dict[str, Any]] = {}
        self.stock_transactions: list[dict[str, Any]] = []
        self.idempotency_keys: dict[str, dict[str, Any]] = {}
        self.counters: dict[str, int] = {
            "supplier_code": 100,
            "po_number": 101,
            "gr_number": 101,
        }

    def clear(self):
        self.suppliers.clear()
        self.purchase_orders.clear()
        self.goods_receipts.clear()
        self.stock_transactions.clear()
        self.idempotency_keys.clear()
        self.counters = {
            "supplier_code": 100,
            "po_number": 101,
            "gr_number": 101,
        }


# Global fallback store when db connection is None
fallback_store = InMemoryStore()


class SupplierPOService:
    def __init__(self, db: Any = None):
        if db is None:
            raise DatabaseNotConfiguredException()
        self.db = db
        self.repo = SupplierPORepository(db=db)
        self.inventory_service = InventoryService(db=db)

    # -------------------------------------------------------------------------
    # SUPPLIERS
    # -------------------------------------------------------------------------
    async def create_supplier(self, store_id: str, payload: SupplierCreate) -> SupplierOut:
        # Check code uniqueness if provided
        if payload.code:
            existing = await self.repo.get_supplier_by_code(store_id, payload.code)
            if existing:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail={"code": "DUPLICATE_SUPPLIER_CODE", "message": f"Supplier code {payload.code} already exists"},
                )
            code = payload.code
        else:
            code = await self.repo.next_free_supplier_code(store_id)

        now = now_utc()
        doc = payload.model_dump()
        doc["code"] = code
        doc["created_date"] = now
        doc["modified_date"] = now
        doc["is_deleted"] = False

        created = await self.repo.create_supplier(store_id, doc)
        return SupplierOut(**created)

    async def list_suppliers(
        self,
        store_id: str,
        active_only: bool = False,
        search: Optional[str] = None,
        skip: int = 0,
        limit: int = 100,
    ) -> List[SupplierOut]:
        docs = await self.repo.list_suppliers(store_id, active_only=active_only, search=search, skip=skip, limit=limit)
        return [SupplierOut(**d) for d in docs]

    async def get_supplier(self, store_id: str, supplier_id: str) -> SupplierOut:
        doc = await self.repo.get_supplier_by_id(store_id, supplier_id)
        if not doc:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "SUPPLIER_NOT_FOUND", "message": f"Supplier {supplier_id} not found"},
            )
        return SupplierOut(**doc)

    async def update_supplier(self, store_id: str, supplier_id: str, payload: SupplierUpdate) -> SupplierOut:
        existing = await self.repo.get_supplier_by_id(store_id, supplier_id)
        if not existing:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "SUPPLIER_NOT_FOUND", "message": f"Supplier {supplier_id} not found"},
            )

        updates = payload.model_dump(exclude_unset=True)
        updated = await self.repo.update_supplier(store_id, supplier_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to update supplier")
        return SupplierOut(**updated)

    async def delete_supplier(self, store_id: str, supplier_id: str, modified_by: str = "pharmacist") -> bool:
        existing = await self.repo.get_supplier_by_id(store_id, supplier_id)
        if not existing:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "SUPPLIER_NOT_FOUND", "message": f"Supplier {supplier_id} not found"},
            )

        # Check for active purchase order dependencies (Draft, Sent, Partially Received)
        active_orders = await self.repo.count_purchase_orders_for_supplier(
            store_id=store_id,
            supplier_id=supplier_id,
            active_only=True,
        )
        if active_orders > 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "SUPPLIER_HAS_ACTIVE_ORDERS",
                    "message": f"Cannot delete supplier '{existing.get('name', supplier_id)}'. There are {active_orders} active purchase order(s) associated with this distributor. Please cancel or fulfill pending orders before deleting.",
                },
            )

        success = await self.repo.delete_supplier(store_id, supplier_id, modified_by=modified_by)
        if not success:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail={"code": "DELETE_FAILED", "message": f"Failed to delete supplier {supplier_id}"},
            )
        return True

    # -------------------------------------------------------------------------
    # PURCHASE ORDERS
    # -------------------------------------------------------------------------
    async def create_purchase_order(self, store_id: str, payload: PurchaseOrderCreate) -> PurchaseOrderOut:
        # 1. Validate Supplier
        supplier = await self.repo.get_supplier_by_id(store_id, payload.supplier_id)
        if not supplier:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "INVALID_SUPPLIER", "message": f"Supplier '{payload.supplier_id}' does not exist"},
            )
        if not supplier.get("active", True):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "INACTIVE_SUPPLIER", "message": f"Supplier '{supplier.get('name')}' is inactive"},
            )

        # 2. Validate Items
        if not payload.items:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "EMPTY_ITEMS", "message": "Purchase order must contain at least one line item"},
            )

        processed_items: List[Dict[str, Any]] = []
        total_ordered = 0
        estimated_total = 0

        for item in payload.items:
            if not item.product_id or not item.product_id.strip():
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "INVALID_PRODUCT", "message": "product_id cannot be blank"},
                )
            if item.ordered_quantity <= 0:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "INVALID_QUANTITY", "message": f"Ordered quantity for {item.product_name} must be > 0"},
                )
            if item.unit_rate_paise < 0:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "INVALID_RATE", "message": f"Unit rate for {item.product_name} cannot be negative"},
                )

            line_total = item.ordered_quantity * item.unit_rate_paise
            total_ordered += item.ordered_quantity
            estimated_total += line_total

            item_dict = item.model_dump()
            item_dict["received_quantity"] = 0
            item_dict["line_total_paise"] = line_total
            processed_items.append(item_dict)

        # 3. Generate PO number
        po_number = await self.repo.get_next_sequence(store_id, "po_number", "PO-", 6)
        now = now_utc()

        po_doc = {
            "po_number": po_number,
            "supplier_id": payload.supplier_id,
            "supplier_name": supplier["name"],
            "status": PurchaseOrderStatus.DRAFT.value,
            "items": processed_items,
            "total_ordered_units": total_ordered,
            "total_received_units": 0,
            "estimated_total_paise": estimated_total,
            "notes": payload.notes,
            "expected_delivery_date": (
                payload.expected_delivery_date.isoformat() if payload.expected_delivery_date else None
            ),
            "sent_at": None,
            "created_by": payload.created_by or "pharmacist",
            "created_date": now,
            "modified_by": payload.created_by or "pharmacist",
            "modified_date": now,
            "is_deleted": False,
        }

        created = await self.repo.create_purchase_order(store_id, po_doc)

        # Record audit
        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=created["id"],
            action="PO_CREATED",
            previous_state=None,
            new_state=created,
            performed_by=payload.created_by or "pharmacist",
            notes="Purchase order created in Draft state",
        )

        return PurchaseOrderOut(**created)

    async def list_purchase_orders(
        self,
        store_id: str,
        status: Optional[str] = None,
        search: Optional[str] = None,
        skip: int = 0,
        limit: int = 100,
    ) -> List[PurchaseOrderOut]:
        docs = await self.repo.list_purchase_orders(store_id, status=status, search=search, skip=skip, limit=limit)
        return [PurchaseOrderOut(**d) for d in docs]

    async def get_purchase_order(self, store_id: str, po_id: str) -> PurchaseOrderOut:
        doc = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not doc:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "PO_NOT_FOUND", "message": f"Purchase order '{po_id}' not found"},
            )
        return PurchaseOrderOut(**doc)

    async def update_purchase_order(
        self,
        store_id: str,
        po_id: str,
        payload: PurchaseOrderUpdate,
    ) -> PurchaseOrderOut:
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "PO_NOT_FOUND", "message": f"Purchase order '{po_id}' not found"},
            )

        # Invariant: Only Draft orders can be updated freely
        if po["status"] != PurchaseOrderStatus.DRAFT.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_NOT_EDITABLE", "message": f"Cannot edit purchase order in '{po['status']}' state"},
            )

        updates: Dict[str, Any] = {"modified_by": payload.modified_by or "pharmacist"}

        if payload.supplier_id:
            supplier = await self.repo.get_supplier_by_id(store_id, payload.supplier_id)
            if not supplier or not supplier.get("active", True):
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail={"code": "INVALID_SUPPLIER", "message": "Selected supplier is not active or valid"},
                )
            updates["supplier_id"] = payload.supplier_id
            updates["supplier_name"] = supplier["name"]

        if payload.notes is not None:
            updates["notes"] = payload.notes

        if payload.expected_delivery_date is not None:
            updates["expected_delivery_date"] = payload.expected_delivery_date.isoformat()

        if payload.items is not None:
            if not payload.items:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "EMPTY_ITEMS", "message": "Purchase order must contain at least one line item"},
                )

            processed_items: List[Dict[str, Any]] = []
            total_ordered = 0
            estimated_total = 0

            for item in payload.items:
                if item.ordered_quantity <= 0 or item.unit_rate_paise < 0:
                    raise HTTPException(
                        status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                        detail={"code": "INVALID_ITEM", "message": "Quantities must be > 0 and rates >= 0"},
                    )
                line_total = item.ordered_quantity * item.unit_rate_paise
                total_ordered += item.ordered_quantity
                estimated_total += line_total

                item_dict = item.model_dump()
                item_dict["received_quantity"] = 0
                item_dict["line_total_paise"] = line_total
                processed_items.append(item_dict)

            updates["items"] = processed_items
            updates["total_ordered_units"] = total_ordered
            updates["estimated_total_paise"] = estimated_total

        updated = await self.repo.update_purchase_order(store_id, po_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to update purchase order")

        # Audit
        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="PO_UPDATED",
            previous_state=po,
            new_state=updated,
            performed_by=payload.modified_by or "pharmacist",
            notes="Updated purchase order details",
        )

        return PurchaseOrderOut(**updated)

    async def update_po_status(
        self,
        store_id: str,
        po_id: str,
        payload: PurchaseOrderStatusUpdate,
    ) -> PurchaseOrderOut:
        """Explicit status transition validation."""
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "PO_NOT_FOUND", "message": f"Purchase order '{po_id}' not found"},
            )

        current_status = po["status"]
        target_status = payload.status.value

        if current_status == target_status:
            return PurchaseOrderOut(**po)

        # Validation rules:
        if current_status == PurchaseOrderStatus.CANCELLED.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_ALREADY_CANCELLED", "message": "Cannot modify a cancelled purchase order"},
            )

        if current_status == PurchaseOrderStatus.RECEIVED.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_ALREADY_RECEIVED", "message": "Cannot change status of a fully received order"},
            )

        if target_status == PurchaseOrderStatus.SENT.value:
            return await self.send_purchase_order(store_id, po_id)

        if target_status == PurchaseOrderStatus.CANCELLED.value:
            return await self.cancel_purchase_order(store_id, po_id)

        # Draft, Partially Received and Received follow from the order's items
        # and goods receipts; setting them by hand would skip the stock entry.
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_TRANSITION",
                "message": f"An order cannot be set to '{target_status}' directly; record a goods receipt instead",
            },
        )

    async def send_purchase_order(self, store_id: str, po_id: str) -> PurchaseOrderOut:
        """Transition DRAFT purchase order to SENT state."""
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "PO_NOT_FOUND", "message": f"Purchase order '{po_id}' not found"},
            )

        if po["status"] != PurchaseOrderStatus.DRAFT.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "INVALID_TRANSITION", "message": f"Only Draft purchase orders can be Sent (current: {po['status']})"},
            )

        now = now_utc()
        updates = {
            "status": PurchaseOrderStatus.SENT.value,
            "sent_at": now,
            "modified_date": now,
        }
        updated = await self.repo.update_purchase_order(store_id, po_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to send purchase order")

        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="PO_SENT",
            previous_state=po,
            new_state=updated,
            performed_by="pharmacist",
            notes="Order transitioned from Draft to Sent (awaiting supplier delivery)",
        )

        return PurchaseOrderOut(**updated)

    async def cancel_purchase_order(self, store_id: str, po_id: str) -> PurchaseOrderOut:
        """Cancel purchase order before any goods receipts have been recorded."""
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "PO_NOT_FOUND", "message": f"Purchase order '{po_id}' not found"},
            )

        if po["status"] == PurchaseOrderStatus.CANCELLED.value:
            return PurchaseOrderOut(**po)

        # Invariant: Cannot cancel if any goods have been received
        if po.get("total_received_units", 0) > 0:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_HAS_RECEIPTS", "message": "Cannot cancel purchase order after goods receipts have been posted"},
            )

        receipts = await self.repo.list_goods_receipts(store_id, po_id=po_id, limit=1)
        if receipts:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_HAS_RECEIPTS", "message": "Cannot cancel purchase order after goods receipts have been posted"},
            )

        now = now_utc()
        updates = {
            "status": PurchaseOrderStatus.CANCELLED.value,
            "modified_date": now,
        }
        updated = await self.repo.update_purchase_order(store_id, po_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to cancel purchase order")

        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="PO_CANCELLED",
            previous_state=po,
            new_state=updated,
            performed_by="pharmacist",
            notes="Purchase order cancelled",
        )

        return PurchaseOrderOut(**updated)

    # -------------------------------------------------------------------------
    # LINE ITEM MANAGEMENT
    # -------------------------------------------------------------------------
    async def add_line_item(
        self,
        store_id: str,
        po_id: str,
        item: POLineItemInput,
        performed_by: str = "pharmacist",
    ) -> PurchaseOrderOut:
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(status_code=404, detail="Purchase order not found")

        if po["status"] != PurchaseOrderStatus.DRAFT.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_NOT_DRAFT", "message": "Items can only be added to Draft purchase orders"},
            )

        if item.ordered_quantity <= 0 or item.unit_rate_paise < 0:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "INVALID_ITEM", "message": "Ordered quantity must be > 0 and unit rate >= 0"},
            )

        items = list(po.get("items", []))
        line_total = item.ordered_quantity * item.unit_rate_paise
        item_dict = item.model_dump()
        item_dict["received_quantity"] = 0
        item_dict["line_total_paise"] = line_total
        items.append(item_dict)

        total_ordered = sum(i["ordered_quantity"] for i in items)
        estimated_total = sum(i["line_total_paise"] for i in items)

        updates = {
            "items": items,
            "total_ordered_units": total_ordered,
            "estimated_total_paise": estimated_total,
            "modified_by": performed_by,
        }
        updated = await self.repo.update_purchase_order(store_id, po_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to add line item")

        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="ITEM_ADDED",
            previous_state=po,
            new_state=updated,
            performed_by=performed_by,
            notes=f"Added item {item.product_name} ({item.ordered_quantity} {item.unit})",
        )

        return PurchaseOrderOut(**updated)

    async def update_line_item(
        self,
        store_id: str,
        po_id: str,
        item_index: int,
        item_update: POLineItemUpdate,
        performed_by: str = "pharmacist",
    ) -> PurchaseOrderOut:
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(status_code=404, detail="Purchase order not found")

        if po["status"] != PurchaseOrderStatus.DRAFT.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_NOT_DRAFT", "message": "Items can only be modified on Draft purchase orders"},
            )

        items = list(po.get("items", []))
        if item_index < 0 or item_index >= len(items):
            raise HTTPException(status_code=404, detail=f"Item index {item_index} out of range")

        curr = items[item_index]
        if item_update.product_name:
            curr["product_name"] = item_update.product_name
        if item_update.ordered_quantity is not None:
            if item_update.ordered_quantity <= 0:
                raise HTTPException(status_code=422, detail="Quantity must be > 0")
            curr["ordered_quantity"] = item_update.ordered_quantity
        if item_update.unit:
            curr["unit"] = item_update.unit
        if item_update.unit_rate_paise is not None:
            if item_update.unit_rate_paise < 0:
                raise HTTPException(status_code=422, detail="Rate cannot be negative")
            curr["unit_rate_paise"] = item_update.unit_rate_paise
        if item_update.batch_id is not None:
            curr["batch_id"] = item_update.batch_id

        curr["line_total_paise"] = curr["ordered_quantity"] * curr["unit_rate_paise"]
        items[item_index] = curr

        total_ordered = sum(i["ordered_quantity"] for i in items)
        estimated_total = sum(i["line_total_paise"] for i in items)

        updates = {
            "items": items,
            "total_ordered_units": total_ordered,
            "estimated_total_paise": estimated_total,
            "modified_by": performed_by,
        }
        updated = await self.repo.update_purchase_order(store_id, po_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to update line item")

        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="ITEM_UPDATED",
            previous_state=po,
            new_state=updated,
            performed_by=performed_by,
            notes=f"Updated item at index {item_index}",
        )

        return PurchaseOrderOut(**updated)

    async def remove_line_item(
        self,
        store_id: str,
        po_id: str,
        item_index: int,
        performed_by: str = "pharmacist",
    ) -> PurchaseOrderOut:
        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(status_code=404, detail="Purchase order not found")

        if po["status"] != PurchaseOrderStatus.DRAFT.value:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "PO_NOT_DRAFT", "message": "Items can only be removed from Draft purchase orders"},
            )

        items = list(po.get("items", []))
        if len(items) <= 1:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={"code": "CANNOT_REMOVE_LAST_ITEM", "message": "Purchase order must contain at least one line item"},
            )

        if item_index < 0 or item_index >= len(items):
            raise HTTPException(status_code=404, detail=f"Item index {item_index} out of range")

        removed = items.pop(item_index)
        total_ordered = sum(i["ordered_quantity"] for i in items)
        estimated_total = sum(i["line_total_paise"] for i in items)

        updates = {
            "items": items,
            "total_ordered_units": total_ordered,
            "estimated_total_paise": estimated_total,
            "modified_by": performed_by,
        }
        updated = await self.repo.update_purchase_order(store_id, po_id, updates)
        if not updated:
            raise HTTPException(status_code=500, detail="Failed to remove line item")

        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="ITEM_REMOVED",
            previous_state=po,
            new_state=updated,
            performed_by=performed_by,
            notes=f"Removed item {removed.get('product_name')}",
        )

        return PurchaseOrderOut(**updated)

    async def list_po_audits(self, store_id: str, po_id: str) -> List[Dict[str, Any]]:
        return await self.repo.list_po_audits(store_id, po_id)

    # -------------------------------------------------------------------------
    # GOODS RECEIPT & STOCK INWARD
    # -------------------------------------------------------------------------
    async def record_goods_receipt(
        self,
        store_id: str,
        po_id: str,
        payload: GoodsReceiptCreate,
        idempotency_key: Optional[str] = None,
    ) -> Tuple[GoodsReceiptOut, bool]:
        """Physically verify and post goods receipt."""
        # Check idempotency first
        if idempotency_key:
            cached = await self.repo.get_idempotency_record(store_id, idempotency_key)
            if cached:
                return GoodsReceiptOut(**cached), False

        po = await self.repo.get_purchase_order_by_id(store_id, po_id)
        if not po:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail={"code": "PO_NOT_FOUND", "message": f"Purchase order '{po_id}' not found"},
            )

        # Invariant: PO must be Sent or Partially Received
        if po["status"] not in [PurchaseOrderStatus.SENT.value, PurchaseOrderStatus.PARTIALLY_RECEIVED.value]:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_PO_STATE",
                    "message": f"Cannot receive stock against PO in '{po['status']}' state. PO must be 'Sent' or 'Partially Received'.",
                },
            )

        # Invariant: Mandatory verified_by
        if not payload.verified_by or not payload.verified_by.strip():
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "MISSING_VERIFICATION", "message": "Pharmacist physical verification ('verified_by') is mandatory"},
            )

        stock_movements: List[StockTransactionRecord] = []
        inward_items: List[InwardItemInput] = []

        # A line without a unit was counted in the unit it was ordered in.
        ordered_units = {str(it.get("product_id")): it.get("unit") for it in po.get("items", [])}
        for item in payload.items:
            item.unit = (item.unit or "").strip() or ordered_units.get(item.product_id)

        # Each line must be on this order, and together with what already came
        # it must not go over the quantity ordered.
        still_due: Dict[str, int] = {}
        names: Dict[str, str] = {}
        for it in po.get("items", []):
            pid = str(it.get("product_id"))
            still_due[pid] = still_due.get(pid, 0) + max(
                0, int(it.get("ordered_quantity", 0)) - int(it.get("received_quantity", 0))
            )
            names[pid] = str(it.get("product_name") or pid)
        receiving_now: Dict[str, int] = {}
        for item in payload.items:
            pid = str(item.product_id)
            if pid not in still_due:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "ITEM_NOT_ON_PO", "message": f"{item.product_name} is not on purchase order {po['po_number']}"},
                )
            receiving_now[pid] = receiving_now.get(pid, 0) + item.received_now
        for pid, qty in receiving_now.items():
            if qty > still_due[pid]:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={
                        "code": "OVER_RECEIPT",
                        "message": f"Only {still_due[pid]} of {names[pid]} is still due on this order; {qty} cannot be received",
                    },
                )

        # Validate line items
        for item in payload.items:
            if not item.batch_number or not item.batch_number.strip():
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "MISSING_BATCH", "message": f"Physical batch number is mandatory for {item.product_name}"},
                )

            if is_date_expired(item.expiry_date):
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "EXPIRED_MEDICINE", "message": f"Medicine {item.product_name} with expiry {item.expiry_date} is already expired"},
                )

            accepted_quantity = item.received_now - item.damaged_or_short
            if accepted_quantity > 0:
                tx_id = f"tx-grn-{uuid.uuid4().hex[:8]}"
                stock_movements.append(
                    StockTransactionRecord(
                        transaction_id=tx_id,
                        product_id=item.product_id,
                        product_name=item.product_name,
                        batch_number=item.batch_number,
                        expiry_date=item.expiry_date,
                        quantity=accepted_quantity,
                        unit=item.unit or "unit",
                        movement_type="GOODS_RECEIPT_IN",
                    )
                )
                inward_items.append(
                    InwardItemInput(
                        product_id=item.product_id,
                        product_name=item.product_name,
                        quantity_entered=item.received_now,
                        unit_entered=item.unit,
                        damaged_or_short=item.damaged_or_short,
                        batch_number=item.batch_number,
                        expiry_date=item.expiry_date,
                        supplier_name=po["supplier_name"],
                    )
                )

        # Numbered only once every check has passed, so a rejected receipt
        # leaves no gap in the GRN numbers.
        receipt_number = await self.repo.get_next_sequence(store_id, "gr_number", "GRN-", 6)

        # Post accepted items to authoritative inventory service
        if inward_items:
            inward_req = InwardStockRequest(
                source_type="GOODS_RECEIPT",
                source_id=po_id,
                source_number=receipt_number,
                verified_by=payload.verified_by,
                items=inward_items,
                idempotency_key=idempotency_key,
            )
            await self.inventory_service.receive_stock(store_id, inward_req)

        # Update PO line item received quantities
        po_items = list(po.get("items", []))
        total_received = po.get("total_received_units", 0)

        for rec_item in payload.items:
            for po_item in po_items:
                if po_item["product_id"] == rec_item.product_id:
                    po_item["received_quantity"] = po_item.get("received_quantity", 0) + rec_item.received_now
                    if rec_item.batch_number and not po_item.get("batch_id"):
                        po_item["batch_id"] = rec_item.batch_number
                    total_received += rec_item.received_now
                    break

        # Determine new status: Received if all lines met, else Partially Received
        all_fulfilled = all(item.get("received_quantity", 0) >= item.get("ordered_quantity", 0) for item in po_items)
        new_status = PurchaseOrderStatus.RECEIVED.value if all_fulfilled else PurchaseOrderStatus.PARTIALLY_RECEIVED.value

        now = now_utc()
        po_updates = {
            "items": po_items,
            "total_received_units": total_received,
            "status": new_status,
            "modified_date": now,
        }
        await self.repo.update_purchase_order(store_id, po_id, po_updates)

        receipt_doc = {
            "receipt_number": receipt_number,
            "po_id": po_id,
            "po_number": po["po_number"],
            "invoice_number": payload.invoice_number,
            "invoice_date": payload.invoice_date.isoformat() if payload.invoice_date else None,
            "verified_by": payload.verified_by,
            "items_received": [it.model_dump() for it in payload.items],
            "stock_movements": [sm.model_dump() for sm in stock_movements],
            "po_status_after_receipt": new_status,
            "notes": payload.notes,
            "created_by": payload.created_by or "pharmacist",
            "created_date": now,
            "modified_by": payload.created_by or "pharmacist",
            "modified_date": now,
            "is_deleted": False,
        }
        created_receipt = await self.repo.create_goods_receipt(store_id, receipt_doc)

        # Record audit
        await self.repo.record_po_audit(
            store_id=store_id,
            po_id=po_id,
            action="RECEIPT_RECORDED",
            previous_state=po,
            new_state=po_updates,
            performed_by=payload.verified_by,
            notes=f"Recorded receipt {receipt_number}; PO status now {new_status}",
        )

        receipt_out = GoodsReceiptOut(**created_receipt)

        # Add what was received to the supplier's ledger (what the shop owes).
        if inward_items:
            from app.modules.supplier_ledger.posting import post_bill_to_ledger

            rates = {str(it.get("product_id")): int(it.get("unit_rate_paise") or 0) for it in po.get("items", [])}
            amount = sum(
                max(0, it.received_now - it.damaged_or_short) * rates.get(str(it.product_id), 0)
                for it in payload.items
            ) / 100
            await post_bill_to_ledger(
                None,
                self.db,
                store_id=store_id,
                supplier_id=str(po.get("supplier_id") or "") or None,
                supplier_name=str(po.get("supplier_name") or ""),
                bill_id=receipt_number,
                bill_number=payload.invoice_number or receipt_number,
                bill_date=payload.invoice_date,
                amount=amount,
                notes=f"Goods received {receipt_number} against {po['po_number']}",
                actor=payload.created_by or "pharmacist",
            )

        if idempotency_key:
            await self.repo.save_idempotency_record(store_id, idempotency_key, receipt_out.model_dump(mode="json"))

        return receipt_out, True

    async def list_goods_receipts(self, store_id: str, po_id: Optional[str] = None) -> List[GoodsReceiptOut]:
        docs = await self.repo.list_goods_receipts(store_id, po_id=po_id)
        return [GoodsReceiptOut(**d) for d in docs]


__all__ = [
    "InMemoryStore",
    "SupplierPOService",
    "fallback_store",
]
