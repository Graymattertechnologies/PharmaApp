"""Repository layer for Module: Inventory, Batches and Stock Ledger.

Encapsulates all database interactions for:
- inventoryBatches
- stock_balances
- stockMovements
- idempotency_records
- inventoryTransactions
- salesReports
"""

from typing import Any, Dict, List, Optional
from pymongo import ASCENDING

from app.common.exceptions import DatabaseNotConfiguredException


class InventoryRepository:
    def __init__(self, db: Any = None):
        self.db = db

    def _ensure_db(self) -> Any:
        if self.db is None:
            raise DatabaseNotConfiguredException()
        return self.db

    @property
    def batches_col(self) -> Any:
        return self._ensure_db()["inventoryBatches"]

    @property
    def balances_col(self) -> Any:
        return self._ensure_db()["stock_balances"]

    @property
    def movements_col(self) -> Any:
        return self._ensure_db()["stockMovements"]

    @property
    def idempotency_col(self) -> Any:
        return self._ensure_db()["idempotency_records"]

    @property
    def transactions_col(self) -> Any:
        return self._ensure_db()["inventoryTransactions"]

    @property
    def sales_reports_col(self) -> Any:
        return self._ensure_db()["salesReports"]

    # -------------------------------------------------------------------------
    # IDEMPOTENCY
    # -------------------------------------------------------------------------
    async def get_idempotency_record(self, idemp_id: str) -> Optional[Dict[str, Any]]:
        return await self.idempotency_col.find_one({"_id": idemp_id})

    async def save_idempotency_record(self, idemp_doc: Dict[str, Any]) -> None:
        await self.idempotency_col.insert_one(idemp_doc)

    # -------------------------------------------------------------------------
    # BATCHES
    # -------------------------------------------------------------------------
    async def find_available_batches(self, store_id: str, product_id: str, norm_pid: str) -> List[Dict[str, Any]]:
        import re
        query = {
            "store_id": store_id,
            "$or": [
                {"product_id": {"$regex": f"^{re.escape(product_id)}$", "$options": "i"}},
                {"product_id": norm_pid},
            ],
            "quantity": {"$gt": 0},
        }
        cursor = self.batches_col.find(query).sort("expiry_date", ASCENDING)
        return await cursor.to_list(length=100)

    async def update_batch_quantity(
        self,
        store_id: str,
        product_id: str,
        batch_number: str,
        qty_delta: int,
        set_fields: Optional[Dict[str, Any]] = None,
        created_at: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        update: Dict[str, Any] = {"$inc": {"quantity": qty_delta}}
        if set_fields:
            update["$set"] = set_fields
        if created_at:
            update["$setOnInsert"] = {"created_at": created_at}

        return await self.batches_col.find_one_and_update(
            {"store_id": store_id, "product_id": product_id, "batch_number": batch_number},
            update,
            upsert=True,
            return_document=True,
        )

    async def get_batch(self, store_id: str, product_id: str, batch_number: str) -> Optional[Dict[str, Any]]:
        return await self.batches_col.find_one({
            "store_id": store_id,
            "product_id": product_id,
            "batch_number": batch_number,
        })

    # -------------------------------------------------------------------------
    # STOCK BALANCES
    # -------------------------------------------------------------------------
    async def update_stock_balance(self, store_id: str, product_id: str, qty_delta: int, updated_at: str) -> None:
        await self.balances_col.update_one(
            {"store_id": store_id, "product_id": product_id},
            {"$inc": {"current_stock": qty_delta}, "$set": {"updated_at": updated_at}},
            upsert=True,
        )

    async def get_stock_balance(self, store_id: str, product_id: str) -> Optional[Dict[str, Any]]:
        return await self.balances_col.find_one({"store_id": store_id, "product_id": product_id})

    # -------------------------------------------------------------------------
    # STOCK MOVEMENTS & TRANSACTIONS
    # -------------------------------------------------------------------------
    async def insert_movement(self, mv_record_dict: Dict[str, Any]) -> None:
        await self.movements_col.insert_one(mv_record_dict)

    async def insert_transaction(self, tx_doc: Dict[str, Any]) -> None:
        await self.transactions_col.insert_one(tx_doc)

    async def insert_sales_report(self, sales_report_doc: Dict[str, Any]) -> None:
        await self.sales_reports_col.insert_one(sales_report_doc)

    # -------------------------------------------------------------------------
    # RECONCILIATION
    # -------------------------------------------------------------------------
    async def get_distinct_product_ids(self, store_id: str) -> List[str]:
        return await self.batches_col.distinct("product_id", {"store_id": store_id})

    async def get_batches_for_product(self, store_id: str, product_id: str) -> List[Dict[str, Any]]:
        cursor = self.batches_col.find({"store_id": store_id, "product_id": product_id})
        return await cursor.to_list(length=100)

    async def get_movements_for_product(self, store_id: str, product_id: str) -> List[Dict[str, Any]]:
        cursor = self.movements_col.find({"store_id": store_id, "product_id": product_id})
        return await cursor.to_list(length=1000)

