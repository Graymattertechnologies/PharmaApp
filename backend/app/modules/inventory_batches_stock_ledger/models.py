"""Domain models and data definitions for Inventory, Batches and Stock Ledger."""

from typing import Optional
from pydantic import BaseModel, Field

from app.modules.inventory_batches_stock_ledger.schemas import BatchBalance, StockMovementRecord


class BatchRecord(BaseModel):
    store_id: str
    product_id: str
    batch_number: str
    expiry_date: str
    quantity: int = 0
    supplier_name: Optional[str] = None
    purchase_rate_paise: int = 0
    created_at: Optional[str] = None
    updated_at: Optional[str] = None
    is_deleted: bool = False


class StockBalanceRecord(BaseModel):
    store_id: str
    product_id: str
    current_stock: int = 0
    updated_at: Optional[str] = None


__all__ = ["BatchRecord", "StockBalanceRecord", "BatchBalance", "StockMovementRecord"]
