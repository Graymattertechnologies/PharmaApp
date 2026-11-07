# Module: Inventory, Batches & Stock Ledger (Authoritative)

**Status:** Implemented (Authoritative Core).

## Scope
The single authoritative source of truth for stock levels, batch tracking, FEFO (First-Expiry-First-Out) allocation, and append-only stock movement ledger.

## Architecture
Follows the modular-monolith `Router -> Service -> Repository -> Database` architecture:
- `router.py`: Thin HTTP routing for `/api/v1/stores/{store_id}/inventory`
- `schemas.py`: Pydantic input/output schemas for Inward, Outward, and Balances
- `service.py`: Business logic, FEFO deduction algorithms, reconciliation
- `repository.py`: Direct MongoDB operations on `inventoryBatches`, `stock_balances`, `stockMovements`
- `models.py`: Internal domain models

## Endpoints
- `GET /api/v1/stores/{store_id}/inventory/connectivity`: Readiness probe
- `GET /api/v1/stores/{store_id}/inventory/{product_id}/batches`: Available non-expired batches (FEFO sorted)
- `GET /api/v1/stores/{store_id}/inventory/{product_id}/balance`: Current product balance & batch summary
- `POST /api/v1/stores/{store_id}/inventory/receive`: Inward stock receipt (Goods Receipt & POs)
- `POST /api/v1/stores/{store_id}/inventory/deduct`: Atomic outward stock deduction (FEFO allocation)
- `POST /api/v1/stores/{store_id}/inventory/reconcile`: Three-way reconciliation report
