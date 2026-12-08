"""Move every shop's stock from the old inventory_items table into the single
stock list (the batch ledger). Safe to run more than once: each old row is
posted once, keyed by its id.

Usage: python -m scripts.migrate_stock_to_ledger
"""

from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone

import asyncpg

from app.core.config import get_settings
from app.modules.stock import core as stock


async def migrate() -> None:
    settings = get_settings()
    conn = await asyncpg.connect(settings.asyncpg_url)
    moved = skipped = 0
    try:
        rows = await conn.fetch(
            "SELECT * FROM inventory_items WHERE archived = FALSE ORDER BY store_id, medicine_name"
        )
        for row in rows:
            key = f"MIGRATE-INV-{row['id']}"
            store_id = str(row["store_id"])
            async with conn.transaction():
                if await conn.fetchval(
                    "SELECT 1 FROM stock_transactions WHERE store_id = $1 AND idempotency_key = $2",
                    store_id,
                    key,
                ):
                    skipped += 1
                    continue
                product_id = await stock.ensure_product(
                    conn,
                    store_id,
                    name=row["medicine_name"],
                    barcode=row["barcode"],
                    selling_price=float(row["selling_price"] or 0),
                    reorder_level=int(row["reorder_level"] or stock.DEFAULT_REORDER_LEVEL),
                )
                expiry = row["expiry_date"] or (datetime.now(timezone.utc) + timedelta(days=365))
                quantity = int(row["quantity"] or 0)
                batch_number = (row["batch_number"] or f"OPEN-{str(row['id'])[:6]}").upper()
                if quantity > 0:
                    await stock.receive(
                        conn,
                        store_id,
                        product_id=product_id,
                        batch_number=batch_number,
                        expiry_date=expiry,
                        quantity=quantity,
                        mrp=float(row["selling_price"] or 0),
                        movement_type=stock.ADJUST_ADD,
                        source={"type": "MIGRATION", "inventoryItemId": str(row["id"])},
                        idempotency_key=key,
                        notes="Opening stock (moved from the old stock list)",
                    )
                else:
                    # Keep out-of-stock medicines visible as an empty batch.
                    await conn.execute(
                        """INSERT INTO batches
                             (id, store_id, product_id, batch_number, expiry_date, mrp, purchase_rate,
                              current_quantity, base_unit, is_active, created_at, updated_at)
                           VALUES ($1, $2, $3, $4, $5, $6, 0, 0, 'TABLET', TRUE, now(), now())
                           ON CONFLICT (store_id, product_id, batch_number) DO NOTHING""",
                        stock._new_id("BAT"),
                        store_id,
                        product_id,
                        batch_number,
                        stock.parse_expiry(expiry),
                        float(row["selling_price"] or 0),
                    )
                    await conn.execute(
                        """INSERT INTO stock_transactions
                             (id, store_id, product_id, batch_id, batch_number, movement_type, quantity,
                              base_unit, entered_quantity, entered_unit, conversion_factor, source_document,
                              idempotency_key, is_inferred, notes, created_at)
                           SELECT $1::varchar, $2::varchar, $3::varchar, b.id, b.batch_number,
                                  'ADJUSTMENT_ADD', 0, 'TABLET', 0, 'TABLET', 1,
                                  '{"type": "MIGRATION"}'::json, $4::varchar, FALSE,
                                  'Opening stock (moved, out of stock)', now()
                             FROM batches b
                            WHERE b.store_id = $2::varchar AND b.product_id = $3::varchar
                              AND b.batch_number = $5::varchar""",
                        stock._new_id("TX"),
                        store_id,
                        product_id,
                        key,
                        batch_number,
                    )
                moved += 1
    finally:
        await conn.close()
    print(f"Moved {moved} stock line(s) into the single stock list; {skipped} already moved.")


if __name__ == "__main__":
    asyncio.run(migrate())
