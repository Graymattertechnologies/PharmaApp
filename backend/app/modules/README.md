# Pharmacy Application Backend Modules

## Architectural Pattern: Modular Monolith
All backend modules adhere to the strict layered structure:
```text
HTTP Request -> Router -> Service -> Repository -> Database
```

Shared cross-cutting infrastructure is centralized under `app/common/`:
- `exceptions.py`: Standard exception hierarchy (`PharmacyException`, `DatabaseNotConfiguredException`, etc.)
- `error_handlers.py`: Global FastAPI exception handlers mapping to standard `{ "detail": "...", "code": "..." }`
- `audit.py`: Logical deletion helpers and audit stamping (`store_id`, `created_by`, `created_date`, `modified_by`, `modified_date`, `is_deleted`)
- `auth.py`: Centralized request user resolution and store-scoping verification (`verify_store_access`)
- `pagination.py`: Reusable `PaginationParams` and generic `PaginatedResponse[T]`
- `logging.py`: Structured logging setup without credential leakage

---

## Active Authoritative Modules

These modules are actively registered in the canonical versioned API router (`app/api/v1/router.py`):

1. **`catalogue_search_units` (Module 3)**
   - Authoritative medicine master catalogue, fuzzy search engine, and unit conversion engine.
   - Endpoints mounted at `/api/v1/products`.

2. **`inventory_batches_stock_ledger` (Module 2 Authoritative Core)**
   - The authoritative single source of truth for all pharmacy stock.
   - Enforces FEFO batch allocation, inward stock receipts, append-only stock movement ledger, and 3-way reconciliation.
   - Endpoints mounted at `/api/v1/stores/{store_id}/inventory`.

3. **`suppliers_purchase_orders` (Module 4)**
   - Complete supplier management, purchase order lifecycle (Draft -> Sent -> Partially Received -> Received / Cancelled), line-item management, and Goods Receipt physical verification.
   - Endpoints mounted at `/api/v1/stores/{store_id}/suppliers` and `/api/v1/stores/{store_id}/purchase-orders`.

---

## Planned / Scaffold Modules

The following directories represent planned modules assigned to feature teams for future milestones. They contain scaffold specifications and must not be treated as production-ready until implemented:
- `authentication_store_roles`
- `customers_refills_prescriptions`
- `expiry_low_stock_reconciliation`
- `offline_sync_reliability`
- `outward_sales_report_scanning`
- `purchase_invoice_scanning`
- `today_dashboard_reports`
- `udhaar_credit_payments`
- `whatsapp_notifications`
