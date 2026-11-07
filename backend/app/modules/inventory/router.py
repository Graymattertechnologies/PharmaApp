"""Forwarding router pointing to canonical inventory_batches_stock_ledger router."""

from app.modules.inventory_batches_stock_ledger.router import router

__all__ = ["router"]
