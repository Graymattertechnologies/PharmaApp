"""Canonical API v1 router registering authoritative feature modules."""

from fastapi import APIRouter

from app.modules.catalogue_search_units.router import router as catalogue_router
from app.modules.inventory_batches_stock_ledger.router import router as inventory_batches_router
from app.modules.suppliers_purchase_orders.router import router as suppliers_po_router

api_router = APIRouter()

# Register each active module router exactly once
api_router.include_router(catalogue_router)
api_router.include_router(inventory_batches_router)
api_router.include_router(suppliers_po_router)
