"""Forwarding service pointing to canonical inventory_batches_stock_ledger service."""

from app.modules.inventory_batches_stock_ledger.service import *

__all__ = [
    "InventoryService",
    "fallback_inventory_store",
    "is_date_expired",
]
