"""Database migration 001: Create collections and indexes for Suppliers, Purchase Orders, and Goods Receipts."""

from typing import Any
import logging
from pymongo import ASCENDING, DESCENDING

logger = logging.getLogger(__name__)


async def upgrade(db: Any) -> None:
    """Create collections and idempotent indexes for Module 4."""
    existing_collections = await db.list_collection_names()

    # 1. Suppliers
    if "suppliers" not in existing_collections:
        await db.create_collection("suppliers")
    await db.suppliers.create_index([("store_id", ASCENDING), ("code", ASCENDING)], unique=True)
    await db.suppliers.create_index([("store_id", ASCENDING), ("name", ASCENDING)])
    await db.suppliers.create_index([("store_id", ASCENDING), ("is_deleted", ASCENDING)])
    await db.suppliers.create_index([("store_id", ASCENDING), ("created_date", DESCENDING)])

    # 2. Purchase Orders
    if "purchase_orders" not in existing_collections:
        await db.create_collection("purchase_orders")
    await db.purchase_orders.create_index([("store_id", ASCENDING), ("po_number", ASCENDING)], unique=True)
    await db.purchase_orders.create_index([("store_id", ASCENDING), ("status", ASCENDING)])
    await db.purchase_orders.create_index([("store_id", ASCENDING), ("supplier_id", ASCENDING)])
    await db.purchase_orders.create_index([("store_id", ASCENDING), ("is_deleted", ASCENDING)])
    await db.purchase_orders.create_index([("store_id", ASCENDING), ("created_date", DESCENDING)])

    # 3. Goods Receipts
    if "goods_receipts" not in existing_collections:
        await db.create_collection("goods_receipts")
    await db.goods_receipts.create_index([("store_id", ASCENDING), ("receipt_number", ASCENDING)], unique=True)
    await db.goods_receipts.create_index([("store_id", ASCENDING), ("po_id", ASCENDING)])
    await db.goods_receipts.create_index([("store_id", ASCENDING), ("is_deleted", ASCENDING)])
    await db.goods_receipts.create_index([("store_id", ASCENDING), ("created_date", DESCENDING)])

    # 4. Purchase Order Audits
    if "purchase_order_audits" not in existing_collections:
        await db.create_collection("purchase_order_audits")
    await db.purchase_order_audits.create_index([("store_id", ASCENDING), ("po_id", ASCENDING), ("timestamp", DESCENDING)])

    # 5. Counters
    if "counters" not in existing_collections:
        await db.create_collection("counters")

    # 6. Idempotency Records
    if "idempotency_records" not in existing_collections:
        await db.create_collection("idempotency_records")
    await db.idempotency_records.create_index([("created_at", ASCENDING)], expireAfterSeconds=60 * 60 * 24 * 7)

    logger.info("Migration 001_suppliers_purchase_orders upgraded successfully.")


async def downgrade(db: Any) -> None:
    """Safe downgrade: drop migration-created indexes without dropping tables or losing business data."""
    indexes_to_drop = [
        ("suppliers", "store_id_1_code_1"),
        ("suppliers", "store_id_1_name_1"),
        ("suppliers", "store_id_1_is_deleted_1"),
        ("suppliers", "store_id_1_created_date_-1"),
        ("purchase_orders", "store_id_1_po_number_1"),
        ("purchase_orders", "store_id_1_status_1"),
        ("purchase_orders", "store_id_1_supplier_id_1"),
        ("purchase_orders", "store_id_1_is_deleted_1"),
        ("purchase_orders", "store_id_1_created_date_-1"),
        ("goods_receipts", "store_id_1_receipt_number_1"),
        ("goods_receipts", "store_id_1_po_id_1"),
        ("goods_receipts", "store_id_1_is_deleted_1"),
        ("goods_receipts", "store_id_1_created_date_-1"),
        ("purchase_order_audits", "store_id_1_po_id_1_timestamp_-1"),
    ]
    for coll_name, idx_name in indexes_to_drop:
        try:
            coll = db[coll_name]
            await coll.drop_index(idx_name)
        except Exception as e:
            logger.debug("Index %s on %s not dropped: %s", idx_name, coll_name, e)

    logger.info("Migration 001_suppliers_purchase_orders downgraded indexes safely.")
