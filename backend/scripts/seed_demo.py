"""Master idempotent demo seed script for full local pharmacy development."""

import asyncio
from datetime import datetime, timezone
import os
from typing import Any
from pymongo import AsyncMongoClient

from scripts.seed_catalogue import seed_catalogue
from scripts.seed_suppliers import seed_suppliers

INVENTORY_BATCH_SEEDS = [
    ("main_store", "MED-000101", "Dolo 650", "BAT-MAIN-01", "2028-12", 200),
    ("main_store", "MED-000102", "Augmentin 625 Duo", "BAT-MAIN-02", "2027-09", 150),
    ("main_store", "MED-000103", "Pan 40", "BAT-MAIN-03", "2028-09", 200),
    ("main_store", "MED-000104", "Cotton roll", "BAT-CR-01", "2028-12", 200),
    ("main_store", "MED-000105", "Azithral 500", "BAT-AZ-01", "2028-06", 200),
    ("main_store", "MED-000106", "Betadine", "BAT-BT-01", "2028-12", 200),
    ("main_store", "MED-000456", "Crocin 500 Advance", "BAT-CR-2024", "2028-12", 200),
    ("main_store", "MED-000112", "Amoxil 500", "BAT-AM-01", "2028-10", 150),
    ("main_store", "MED-000113", "Cetzine 10", "BAT-CT-01", "2028-11", 150),
]


async def seed_inventory(db: Any) -> int:
    batches_col = db["inventoryBatches"]
    balances_col = db["stock_balances"]
    now = datetime.now(timezone.utc).isoformat()
    inserted_count = 0

    for store_id, product_id, name, batch_no, exp, qty in INVENTORY_BATCH_SEEDS:
        res = await batches_col.update_one(
            {"store_id": store_id, "product_id": product_id, "batch_number": batch_no.upper()},
            {
                "$setOnInsert": {
                    "store_id": store_id,
                    "product_id": product_id,
                    "medicine_name": name,
                    "batch_number": batch_no.upper(),
                    "expiry_date": exp,
                    "quantity": qty,
                    "supplier_name": "Initial System Stock",
                    "purchase_rate_paise": 0,
                    "created_at": now,
                    "updated_at": now,
                }
            },
            upsert=True,
        )
        if res.upserted_id:
            inserted_count += 1
            await balances_col.update_one(
                {"store_id": store_id, "product_id": product_id},
                {"$inc": {"current_stock": qty}, "$set": {"updated_at": now}},
                upsert=True,
            )

    return inserted_count


async def seed_all(db: Any) -> dict[str, int]:
    cat_count = await seed_catalogue(db)
    sup_count = await seed_suppliers(db)
    inv_count = await seed_inventory(db)
    return {
        "catalogue": cat_count,
        "suppliers": sup_count,
        "inventory": inv_count,
    }


async def main():
    mongo_url = os.environ.get("MONGODB_URL", "")
    db_name = os.environ.get("MONGODB_DATABASE", "pharmacy_store_dev")
    if not mongo_url:
        print("MONGODB_URL is not set. Please set MONGODB_URL before running seed scripts.")
        return

    client = AsyncMongoClient(mongo_url)
    db = client[db_name]
    try:
        results = await seed_all(db)
        print("Idempotent Demo Seeding Completed:")
        print(f"  Products: {results['catalogue']} inserted")
        print(f"  Suppliers: {results['suppliers']} inserted")
        print(f"  Inventory Batches: {results['inventory']} inserted")
    finally:
        await client.close()


if __name__ == "__main__":
    asyncio.run(main())

