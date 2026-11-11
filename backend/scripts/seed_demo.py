"""Master idempotent demo seed script for full local pharmacy development."""

import asyncio
from datetime import datetime, timedelta, timezone
from typing import Any

import asyncpg

from app.common.identity import is_probably_email, normalize_email, normalize_phone
from app.common.security import hash_password
from app.core.config import get_settings
from app.db.postgres import create_postgres_database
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


async def seed_demo_data() -> str:
    settings = get_settings()
    if not settings.DATABASE_URL.strip():
        raise RuntimeError("Set DATABASE_URL in backend/.env before seeding.")
    if (
        not settings.seed_superadmin_password.strip()
        or not settings.seed_owner_password.strip()
    ):
        raise RuntimeError(
            "Set SEED_SUPERADMIN_PASSWORD and SEED_OWNER_PASSWORD "
            "in backend/.env before seeding."
        )

    pool = await asyncpg.create_pool(settings.asyncpg_url, min_size=1, max_size=2)
    try:
        async with pool.acquire() as conn:
            async with conn.transaction():
                admin_identifier = settings.seed_superadmin_identifier.strip()
                admin_email = (
                    normalize_email(admin_identifier)
                    if is_probably_email(admin_identifier)
                    else None
                )
                admin_phone = (
                    None
                    if admin_email
                    else normalize_phone(admin_identifier)
                )
                admin_id = await conn.fetchval(
                    """SELECT id FROM users
                       WHERE ($1::text IS NOT NULL AND email_normalized = $1)
                          OR ($2::text IS NOT NULL AND phone_e164 = $2)
                       LIMIT 1""",
                    admin_email,
                    admin_phone,
                )
                if admin_id is None:
                    admin_id = await conn.fetchval(
                        """INSERT INTO users
                           (full_name, role, password_hash, status,
                            email_normalized, phone_e164)
                           VALUES ('Super Admin', 'SUPER_ADMIN', $1, 'ACTIVE', $2, $3)
                           RETURNING id""",
                        hash_password(settings.seed_superadmin_password),
                        admin_email,
                        admin_phone,
                    )

                owner_identifier = settings.seed_owner_identifier.strip()
                owner_email = (
                    normalize_email(owner_identifier)
                    if is_probably_email(owner_identifier)
                    else None
                )
                owner_phone = (
                    None if owner_email else normalize_phone(owner_identifier)
                )
                owner_id = await conn.fetchval(
                    """SELECT id FROM users
                       WHERE ($1::text IS NOT NULL AND email_normalized = $1)
                          OR ($2::text IS NOT NULL AND phone_e164 = $2)
                       LIMIT 1""",
                    owner_email,
                    owner_phone,
                )
                if owner_id is None:
                    owner_id = await conn.fetchval(
                        """INSERT INTO users
                           (full_name, role, password_hash, status, must_change_password,
                            email_normalized, phone_e164)
                           VALUES ('Demo Owner', 'SHOP_OWNER', $1, 'INVITED', TRUE, $2, $3)
                           RETURNING id""",
                        hash_password(settings.seed_owner_password),
                        owner_email,
                        owner_phone,
                    )

                shop_id = await conn.fetchval(
                    "SELECT id FROM shops WHERE owner_user_id = $1 LIMIT 1",
                    owner_id,
                )
                if shop_id is None:
                    shop_id = await conn.fetchval(
                        """INSERT INTO shops
                           (shop_name, owner_user_id, address, phone_e164, status, created_by)
                           VALUES (
                             'MediShop Demo Pharmacy', $1,
                             '{"city":"Bengaluru","line1":"12 MG Road","state":"Karnataka","postalCode":"560001"}',
                             $2, 'ACTIVE', $3
                           )
                           RETURNING id""",
                        owner_id,
                        owner_phone,
                        admin_id,
                    )
                await conn.execute(
                    "UPDATE users SET owner_store_id = $1 WHERE id = $2",
                    shop_id,
                    owner_id,
                )

                # Seed starter relational inventory_items for the demo shop idempotently
                now_dt = datetime.now(timezone.utc)
                starter_items = [
                    ("Dolo 650mg Tablet", "8901001000101", "BAT-MAIN-01", now_dt + timedelta(days=540), 120, 32.0, 20),
                    ("Augmentin 625 Duo", "8901001000102", "BAT-MAIN-02", now_dt + timedelta(days=20), 8, 210.0, 15),
                    ("Pan 40 Tablet", "8901001000103", "BAT-MAIN-03", now_dt + timedelta(days=400), 90, 115.0, 20),
                    ("Azithral 500 Tablet", "8901001000105", "BAT-AZ-01", now_dt + timedelta(days=25), 5, 130.0, 10),
                    ("Betadine Ointment", "8901001000106", "BAT-BT-01", now_dt + timedelta(days=600), 40, 95.0, 10),
                    ("Cetzine 10 Tablet", "8901001000113", "BAT-CT-01", now_dt + timedelta(days=480), 75, 22.0, 15),
                ]
                for med_name, barcode, batch_no, exp_dt, qty, price, reorder in starter_items:
                    item_id = await conn.fetchval(
                        """INSERT INTO inventory_items
                           (store_id, medicine_name, barcode, batch_number, expiry_date,
                            quantity, selling_price, reorder_level, created_by, archived,
                            created_at, updated_at)
                           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, FALSE, $10, $10)
                           ON CONFLICT (store_id, barcode, batch_number) DO NOTHING
                           RETURNING id""",
                        shop_id,
                        med_name,
                        barcode,
                        batch_no,
                        exp_dt,
                        qty,
                        price,
                        reorder,
                        owner_id,
                        now_dt,
                    )
                    if item_id is not None and qty > 0:
                        await conn.execute(
                            """INSERT INTO stock_movements
                               (store_id, item_id, movement_type, quantity, reason,
                                created_by, client_ref, created_at)
                               VALUES ($1, $2, 'IN', $3, 'Opening demo stock', $4, $5, $6)
                               ON CONFLICT DO NOTHING""",
                            shop_id,
                            item_id,
                            qty,
                            owner_id,
                            f"opening-stock:{item_id}",
                            now_dt,
                        )
    finally:
        await pool.close()

    print("Demo administrator, owner, and shop are ready.")
    print("Credentials are configured in backend/.env.")
    return str(shop_id)


async def main() -> None:
    shop_id = await seed_demo_data()

    settings = get_settings()
    if settings.asyncpg_url.strip():
        db = await create_postgres_database(settings.asyncpg_url)
        try:
            results = await seed_all(db)
            if shop_id:
                await seed_suppliers(db, store_id=shop_id)
            print("Idempotent Demo Seeding Completed:")
            print(f"  Products: {results['catalogue']} inserted")
            print(f"  Suppliers: {results['suppliers']} inserted")
            print(f"  Inventory Batches: {results['inventory']} inserted")
        finally:
            await db.close()


if __name__ == "__main__":
    asyncio.run(main())
