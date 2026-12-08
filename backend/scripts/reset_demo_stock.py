"""Reset the demo shop's medicines and stock to a fresh, realistic set.

Backs up the shop's current stock rows to a JSON file, removes them, then adds
20 medicines across all categories and dosage forms. Each medicine gets 5
batches (one expired, one expiring within 30 days, one in 31-90 days and two
safe) and a few sales are posted, so low stock, out of stock, sold-out batches
and FEFO can all be seen.

Usage (from backend/):
    PYTHONPATH=. .venv/bin/python scripts/reset_demo_stock.py <store_id> <backup.json>
"""

from __future__ import annotations

import asyncio
import json
import sys
from datetime import date, datetime, timedelta
from decimal import Decimal
from pathlib import Path

from app.core.config import get_settings
from app.db.postgres import create_postgres_database
from app.modules.catalogue_search_units.shop_catalogue import DETAILS, ShopCatalogue
from app.modules.stock import core as stock

STOCK_TABLES = (
    "stock_transactions",
    "stock_balances",
    "stock_movements",
    "batches",
    "inventory_thresholds",
    "inventory_items",
    "stock_products",
)
DOC_COLLECTIONS = (DETAILS, "reconciliations")

# name, generic, maker, strength, unit, form, category, base unit, pack, per pack,
# reorder level, MRP per base unit, base quantity per batch
MEDICINES = [
    ("Dolo", "Paracetamol", "Micro Labs", 650, "mg", "tablet", "medicine", "tablet", "strip", 15, 60, 2.1, 90),
    ("Augmentin Duo", "Amoxicillin + Clavulanic acid", "GSK", 625, "mg", "tablet", "medicine", "tablet", "strip", 6, 30, 33.5, 30),
    ("Pan-D", "Pantoprazole + Domperidone", "Alkem", 40, "mg", "capsule", "medicine", "capsule", "strip", 15, 45, 13.9, 75),
    ("Telma", "Telmisartan", "Glenmark", 40, "mg", "tablet", "medicine", "tablet", "strip", 15, 45, 15.2, 60),
    ("Glycomet GP", "Glimepiride + Metformin", "USV", 2, "mg", "tablet", "medicine", "tablet", "strip", 15, 60, 12.4, 75),
    ("Montair LC", "Montelukast + Levocetirizine", "Cipla", 10, "mg", "tablet", "medicine", "tablet", "strip", 10, 30, 19.5, 40),
    ("Becosules", "Vitamin B-complex", "Pfizer", None, None, "capsule", "medicine", "capsule", "strip", 20, 40, 2.5, 100),
    ("Benadryl Cough Syrup 150ml", "Diphenhydramine", "Johnson & Johnson", None, None, "syrup", "medicine", "bottle", "bottle", 1, 10, 125.0, 12),
    ("Ascoril LS Syrup 100ml", "Ambroxol + Levosalbutamol + Guaifenesin", "Glenmark", None, None, "syrup", "medicine", "bottle", "bottle", 1, 8, 118.0, 10),
    ("Otrivin Nasal Drops 10ml", "Xylometazoline", "GSK", 0.1, "%", "drops", "medicine", "bottle", "bottle", 1, 6, 99.0, 8),
    ("Monocef Injection", "Ceftriaxone", "Aristo", 1, "g", "injection", "medicine", "vial", "vial", 1, 10, 58.0, 10),
    ("Betadine Ointment 20g", "Povidone-iodine", "Win-Medicare", 5, "%", "cream_gel", "derma", "tube", "tube", 1, 6, 130.0, 8),
    ("Candid Cream 30g", "Clotrimazole", "Glenmark", 1, "%", "cream_gel", "derma", "tube", "tube", 1, 5, 160.0, 6),
    ("Volini Gel 30g", "Diclofenac", "Sun Pharma", None, None, "cream_gel", "derma", "tube", "tube", 1, 6, 150.0, 8),
    ("Dispovan Syringe 5ml", "Disposable syringe", "HMD", None, None, "other", "clinic", "piece", "box", 100, 50, 8.0, 100),
    ("Accu-Chek Active Test Strips", "Glucose test strips", "Roche", None, None, "other", "clinic", "piece", "box", 50, 50, 19.8, 50),
    ("Dettol Antiseptic Liquid 250ml", "Chloroxylenol", "Reckitt", None, None, "other", "personal_care", "bottle", "bottle", 1, 6, 140.0, 8),
    ("Himalaya Neem Face Wash 100ml", "Neem + Turmeric", "Himalaya", None, None, "cream_gel", "personal_care", "tube", "tube", 1, 5, 160.0, 6),
    ("Whisper Ultra XL Pads", "Sanitary pads (pack of 8)", "P&G", None, None, "other", "sanitary", "piece", "pack", 1, 10, 99.0, 12),
    ("Electral ORS Powder", "Oral rehydration salts", "FDC", None, None, "powder", "food", "sachet", "box", 30, 30, 22.0, 40),
]

