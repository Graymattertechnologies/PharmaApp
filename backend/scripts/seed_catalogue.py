"""Idempotent seed script for Medicine Catalogue (Module 3)."""

import asyncio
from datetime import datetime, timezone
import os
from typing import Any, Dict, List
from pymongo import AsyncMongoClient

CATALOGUE_SEEDS: List[Dict[str, Any]] = [
    {
        "id": "MED-000101",
        "productId": "MED-000101",
        "catalogue_scope": "shared",
        "brand_name": "Dolo",
        "generic_name": "Paracetamol",
        "strength_value": 650.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "Micro Labs",
        "unit_conversions": [{"pack_unit": "strip", "factor": 15}],
        "is_deleted": False,
    },
    {
        "id": "MED-000102",
        "productId": "MED-000102",
        "catalogue_scope": "shared",
        "brand_name": "Augmentin 625 Duo",
        "generic_name": "Amoxicillin and Clavulanate Potassium",
        "strength_value": 625.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "GSK",
        "unit_conversions": [{"pack_unit": "strip", "factor": 10}],
        "is_deleted": False,
    },
    {
        "id": "MED-000103",
        "productId": "MED-000103",
        "catalogue_scope": "shared",
        "brand_name": "Pan 40",
        "generic_name": "Pantoprazole",
        "strength_value": 40.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "Alkem",
        "unit_conversions": [{"pack_unit": "strip", "factor": 10}],
        "is_deleted": False,
    },
    {
        "id": "MED-000104",
        "productId": "MED-000104",
        "catalogue_scope": "shared",
        "brand_name": "Cotton roll",
        "generic_name": None,
        "strength_value": None,
        "strength_unit": None,
        "form": "other",
        "category": "clinic",
        "base_unit": "piece",
        "status": "active",
        "manufacturer": "Sample Surgicals",
        "unit_conversions": [{"pack_unit": "pack", "factor": 1}],
        "is_deleted": False,
    },
    {
        "id": "MED-000105",
        "productId": "MED-000105",
        "catalogue_scope": "shared",
        "brand_name": "Azithral 500",
        "generic_name": "Azithromycin",
        "strength_value": 500.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "Alembic",
        "unit_conversions": [{"pack_unit": "strip", "factor": 5}],
        "is_deleted": False,
    },
    {
        "id": "MED-000106",
        "productId": "MED-000106",
        "catalogue_scope": "shared",
        "brand_name": "Betadine",
        "generic_name": "Povidone Iodine",
        "strength_value": 10.0,
        "strength_unit": "%",
        "form": "tube",
        "category": "derma",
        "base_unit": "tube",
        "status": "active",
        "manufacturer": "Win-Medicare",
        "unit_conversions": [{"pack_unit": "box", "factor": 1}],
        "is_deleted": False,
    },
    {
        "id": "MED-000456",
        "productId": "MED-000456",
        "catalogue_scope": "shared",
        "brand_name": "Crocin 500 Advance",
        "generic_name": "Paracetamol",
        "strength_value": 500.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "GlaxoSmithKline",
        "unit_conversions": [{"pack_unit": "strip", "factor": 15}],
        "is_deleted": False,
    },
    {
        "id": "MED-000112",
        "productId": "MED-000112",
        "catalogue_scope": "shared",
        "brand_name": "Amoxil 500",
        "generic_name": "Amoxicillin",
        "strength_value": 500.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "GSK",
        "unit_conversions": [{"pack_unit": "strip", "factor": 10}],
        "is_deleted": False,
    },
    {
        "id": "MED-000113",
        "productId": "MED-000113",
        "catalogue_scope": "shared",
        "brand_name": "Cetzine 10",
        "generic_name": "Cetirizine",
        "strength_value": 10.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "status": "active",
        "manufacturer": "GSK",
        "unit_conversions": [{"pack_unit": "strip", "factor": 10}],
        "is_deleted": False,
    },
]


async def seed_catalogue(db: Any) -> int:
    """Inserts or updates catalogue items idempotently."""
    products_col = db["products"]
    inserted_count = 0
    now = datetime.now(timezone.utc)

    for item in CATALOGUE_SEEDS:
        item_copy = dict(item)
        item_id = item_copy["id"]
        update_data = {
            "$setOnInsert": {
                **item_copy,
                "created_at": now,
                "created_date": now,
            },
            "$set": {
                "brand_name": item_copy["brand_name"],
                "generic_name": item_copy["generic_name"],
                "strength_value": item_copy["strength_value"],
                "strength_unit": item_copy["strength_unit"],
                "form": item_copy["form"],
                "category": item_copy["category"],
                "base_unit": item_copy["base_unit"],
                "unit_conversions": item_copy["unit_conversions"],
                "status": item_copy["status"],
                "updated_at": now,
                "modified_date": now,
            },
        }
        res = await products_col.update_one({"id": item_id}, update_data, upsert=True)
        if res.upserted_id:
            inserted_count += 1

    return inserted_count


async def main():
    mongo_url = os.environ.get("MONGODB_URL", "")
    db_name = os.environ.get("MONGODB_DATABASE", "pharmacy_store_dev")
    if not mongo_url:
        print("MONGODB_URL is not set. Please set MONGODB_URL before running seed scripts.")
        return

    client = AsyncMongoClient(mongo_url)
    db = client[db_name]
    try:
        count = await seed_catalogue(db)
        print(f"Catalogue seeded successfully: {count} new products inserted.")
    finally:
        await client.close()


if __name__ == "__main__":
    asyncio.run(main())

