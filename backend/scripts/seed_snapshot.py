"""Load the shared starting data from ``backend/seed_data/snapshot``.

Run on a fresh database, after ``init_db`` and ``seed_catalog``:

    python -m scripts.init_db
    python -m scripts.seed_catalog
    python -m scripts.seed_snapshot

Seeded users sign in with ``SEED_OWNER_PASSWORD`` from ``backend/.env``; the
Super Admin uses ``SEED_SUPERADMIN_PASSWORD`` when it is set.
Rows that already exist are skipped, so running it twice is safe. Everything
loads in one transaction: if anything fails, nothing is written.

To refresh the files from your own database, run
``python -m scripts.export_seed_snapshot``.
"""

from __future__ import annotations

import asyncio
import csv
import json
from pathlib import Path

import asyncpg

from app.common.security import hash_password
from app.core.config import get_settings
from app.db.migrate_m4_complete import MIGRATION_SQL as PURCHASE_INVOICE_SQL
from app.modules.stock_import.tables import ensure_import_tables
from app.modules.supplier_ledger.tables import ensure_ledger_tables
from app.modules.udhaar_credit_payments.bill_sync import sync_existing_bills
from scripts.move_demo_shop_data import move_demo_shop_data

SNAPSHOT_DIR = Path(__file__).resolve().parent.parent / "seed_data" / "snapshot"


def _load_order(tables: list[str], edges: list[tuple[str, str]]) -> list[str]:
    """Parents before children, so foreign keys are satisfied."""
    wanted = set(tables)
    parents: dict[str, set[str]] = {t: set() for t in tables}
    for child, parent in edges:
        if child in wanted and parent in wanted and child != parent:
            parents[child].add(parent)
    ordered: list[str] = []
    done: set[str] = set()
    while len(ordered) < len(tables):
        ready = sorted(t for t in tables if t not in done and parents[t] <= done)
        if not ready:
            raise RuntimeError(f"Circular foreign keys among: {sorted(wanted - done)}")
        ordered.extend(ready)
        done.update(ready)
    return ordered


async def seed_snapshot() -> dict[str, int]:
    settings = get_settings()
    dsn = settings.asyncpg_url
    if not dsn:
        raise RuntimeError("Set DATABASE_URL in backend/.env before seeding.")
    password = settings.seed_owner_password.strip()
    if not password:
        raise RuntimeError("Set SEED_OWNER_PASSWORD in backend/.env before seeding.")

    manifest = json.loads((SNAPSHOT_DIR / "manifest.json").read_text(encoding="utf-8"))
    tables = sorted(manifest["tables"])
    password_hash = hash_password(password)
    # Super Admin accounts get their own password when one is set; otherwise
    # they share the owner's, as before.
    admin_password = settings.seed_superadmin_password.strip()
    admin_hash = hash_password(admin_password) if admin_password else password_hash

    # Tables the API otherwise creates on first use.
    pool = await asyncpg.create_pool(dsn, min_size=1, max_size=1)
    try:
        await pool.execute(PURCHASE_INVOICE_SQL)
        await ensure_import_tables(pool)
        await ensure_ledger_tables(pool)
    finally:
        await pool.close()

    inserted: dict[str, int] = {}
    conn = await asyncpg.connect(dsn)
    try:
        existing = {
            r["table_name"]
            for r in await conn.fetch(
                """SELECT table_name FROM information_schema.tables
                   WHERE table_schema = 'public'"""
            )
        }
        missing = [t for t in tables if t not in existing]
        if missing:
            raise RuntimeError(
                f"Tables missing: {', '.join(missing)}. Run `python -m scripts.init_db` first."
            )
        edges = [
            (r["child"], r["parent"])
            for r in await conn.fetch(
                """SELECT c.conrelid::regclass::text AS child,
                          c.confrelid::regclass::text AS parent
                   FROM pg_constraint c WHERE c.contype = 'f'"""
            )
        ]

        async with conn.transaction():
            for table in _load_order(tables, edges):
                path = SNAPSHOT_DIR / f"{table}.csv"
                with path.open(encoding="utf-8", newline="") as fh:
                    columns = next(csv.reader(fh))
                cols = ", ".join(f'"{c}"' for c in columns)
                temp = f"_seed_{table}"
                await conn.execute(
                    f'CREATE TEMP TABLE "{temp}" ON COMMIT DROP AS '
                    f'SELECT {cols} FROM "{table}" WITH NO DATA'
                )
                await conn.copy_to_table(
                    temp, source=path, columns=columns, format="csv", header=True
                )
                if table == "users":
                    await conn.execute(
                        f'UPDATE "{temp}" SET password_hash = '
                        f"CASE WHEN role = 'SUPER_ADMIN' THEN $2 ELSE $1 END",
                        password_hash,
                        admin_hash,
                    )
                status = await conn.execute(
                    f'INSERT INTO "{table}" ({cols}) OVERRIDING SYSTEM VALUE '
                    f'SELECT {cols} FROM "{temp}" ON CONFLICT DO NOTHING'
                )
                inserted[table] = int(status.rsplit(" ", 1)[-1])

                # Keep auto-increment ids ahead of the seeded rows.
                for col in columns:
                    seq = await conn.fetchval(
                        "SELECT pg_get_serial_sequence($1, $2)", f'public."{table}"', col
                    )
                    if seq:
                        await conn.execute(
                            f'SELECT setval($1, (SELECT max("{col}") FROM "{table}")) '
                            f'WHERE EXISTS (SELECT 1 FROM "{table}")',
                            seq,
                        )

        # The snapshot's customers, refills and special orders were saved under
        # the old demo shop 's1'; put them in the owner's real shop, where the
        # app now reads them.
        moved = await move_demo_shop_data(conn, apply=True)
        if moved:
            print(f"  moved {sum(moved.values())} demo-shop rows to the owner's shop")
        # Udhaar bills in the snapshot belong in the Udhaar book too.
        async with conn.transaction():
            added = await sync_existing_bills(conn)
        if added:
            print(f"  added {added} udhaar bill(s) to the Udhaar book")
    finally:
        await conn.close()
    return inserted


def main() -> None:
    inserted = asyncio.run(seed_snapshot())
    for table, count in sorted(inserted.items()):
        print(f"  {table}: {count} added")
    print(f"Seed snapshot loaded: {sum(inserted.values())} rows.")


if __name__ == "__main__":
    main()
