from fastapi import APIRouter

from app.modules.inventory.router import router as inventory_router
from app.modules.customers_refills_prescriptions.router import router as customers_router
from app.modules.udhaar_credit_payments.router import router as udhaar_router

api_router = APIRouter()
api_router.include_router(inventory_router, tags=["Inventory scaffold"])
api_router.include_router(customers_router, tags=["Customers, Refills & Prescriptions"])
api_router.include_router(udhaar_router, tags=["Udhaar / Credit & Payments"])
