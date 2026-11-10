/**
 * MongoDB Migration 001: Suppliers, Purchase Orders, Goods Receipts & Audit History
 * Target Database: pharmacy_store_dev
 */

db = db.getSiblingDB("pharmacy_store_dev");

print(">>> Running migration 001: Suppliers & Purchase Orders...");

// Suppliers
db.createCollection("suppliers");
db.suppliers.createIndex({ "store_id": 1, "code": 1 }, { unique: true });
db.suppliers.createIndex({ "store_id": 1, "name": 1 });
db.suppliers.createIndex({ "store_id": 1, "is_deleted": 1 });

// Purchase Orders
db.createCollection("purchase_orders");
db.purchase_orders.createIndex({ "store_id": 1, "po_number": 1 }, { unique: true });
db.purchase_orders.createIndex({ "store_id": 1, "status": 1 });
db.purchase_orders.createIndex({ "store_id": 1, "supplier_id": 1 });
db.purchase_orders.createIndex({ "store_id": 1, "is_deleted": 1 });

// Goods Receipts
db.createCollection("goods_receipts");
db.goods_receipts.createIndex({ "store_id": 1, "receipt_number": 1 }, { unique: true });
db.goods_receipts.createIndex({ "store_id": 1, "po_id": 1 });
db.goods_receipts.createIndex({ "store_id": 1, "is_deleted": 1 });

// Purchase Order Audits
db.createCollection("purchase_order_audits");
db.purchase_order_audits.createIndex({ "store_id": 1, "po_id": 1, "timestamp": -1 });

// Counters
db.createCollection("counters");

// Idempotency Records
db.createCollection("idempotency_records");

print(">>> Migration 001 applied successfully.");

