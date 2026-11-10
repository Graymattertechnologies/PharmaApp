"""Thin FastAPI router for Module 4: Suppliers, Purchase Orders & Goods Receipt.

Routes delegate all business logic to SupplierPOService and persistence to SupplierPORepository.
"""

from typing import List, Optional
from fastapi import APIRouter, Depends, Header, Query, Request, Response, status

from app.common.auth import get_current_user, verify_store_access
from app.modules.suppliers_purchase_orders.schemas import (
    GoodsReceiptCreate,
    GoodsReceiptOut,
    POLineItemInput,
    POLineItemUpdate,
    PurchaseOrderCreate,
    PurchaseOrderOut,
    PurchaseOrderStatusUpdate,
    PurchaseOrderUpdate,
    SupplierCreate,
    SupplierOut,
    SupplierUpdate,
)
from app.modules.suppliers_purchase_orders.service import SupplierPOService

router = APIRouter(prefix="/stores/{store_id}", tags=["Suppliers & Purchase Orders (Module 4)"])


def get_service(request: Request) -> SupplierPOService:
    db = getattr(request.app.state, "db", None)
    return SupplierPOService(db=db)


# -----------------------------------------------------------------------------
# SUPPLIERS
# -----------------------------------------------------------------------------
@router.post("/suppliers", response_model=SupplierOut, status_code=status.HTTP_201_CREATED)
async def create_supplier(
    store_id: str,
    payload: SupplierCreate,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> SupplierOut:
    """Create a new medicine distributor/supplier for the store."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.create_supplier(store_id, payload)


@router.get("/suppliers", response_model=List[SupplierOut])
async def list_suppliers(
    store_id: str,
    request: Request,
    active_only: bool = Query(False, description="Filter for active suppliers only"),
    search: Optional[str] = Query(None, description="Search by name, code, or phone"),
    skip: int = Query(0, ge=0),
    limit: int = Query(100, ge=1, le=500),
    current_user: dict = Depends(get_current_user),
) -> List[SupplierOut]:
    """List all registered suppliers for the store."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.list_suppliers(store_id, active_only=active_only, search=search, skip=skip, limit=limit)


@router.get("/suppliers/{supplier_id}", response_model=SupplierOut)
async def get_supplier(
    store_id: str,
    supplier_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> SupplierOut:
    """Get single supplier by ID."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.get_supplier(store_id, supplier_id)


@router.patch("/suppliers/{supplier_id}", response_model=SupplierOut)
async def update_supplier(
    store_id: str,
    supplier_id: str,
    payload: SupplierUpdate,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> SupplierOut:
    """Update supplier contact, payment terms, or active status."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.update_supplier(store_id, supplier_id, payload)


@router.delete("/suppliers/{supplier_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_supplier(
    store_id: str,
    supplier_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> None:
    """Soft-delete supplier (logical deletion) with dependency validation."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    username = current_user.get("username", "pharmacist") if isinstance(current_user, dict) else "pharmacist"
    await service.delete_supplier(store_id, supplier_id, modified_by=username)


# -----------------------------------------------------------------------------
# PURCHASE ORDERS
# -----------------------------------------------------------------------------
@router.post("/purchase-orders", response_model=PurchaseOrderOut, status_code=status.HTTP_201_CREATED)
async def create_purchase_order(
    store_id: str,
    payload: PurchaseOrderCreate,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Create a purchase order in DRAFT status."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.create_purchase_order(store_id, payload)


@router.get("/purchase-orders", response_model=List[PurchaseOrderOut])
async def list_purchase_orders(
    store_id: str,
    request: Request,
    status_filter: Optional[str] = Query(None, alias="status", description="Filter by status (Draft, Sent, etc.)"),
    search: Optional[str] = Query(None, description="Search by PO number or supplier name"),
    skip: int = Query(0, ge=0),
    limit: int = Query(100, ge=1, le=500),
    current_user: dict = Depends(get_current_user),
) -> List[PurchaseOrderOut]:
    """List purchase orders for the store."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.list_purchase_orders(store_id, status=status_filter, search=search, skip=skip, limit=limit)


@router.get("/purchase-orders/{po_id}", response_model=PurchaseOrderOut)
async def get_purchase_order(
    store_id: str,
    po_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Get purchase order details including item progress."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.get_purchase_order(store_id, po_id)


@router.patch("/purchase-orders/{po_id}", response_model=PurchaseOrderOut)
async def update_purchase_order(
    store_id: str,
    po_id: str,
    payload: PurchaseOrderUpdate,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Update purchase order notes, supplier, or items (Draft only)."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.update_purchase_order(store_id, po_id, payload)


@router.patch("/purchase-orders/{po_id}/status", response_model=PurchaseOrderOut)
async def update_po_status(
    store_id: str,
    po_id: str,
    payload: PurchaseOrderStatusUpdate,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Transition purchase order status with validation."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.update_po_status(store_id, po_id, payload)


@router.post("/purchase-orders/{po_id}/send", response_model=PurchaseOrderOut)
async def send_purchase_order(
    store_id: str,
    po_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Transition DRAFT purchase order to SENT state (awaiting delivery). Does NOT alter stock."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.send_purchase_order(store_id, po_id)


@router.post("/purchase-orders/{po_id}/cancel", response_model=PurchaseOrderOut)
async def cancel_purchase_order(
    store_id: str,
    po_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Cancel purchase order before any goods receipts have been posted."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.cancel_purchase_order(store_id, po_id)


# -----------------------------------------------------------------------------
# PURCHASE ORDER LINE ITEMS
# -----------------------------------------------------------------------------
@router.post("/purchase-orders/{po_id}/items", response_model=PurchaseOrderOut)
async def add_po_line_item(
    store_id: str,
    po_id: str,
    payload: POLineItemInput,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Add a new line item to a draft purchase order."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.add_line_item(store_id, po_id, payload)


@router.patch("/purchase-orders/{po_id}/items/{item_index}", response_model=PurchaseOrderOut)
async def update_po_line_item(
    store_id: str,
    po_id: str,
    item_index: int,
    payload: POLineItemUpdate,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Update a line item in a draft purchase order."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.update_line_item(store_id, po_id, item_index, payload)


@router.delete("/purchase-orders/{po_id}/items/{item_index}", response_model=PurchaseOrderOut)
async def remove_po_line_item(
    store_id: str,
    po_id: str,
    item_index: int,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> PurchaseOrderOut:
    """Remove a line item from a draft purchase order."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.remove_line_item(store_id, po_id, item_index)


@router.get("/purchase-orders/{po_id}/audit-history")
async def get_po_audit_history(
    store_id: str,
    po_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> list:
    """Retrieve full audit history for a purchase order."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.list_po_audits(store_id, po_id)


# -----------------------------------------------------------------------------
# GOODS RECEIPT & STOCK INWARD
# -----------------------------------------------------------------------------
@router.post(
    "/purchase-orders/{po_id}/receipts",
    response_model=GoodsReceiptOut,
    status_code=status.HTTP_201_CREATED,
)
async def record_goods_receipt(
    store_id: str,
    po_id: str,
    payload: GoodsReceiptCreate,
    request: Request,
    response: Response,
    idempotency_key: Optional[str] = Header(None, alias="Idempotency-Key"),
    current_user: dict = Depends(get_current_user),
) -> GoodsReceiptOut:
    """Physically verify and post goods receipt."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    result, is_created = await service.record_goods_receipt(
        store_id=store_id,
        po_id=po_id,
        payload=payload,
        idempotency_key=idempotency_key,
    )
    if not is_created:
        response.status_code = status.HTTP_200_OK
    return result


@router.get("/purchase-orders/{po_id}/receipts", response_model=List[GoodsReceiptOut])
async def list_po_receipts(
    store_id: str,
    po_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> List[GoodsReceiptOut]:
    """List historical goods receipts recorded against a purchase order."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.list_goods_receipts(store_id, po_id=po_id)


@router.get("/goods-receipts", response_model=List[GoodsReceiptOut])
async def list_all_goods_receipts(
    store_id: str,
    request: Request,
    current_user: dict = Depends(get_current_user),
) -> List[GoodsReceiptOut]:
    """List all historical goods receipts for the store."""
    verify_store_access(store_id, current_user)
    service = get_service(request)
    return await service.list_goods_receipts(store_id)
