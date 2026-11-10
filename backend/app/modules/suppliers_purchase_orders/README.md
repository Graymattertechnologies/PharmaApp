# Supplier & Purchase Orders (Module 3)

**Status:** Implemented

## Scope
Supplier directory, distributor contacts, purchase order creation, line items, and purchase order receiving into store inventory.

## Endpoints
- `GET /api/suppliers`
- `POST /api/suppliers`
- `GET /api/suppliers/{supplier_id}`
- `PATCH /api/suppliers/{supplier_id}`
- `DELETE /api/suppliers/{supplier_id}`
- `GET /api/purchase-orders`
- `POST /api/purchase-orders`
- `GET /api/purchase-orders/{order_id}`
- `PATCH /api/purchase-orders/{order_id}`
- `DELETE /api/purchase-orders/{order_id}`
- `POST /api/purchase-orders/{order_id}/receive`
