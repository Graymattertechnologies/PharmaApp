# Module 4: Suppliers, Purchase Orders & Goods Receipt

**Status:** Implemented (Full Feature).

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
- `repository.py`: Direct MongoDB operations on `suppliers`, `purchase_orders`, `goods_receipts`, `purchase_order_audits`
- `models.py`: Internal domain models and audit structures

## Endpoints
- `POST /api/v1/stores/{store_id}/suppliers`: Create supplier
- `GET /api/v1/stores/{store_id}/suppliers`: List suppliers
- `GET /api/v1/stores/{store_id}/suppliers/{supplier_id}`: Get supplier detail
- `PATCH /api/v1/stores/{store_id}/suppliers/{supplier_id}`: Update supplier
- `DELETE /api/v1/stores/{store_id}/suppliers/{supplier_id}`: Soft delete supplier
- `POST /api/v1/stores/{store_id}/purchase-orders`: Create PO
- `GET /api/v1/stores/{store_id}/purchase-orders`: List POs
- `GET /api/v1/stores/{store_id}/purchase-orders/{po_id}`: Get PO detail
- `PATCH /api/v1/stores/{store_id}/purchase-orders/{po_id}`: Update PO
- `POST /api/v1/stores/{store_id}/purchase-orders/{po_id}/send`: Mark PO as Sent
- `POST /api/v1/stores/{store_id}/purchase-orders/{po_id}/cancel`: Cancel PO
- `POST /api/v1/stores/{store_id}/purchase-orders/{po_id}/receipts`: Record Goods Receipt
- `GET /api/v1/stores/{store_id}/purchase-orders/{po_id}/audit-history`: Retrieve audit log
