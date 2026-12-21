"""Repository layer for Module 4: Suppliers, Purchase Orders & Goods Receipt.

Contains all persistence and database query logic for collections:
- suppliers
- purchase_orders
- goods_receipts
- purchase_order_audits
- counters
- idempotency_records

Enforces:
- Logical deletion (is_deleted: True)
- Audit fields on all records (created_date, modified_date, store_id)
- Store-scoping
- Idempotency records
- Purchase order audit history
"""

from datetime import datetime, timezone
from typing import Any, Dict, List, Optional
import uuid

from app.common.exceptions import DatabaseNotConfiguredException


def _now() -> datetime:
    return datetime.now(timezone.utc)


class SupplierPORepository:
    def __init__(self, db: Any = None):
        self.db = db

    def _ensure_db(self) -> Any:
        if self.db is None:
            raise DatabaseNotConfiguredException()
        return self.db

    # -------------------------------------------------------------------------
    # SEQUENCE COUNTERS
    # -------------------------------------------------------------------------
    async def get_next_sequence(self, store_id: str, sequence_name: str, prefix: str, padding: int = 6) -> str:
        db = self._ensure_db()
        counter_id = f"{store_id}_{sequence_name}"
        res = await db.counters.find_one_and_update(
            {"_id": counter_id},
            {"$inc": {"seq": 1}},
            upsert=True,
            return_document=True,
        )
        val = res["seq"] if res else 1
        return f"{prefix}{str(val).zfill(padding)}"

    async def next_free_supplier_code(self, store_id: str) -> str:
        """Next SUP- code that no supplier of the shop already has.

        Suppliers added without the counter (seeded or imported) would
        otherwise get a code that is already in use.
        """
        for _ in range(1000):
            code = await self.get_next_sequence(store_id, "supplier_code", "SUP-", 6)
            if not await self.get_supplier_by_code(store_id, code):
                return code
        return f"SUP-{uuid.uuid4().hex[:6].upper()}"

    # -------------------------------------------------------------------------
    # SUPPLIERS
    # -------------------------------------------------------------------------
    async def create_supplier(self, store_id: str, supplier_doc: Dict[str, Any]) -> Dict[str, Any]:
        db = self._ensure_db()
        now = _now()
        supplier_doc["store_id"] = store_id
        if "id" not in supplier_doc or not supplier_doc["id"]:
            supplier_doc["id"] = f"sup-{uuid.uuid4().hex[:8]}"
        if "created_by" not in supplier_doc:
            supplier_doc["created_by"] = "system"
        if "created_date" not in supplier_doc:
            supplier_doc["created_date"] = now
        if "modified_by" not in supplier_doc:
            supplier_doc["modified_by"] = supplier_doc["created_by"]
        if "modified_date" not in supplier_doc:
            supplier_doc["modified_date"] = now
        supplier_doc["is_deleted"] = False

        doc_to_save = dict(supplier_doc)
        doc_to_save["_id"] = supplier_doc["id"]
        await db.suppliers.insert_one(doc_to_save)
        return supplier_doc

    async def get_supplier_by_id(self, store_id: str, supplier_id: str) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        doc = await db.suppliers.find_one({
            "store_id": store_id,
            "$or": [{"id": supplier_id}, {"_id": supplier_id}],
            "is_deleted": {"$ne": True},
        })
        if doc:
            doc.pop("_id", None)
        return doc

    async def get_supplier_by_code(self, store_id: str, code: str) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        doc = await db.suppliers.find_one({
            "store_id": store_id,
            "code": code,
            "is_deleted": {"$ne": True},
        })
        if doc:
            doc.pop("_id", None)
        return doc

    async def list_suppliers(
        self,
        store_id: str,
        active_only: bool = False,
        search: Optional[str] = None,
        skip: int = 0,
        limit: int = 100,
    ) -> List[Dict[str, Any]]:
        db = self._ensure_db()
        query: Dict[str, Any] = {"store_id": store_id, "is_deleted": {"$ne": True}}
        if active_only:
            query["active"] = True
        if search:
            query["$or"] = [
                {"name": {"$regex": search, "$options": "i"}},
                {"code": {"$regex": search, "$options": "i"}},
                {"phone": {"$regex": search, "$options": "i"}},
            ]
        cursor = db.suppliers.find(query).skip(skip).limit(limit).sort("created_date", -1)
        results = []
        async for doc in cursor:
            doc.pop("_id", None)
            results.append(doc)
        return results

    async def update_supplier(self, store_id: str, supplier_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        updates["modified_date"] = _now()
        res = await db.suppliers.find_one_and_update(
            {
                "store_id": store_id,
                "$or": [{"id": supplier_id}, {"_id": supplier_id}],
                "is_deleted": {"$ne": True},
            },
            {"$set": updates},
            return_document=True,
        )
        if res:
            res.pop("_id", None)
        return res

    async def delete_supplier(self, store_id: str, supplier_id: str, modified_by: str = "system") -> bool:
        """Soft delete supplier record."""
        updates = {
            "is_deleted": True,
            "active": False,
            "modified_by": modified_by,
            "modified_date": _now(),
        }
        res = await self.update_supplier(store_id, supplier_id, updates)
        return res is not None

    # -------------------------------------------------------------------------
    # PURCHASE ORDERS
    # -------------------------------------------------------------------------
    async def create_purchase_order(self, store_id: str, po_doc: Dict[str, Any]) -> Dict[str, Any]:
        db = self._ensure_db()
        now = _now()
        po_doc["store_id"] = store_id
        if "id" not in po_doc or not po_doc["id"]:
            po_doc["id"] = f"po-{uuid.uuid4().hex[:8]}"
        if "created_by" not in po_doc:
            po_doc["created_by"] = "system"
        if "created_date" not in po_doc:
            po_doc["created_date"] = now
        if "modified_by" not in po_doc:
            po_doc["modified_by"] = po_doc["created_by"]
        if "modified_date" not in po_doc:
            po_doc["modified_date"] = now
        po_doc["is_deleted"] = False

        doc_to_save = dict(po_doc)
        doc_to_save["_id"] = po_doc["id"]
        await db.purchase_orders.insert_one(doc_to_save)
        return po_doc

    async def get_purchase_order_by_id(self, store_id: str, po_id: str) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        doc = await db.purchase_orders.find_one({
            "store_id": store_id,
            "$or": [{"id": po_id}, {"_id": po_id}],
            "is_deleted": {"$ne": True},
        })
        if doc:
            doc.pop("_id", None)
        return doc

    async def get_purchase_order_by_number(self, store_id: str, po_number: str) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        doc = await db.purchase_orders.find_one({
            "store_id": store_id,
            "po_number": po_number,
            "is_deleted": {"$ne": True},
        })
        if doc:
            doc.pop("_id", None)
        return doc

    async def list_purchase_orders(
        self,
        store_id: str,
        status: Optional[str] = None,
        search: Optional[str] = None,
        skip: int = 0,
        limit: int = 100,
    ) -> List[Dict[str, Any]]:
        db = self._ensure_db()
        query: Dict[str, Any] = {"store_id": store_id, "is_deleted": {"$ne": True}}
        if status:
            query["status"] = status
        if search:
            query["$or"] = [
                {"po_number": {"$regex": search, "$options": "i"}},
                {"supplier_name": {"$regex": search, "$options": "i"}},
            ]
        cursor = db.purchase_orders.find(query).skip(skip).limit(limit).sort("created_date", -1)
        results = []
        async for doc in cursor:
            doc.pop("_id", None)
            results.append(doc)
        return results

    async def count_purchase_orders(
        self,
        store_id: str,
        status: Optional[str] = None,
        search: Optional[str] = None,
        supplier_id: Optional[str] = None,
        statuses: Optional[List[str]] = None,
    ) -> int:
        db = self._ensure_db()
        query: Dict[str, Any] = {"store_id": store_id, "is_deleted": {"$ne": True}}
        if supplier_id:
            query["supplier_id"] = supplier_id
        if status:
            query["status"] = status
        elif statuses:
            query["status"] = {"$in": statuses}
        if search:
            query["$or"] = [
                {"po_number": {"$regex": search, "$options": "i"}},
                {"supplier_name": {"$regex": search, "$options": "i"}},
            ]
        return await db.purchase_orders.count_documents(query)

    async def count_purchase_orders_for_supplier(
        self,
        store_id: str,
        supplier_id: str,
        active_only: bool = False,
    ) -> int:
        """Count purchase orders linked to a supplier, optionally filtering for active orders."""
        if active_only:
            active_statuses = ["Draft", "Sent", "Partially Received"]
            return await self.count_purchase_orders(
                store_id=store_id,
                supplier_id=supplier_id,
                statuses=active_statuses,
            )
        return await self.count_purchase_orders(
            store_id=store_id,
            supplier_id=supplier_id,
        )

    async def update_purchase_order(self, store_id: str, po_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        updates["modified_date"] = _now()
        res = await db.purchase_orders.find_one_and_update(
            {
                "store_id": store_id,
                "$or": [{"id": po_id}, {"_id": po_id}],
                "is_deleted": {"$ne": True},
            },
            {"$set": updates},
            return_document=True,
        )
        if res:
            res.pop("_id", None)
        return res

    async def delete_purchase_order(self, store_id: str, po_id: str, modified_by: str = "system") -> bool:
        """Soft delete PO record."""
        updates = {
            "is_deleted": True,
            "modified_by": modified_by,
            "modified_date": _now(),
        }
        res = await self.update_purchase_order(store_id, po_id, updates)
        return res is not None

    # -------------------------------------------------------------------------
    # GOODS RECEIPTS
    # -------------------------------------------------------------------------
    async def create_goods_receipt(self, store_id: str, receipt_doc: Dict[str, Any]) -> Dict[str, Any]:
        db = self._ensure_db()
        now = _now()
        receipt_doc["store_id"] = store_id
        if "id" not in receipt_doc or not receipt_doc["id"]:
            receipt_doc["id"] = f"gr-{uuid.uuid4().hex[:8]}"
        if "created_by" not in receipt_doc:
            receipt_doc["created_by"] = "system"
        if "created_date" not in receipt_doc:
            receipt_doc["created_date"] = now
        if "modified_by" not in receipt_doc:
            receipt_doc["modified_by"] = receipt_doc["created_by"]
        if "modified_date" not in receipt_doc:
            receipt_doc["modified_date"] = now
        receipt_doc["is_deleted"] = False

        doc_to_save = dict(receipt_doc)
        doc_to_save["_id"] = receipt_doc["id"]
        await db.goods_receipts.insert_one(doc_to_save)
        return receipt_doc

    async def list_goods_receipts(
        self,
        store_id: str,
        po_id: Optional[str] = None,
        skip: int = 0,
        limit: int = 100,
    ) -> List[Dict[str, Any]]:
        db = self._ensure_db()
        query: Dict[str, Any] = {"store_id": store_id, "is_deleted": {"$ne": True}}
        if po_id:
            query["po_id"] = po_id
        cursor = db.goods_receipts.find(query).skip(skip).limit(limit).sort("created_date", -1)
        results = []
        async for doc in cursor:
            doc.pop("_id", None)
            results.append(doc)
        return results

    # -------------------------------------------------------------------------
    # AUDIT TRAIL
    # -------------------------------------------------------------------------
    async def record_po_audit(
        self,
        store_id: str,
        po_id: str,
        action: str,
        previous_state: Optional[Dict[str, Any]],
        new_state: Optional[Dict[str, Any]],
        performed_by: str = "system",
        notes: Optional[str] = None,
    ) -> Dict[str, Any]:
        db = self._ensure_db()
        audit_entry = {
            "id": f"audit-{uuid.uuid4().hex[:8]}",
            "po_id": po_id,
            "store_id": store_id,
            "action": action,
            "previous_state": previous_state,
            "new_state": new_state,
            "performed_by": performed_by,
            "timestamp": _now(),
            "notes": notes,
        }
        await db.purchase_order_audits.insert_one(dict(audit_entry))
        return audit_entry

    async def list_po_audits(self, store_id: str, po_id: str) -> List[Dict[str, Any]]:
        db = self._ensure_db()
        cursor = db.purchase_order_audits.find({"store_id": store_id, "po_id": po_id}).sort("timestamp", -1)
        results = []
        async for doc in cursor:
            doc.pop("_id", None)
            results.append(doc)
        return results

    # -------------------------------------------------------------------------
    # IDEMPOTENCY
    # -------------------------------------------------------------------------
    async def get_idempotency_record(self, store_id: str, key: str) -> Optional[Dict[str, Any]]:
        db = self._ensure_db()
        scoped_key = f"{store_id}::{key}"
        doc = await db.idempotency_records.find_one({"_id": scoped_key})
        if doc:
            return doc.get("response")
        return None

    async def save_idempotency_record(self, store_id: str, key: str, response_data: Dict[str, Any]) -> None:
        db = self._ensure_db()
        scoped_key = f"{store_id}::{key}"
        doc = {
            "_id": scoped_key,
            "store_id": store_id,
            "key": key,
            "response": response_data,
            "created_at": _now(),
        }
        await db.idempotency_records.update_one(
            {"_id": scoped_key},
            {"$set": doc},
            upsert=True,
        )
