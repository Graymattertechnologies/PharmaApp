from fastapi import APIRouter

from app.modules.catalogue_search_units.router import router as catalogue_router
from app.modules.inventory.router import router as inventory_router

api_router = APIRouter()
api_router.include_router(inventory_router, tags=["Inventory scaffold"])
api_router.include_router(catalogue_router)
