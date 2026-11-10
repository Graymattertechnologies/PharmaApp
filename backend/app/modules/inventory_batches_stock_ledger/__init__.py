"""Inventory, Batches, and Stock Ledger Module (Authoritative Stock Engine)."""

from app.modules.inventory_batches_stock_ledger.router import router
from app.modules.inventory_batches_stock_ledger.service import (
    InventoryService,
    fallback_inventory_store,
)
from app.modules.inventory_batches_stock_ledger.schemas import (
    BatchAllocationDetail,
    BatchBalance,
    InwardItemInput,
    InwardStockRequest,
    InwardStockResult,
    OutwardLineInput,
    OutwardStockRequest,
    OutwardStockResult,
    ProductStockBalance,
    ReconciliationItem,
    ReconciliationReport,
    StockMovementRecord,
)

__all__ = [
    "router",
    "InventoryService",
    "fallback_inventory_store",
    "BatchAllocationDetail",
    "BatchBalance",
    "InwardItemInput",
    "InwardStockRequest",
    "InwardStockResult",
    "OutwardLineInput",
    "OutwardStockRequest",
    "OutwardStockResult",
    "ProductStockBalance",
    "ReconciliationItem",
    "ReconciliationReport",
    "StockMovementRecord",
]