# days to expiry and share of the base quantity, for the 5 batches
LOTS = [(-12, 0.2), (18, 0.3), (75, 0.5), (240, 1.0), (480, 1.0)]

# sales after stocking: how much of the unexpired stock is sold.
#   "all"  -> out of stock (every unexpired batch sold out)
#   float  -> that share of the unexpired stock is sold (FEFO, earliest first)
SALES = {
    "Augmentin Duo": "all",
    "Monocef Injection": "all",
    "Candid Cream 30g": "all",
    "Telma": 0.85,
    "Montair LC": 0.85,
    "Ascoril LS Syrup 100ml": 0.8,
    "Accu-Chek Active Test Strips": 0.75,
    "Electral ORS Powder": 0.75,
    "Dolo": 0.3,
    "Pan-D": 0.2,
    "Benadryl Cough Syrup 150ml": 0.15,
}


def _plain(value):
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    if isinstance(value, Decimal):
        return float(value)
    return value


def _code(name: str) -> str:
    letters = "".join(ch for ch in name.upper() if ch.isalpha())
    return (letters[:2] or "MD")


async def main(store_id: str, backup_path: str) -> None:
    db = await create_postgres_database(get_settings().asyncpg_url)
    pool = db.pool
    try:
        # 1. Back up everything that is about to go.
        backup: dict = {"store_id": store_id, "taken_at": datetime.now().isoformat(), "tables": {}, "documents": {}}
        async with pool.acquire() as conn:
            for table in STOCK_TABLES:
                rows = await conn.fetch(f"SELECT * FROM {table} WHERE store_id::text = $1", store_id)
                backup["tables"][table] = [{k: _plain(v) for k, v in dict(r).items()} for r in rows]
            for coll in DOC_COLLECTIONS:
                rows = await conn.fetch(
                    "SELECT document_id, payload FROM app_documents WHERE collection = $1 AND payload->>'store_id' = $2",
                    coll, store_id,
                )
                backup["documents"][coll] = [
                    {"document_id": r["document_id"], "payload": json.loads(r["payload"]) if isinstance(r["payload"], str) else r["payload"]}
                    for r in rows
                ]
        Path(backup_path).parent.mkdir(parents=True, exist_ok=True)
        Path(backup_path).write_text(json.dumps(backup, indent=1, default=str))
        print("backup:", backup_path, {t: len(v) for t, v in backup["tables"].items()},
              {c: len(v) for c, v in backup["documents"].items()})

        # 2. Remove the old stock.
        async with pool.acquire() as conn:
            async with conn.transaction():
                for table in STOCK_TABLES:
                    await conn.execute(f"DELETE FROM {table} WHERE store_id::text = $1", store_id)
                for coll in DOC_COLLECTIONS:
                    await conn.execute(
                        "DELETE FROM app_documents WHERE collection = $1 AND payload->>'store_id' = $2", coll, store_id
                    )
        print("cleared old medicines and stock")

        # 3. Add the 20 medicines, 5 batches each.
        shop = ShopCatalogue(db, store_id)
        today = date.today()
        for (name, generic, maker, strength, s_unit, form, category, unit, pack, per_pack,
             reorder, mrp, base_qty) in MEDICINES:
            data = {
                "brand_name": name,
                "generic_name": generic,
                "manufacturer": maker,
                "form": form,
                "category": category,
                "base_unit": unit,
                "unit_conversions": [{"pack_unit": pack, "factor": per_pack}],
                "low_stock_threshold": reorder,
            }
            if strength is not None:
                data["strength_value"] = strength
                data["strength_unit"] = s_unit
            created = await shop.create(data)
            pid = created["id"]
            async with pool.acquire() as conn:
                await conn.execute(
                    "UPDATE stock_products SET selling_price = $3 WHERE store_id = $1 AND product_id = $2",
                    store_id, pid, mrp,
                )
                for days, share in LOTS:
                    expiry = today + timedelta(days=days)
                    qty = max(1, round(base_qty * share))
                    await stock.receive(
                        conn, store_id,
                        product_id=pid,
                        batch_number=f"{_code(name)}{expiry:%y%m}{abs(days) % 97:02d}",
                        expiry_date=expiry,
                        quantity=qty,
                        mrp=mrp,
                        purchase_rate=round(mrp * 0.72, 2),
                        base_unit=unit,
                        notes="Opening stock",
                    )
                sale = SALES.get(name)
                if sale:
                    unexpired = await conn.fetchval(
                        """SELECT COALESCE(SUM(current_quantity), 0) FROM batches
                            WHERE store_id = $1 AND product_id = $2 AND expiry_date >= $3""",
                        store_id, pid, today,
                    )
                    sell = float(unexpired) if sale == "all" else round(float(unexpired) * sale)
                    if sell > 0:
                        await stock.issue_fefo(conn, store_id, pid, sell, notes="Sales")
            print(f"  {created['brand_name']:<34} {category:<13} {form:<9} {unit}")
    finally:
        await db.close()


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    asyncio.run(main(sys.argv[1], sys.argv[2]))
