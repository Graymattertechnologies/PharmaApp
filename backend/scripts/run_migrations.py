"""CLI runner to apply database migrations and indexes idempotently."""

import asyncio
import importlib
import os
import sys
from pymongo import AsyncMongoClient

# Add project root to sys.path so app modules are resolvable
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

migration_001 = importlib.import_module("app.db.migrations.001_suppliers_purchase_orders")


async def run_all_migrations(db):
    print("Running migration 001_suppliers_purchase_orders...")
    await migration_001.upgrade(db)
    print("All migrations applied successfully.")


async def main():
    mongo_url = os.environ.get("MONGODB_URL", "")
    db_name = os.environ.get("MONGODB_DATABASE", "pharmacy_store_dev")
    if not mongo_url:
        print("Error: MONGODB_URL is not set. Set MONGODB_URL to run migrations.")
        sys.exit(1)

    client = AsyncMongoClient(mongo_url)
    db = client[db_name]
    try:
        await run_all_migrations(db)
    finally:
        await client.close()


if __name__ == "__main__":
    asyncio.run(main())
