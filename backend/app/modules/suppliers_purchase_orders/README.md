# Supplier Management, Purchase Orders & Goods Receipt (Module 4)

**Owner:** Member 3 (Aditya Pakki)  
**Status:** Implemented (Full Feature) & Verified with Automated Tests.

## Scope
Complete procurement lifecycle for pharmacy stores:
- Supplier registration, contact details, GST, and payment terms
- Purchase order creation, line-item management, status workflows (Draft -> Sent -> Partially Received -> Received / Cancelled)
- Goods receipt verification, damage/shortage recording, batch & expiry capture
- Real-time stock inwarding via `inventory_batches_stock_ledger`
- Complete audit history and logical deletion

## Architecture
Follows the modular-monolith `Router -> Service -> Repository -> Database` architecture:
- `router.py`: Thin HTTP routing for `/api/v1/stores/{store_id}/suppliers` and `/api/v1/stores/{store_id}/purchase-orders`
- `schemas.py`: Pydantic input/output schemas with full validation
- `service.py`: Business logic, status state transitions, goods receipt verification
- `repository.py`: Persistence operations on `suppliers`, `purchase_orders`, `goods_receipts`, `purchase_order_audits`
- `models.py`: Internal domain models and audit structures

## Implemented API Endpoints (`/api/v1/stores/{store_id}`)

### 1. Suppliers
- `POST /suppliers`: Register new medicine supplier / distributor (auto-generates sequential code `SUP-000001`).
- `GET /suppliers`: List suppliers for the store (supports `active_only` filter, `search`, `skip`, `limit`).
- `GET /suppliers/{supplier_id}`: Retrieve single supplier by ID.
- `PATCH /suppliers/{supplier_id}`: Update contact person, payment terms, or active state.
- `DELETE /suppliers/{supplier_id}`: Soft delete supplier with active order dependency check.

### 2. Purchase Orders
- `POST /purchase-orders`: Create a purchase order in `Draft` status with multiple line items.
- `GET /purchase-orders`: List purchase orders (supports `status` filter: Draft, Sent, Partially Received, Received, Cancelled).
- `GET /purchase-orders/{po_id}`: Retrieve PO details with line-item progress.
- `PATCH /purchase-orders/{po_id}`: Update draft purchase order.
- `PATCH /purchase-orders/{po_id}/status`: Transition PO status.
- `POST /purchase-orders/{po_id}/send`: Transition `Draft` PO to `Sent` (awaiting delivery). Does NOT modify inventory.
- `POST /purchase-orders/{po_id}/cancel`: Cancel a PO before any goods receipts have been posted.
- `POST /purchase-orders/{po_id}/items`: Add line item to draft PO.
- `PATCH /purchase-orders/{po_id}/items/{item_index}`: Update line item on draft PO.
- `DELETE /purchase-orders/{po_id}/items/{item_index}`: Remove line item from draft PO.
- `GET /purchase-orders/{po_id}/audit-history`: Retrieve full PO audit log.

### 3. Goods Receipts & Inward Stock Ledger
- `POST /purchase-orders/{po_id}/receipts`: Physical count verification and posting.
- `GET /purchase-orders/{po_id}/receipts`: List goods receipts recorded against a specific PO.
- `GET /goods-receipts`: List all historical goods receipts for the store.
