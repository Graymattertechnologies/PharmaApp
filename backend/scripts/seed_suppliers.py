"""Idempotent seed script for Registered Suppliers (Module 4)."""

import asyncio
from datetime import datetime, timezone
from typing import Any, Dict, List

from app.core.config import get_settings
from app.db.postgres import create_postgres_database

SUPPLIER_SEEDS: List[Dict[str, Any]] = [
    {
        "id": "sup-001",
        "code": "SUP-000001",
        "name": "Sri Venkateswara Pharma Distributors",
        "contact_person": "K. Venkatesh",
        "phone": "9848022338",
        "email": "venkatesh@svpharma.in",
        "address": "Governorpet, Vijayawada, AP",
        "city": "Vijayawada",
        "gst_number": "37AAAAA0000A1Z5",
        "payment_terms": "Credit 30 Days",
        "active": True,
        "notes": "Primary distributor for generic and acute medicines",
        "is_deleted": False,
    },
    {
        "id": "sup-002",
        "code": "SUP-000002",
        "name": "Balaji Drug Agencies",
        "contact_person": "R. Balaji Rao",
        "phone": "9440188992",
        "email": "orders@balajidrugs.com",
        "address": "Kaleswara Rao Market, Vijayawada, AP",
        "city": "Vijayawada",
        "gst_number": "37BBBBB1111B1Z2",
        "payment_terms": "Credit 15 Days",
        "active": True,
        "notes": "Secondary distributor with fast delivery",
        "is_deleted": False,
    },
    {
        "id": "sup-003",
        "code": "SUP-000003",
        "name": "MedPlus Wholesale Supply",
        "contact_person": "P. Satyanarayana",
        "phone": "9848112233",
        "email": "supply@medplus.example.com",
        "address": "Bunder Road, Vijayawada, AP",
        "city": "Vijayawada",
        "gst_number": "37CCCCC2222C1Z3",
        "payment_terms": "Immediate",
        "active": True,
        "notes": "Wholesale surgicals and OTC products",
        "is_deleted": False,
    },
]


async def seed_suppliers(db: Any, store_id: str = "main_store") -> int:
    """Inserts or updates suppliers idempotently for a store."""
    suppliers_col = db["suppliers"]
    inserted_count = 0
    now = datetime.now(timezone.utc)

    for item in SUPPLIER_SEEDS:
        doc = dict(item)
        doc["store_id"] = store_id
        if store_id != "main_store":
            doc["id"] = f"{store_id}_{doc['id']}"
        code = doc["code"]
        update_data = {
            "$setOnInsert": {
                **doc,
                "created_by": "system",
                "created_date": now,
            },
            "$set": {
                "name": doc["name"],
                "contact_person": doc["contact_person"],
                "phone": doc["phone"],
                "email": doc["email"],
                "address": doc["address"],
                "city": doc["city"],
                "gst_number": doc["gst_number"],
                "payment_terms": doc["payment_terms"],
                "active": doc["active"],
                "notes": doc["notes"],
                "is_deleted": False,
                "modified_by": "system",
                "modified_date": now,
            },
        }
        res = await suppliers_col.update_one({"store_id": store_id, "code": code}, update_data, upsert=True)
        if res.upserted_id:
            inserted_count += 1

    return inserted_count


async def main():
    settings = get_settings()
    if not settings.asyncpg_url.strip():
        print("DATABASE_URL is not set. Please set DATABASE_URL before running seed scripts.")
        return

    db = await create_postgres_database(settings.asyncpg_url)
    try:
        count = await seed_suppliers(db)
        print(f"Suppliers seeded successfully: {count} new suppliers inserted.")
    finally:
        await db.close()


if __name__ == "__main__":
    asyncio.run(main())

