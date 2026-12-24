"""Central API router for backend modules in the modular monolith."""

from fastapi import APIRouter, Depends

from app.common.shop_guard import require_shop_access
from app.modules.admin.router import router as admin_router
from app.modules.ai_document_scanning.router import router as ai_document_scanning_router
from app.modules.audit.router import router as audit_router
from app.modules.auth.router import router as auth_router
from app.modules.bills.router import router as bills_router
from app.modules.barcode.router import router as barcode_router
from app.modules.catalog.router import router as catalog_router
from app.modules.catalogue_search_units.router import router as catalogue_router
from app.modules.customer_order_notifications.router import (
    router as customer_order_notifications_router,
)
from app.modules.customers.router import router as customers_router
from app.modules.customers_refills_prescriptions.router import (
    router as customers_refills_prescriptions_router,
)
from app.modules.email.router import router as email_router
from app.modules.expiry_low_stock_reconciliation.router import (
    router as expiry_low_stock_reconciliation_router,
)
from app.modules.inventory.router import router as inventory_router
from app.modules.inventory_batches_stock_ledger.router import (
    router as inventory_batches_stock_ledger_router,
)
from app.modules.notifications.router import router as notifications_router
from app.modules.offline_sync_reliability.router import (
    router as offline_sync_reliability_router,
)
from app.modules.onboarding.router import router as onboarding_router
from app.modules.outward_sales_report_scanning.router import router as sales_scanning_router
from app.modules.plans.router import admin_router as admin_plans_router
from app.modules.plans.router import router as plans_router
from app.modules.prescriptions.router import router as prescriptions_router
from app.modules.purchase_invoice_scanning.bill_router import router as bill_check_router
from app.modules.purchase_invoice_scanning.router import router as invoice_scanning_router
from app.modules.reports.router import router as reports_router
from app.modules.shops.router import router as shops_router
from app.modules.supplier_ledger.router import router as supplier_ledger_router
from app.modules.stock_import.router import router as stock_import_router
from app.modules.suppliers_purchase_orders.router import (
    router as suppliers_purchase_orders_router,
)
from app.modules.sync.router import router as sync_router
from app.modules.today_dashboard_reports.router import (
    router as dashboard_reports_router,
)
from app.modules.udhaar_credit_payments.router import (
    router as udhaar_credit_payments_router,
)
from app.modules.users.router import router as users_router

api_router = APIRouter()
# Sign-in and shop check for modules whose addresses name a shop.
shop_only = [Depends(require_shop_access)]
api_router.include_router(auth_router)
api_router.include_router(users_router)
api_router.include_router(shops_router)
api_router.include_router(supplier_ledger_router)
api_router.include_router(stock_import_router)
api_router.include_router(suppliers_purchase_orders_router, dependencies=shop_only, tags=["Suppliers & Purchase Orders (Module 4)"])
api_router.include_router(catalogue_router, dependencies=shop_only, tags=["Medicine Catalogue (Module 3)"])
# Before the older addresses: "/bill-check-settings" would match their "/{invoice_id}".
api_router.include_router(bill_check_router, dependencies=shop_only, tags=["Purchase Invoices & Inward (Stock In)"])
api_router.include_router(invoice_scanning_router, dependencies=shop_only, tags=["Purchase Invoices & Inward (Stock In)"])
api_router.include_router(sales_scanning_router, dependencies=shop_only, tags=["Outward Sales Report Scanning (Module 8)"])
api_router.include_router(ai_document_scanning_router, dependencies=shop_only)
api_router.include_router(sync_router)
api_router.include_router(offline_sync_reliability_router)
api_router.include_router(admin_router)
api_router.include_router(onboarding_router)
api_router.include_router(notifications_router)
api_router.include_router(audit_router)
api_router.include_router(inventory_router)
api_router.include_router(inventory_batches_stock_ledger_router, dependencies=shop_only, tags=["Inventory, Batches & Stock Ledger"])
api_router.include_router(
    expiry_low_stock_reconciliation_router, dependencies=shop_only,
    tags=["Expiry, Low Stock & Reconciliation"],
)
api_router.include_router(dashboard_reports_router, dependencies=shop_only)
api_router.include_router(plans_router)
api_router.include_router(admin_plans_router)
api_router.include_router(customers_router)
api_router.include_router(customers_refills_prescriptions_router, dependencies=shop_only, tags=["Customers, Refills & Prescriptions"])
api_router.include_router(udhaar_credit_payments_router, dependencies=shop_only, tags=["Udhaar / Credit & Payments"])
api_router.include_router(customer_order_notifications_router, dependencies=shop_only, tags=["Customer Order Notifications"])
api_router.include_router(bills_router)
api_router.include_router(catalog_router)
api_router.include_router(barcode_router)
api_router.include_router(reports_router)
api_router.include_router(prescriptions_router)
api_router.include_router(email_router)

__all__ = ["api_router"]
