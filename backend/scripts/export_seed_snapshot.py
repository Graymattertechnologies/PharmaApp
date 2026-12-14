"""Save the current database rows as seed files a teammate can load.

Writes one CSV per table into ``backend/seed_data/snapshot`` so that
``python -m scripts.seed_snapshot`` can rebuild the same data on a fresh
database. Run this when you want to refresh the shared starting data:

    python -m scripts.export_seed_snapshot

Left out on purpose:
- ``catalog_items``: loaded from ``data/master_catalog.csv`` by ``seed_catalog``.
- Sign-in sessions, idempotency keys and sent-email logs: machine-local noise.
- Password hashes: blanked here; ``seed_snapshot`` sets every seeded user's
  password from ``SEED_OWNER_PASSWORD`` in ``backend/.env``.

Review the files before committing: they contain whatever you typed into the
app (customer names, phone numbers). Use test data only.
"""

from __future__ import annotations

import asyncio
import csv
import io
import json
from pathlib import Path

import asyncpg

from app.core.config import get_settings

SNAPSHOT_DIR = Path(__file__).resolve().parent.parent / "seed_data" / "snapshot"

SKIP_TABLES = {
    "catalog_items",
    "sessions",
    "idempotency_keys",
    "email_logs",
    "alembic_version",
    # Left in some databases by another app version; this code never creates them.
    "support_tickets",
    "support_ticket_events",
    "support_ticket_attachments",
    "support_ticket_attachment_blobs",
}
# app_documents collections that are retry bookkeeping, not data.
SKIP_DOCUMENT_COLLECTIONS = {"idempotency_records"}
BLANK_COLUMNS = {("users", "password_hash")}


async def export_snapshot() -> dict[str, int]:
    dsn = get_settings().asyncpg_url
    if not dsn:
        raise RuntimeError("Set DATABASE_URL in backend/.env before exporting.")

    SNAPSHOT_DIR.mkdir(parents=True, exist_ok=True)
    for old in SNAPSHOT_DIR.glob("*.csv"):
        old.unlink()

    counts: dict[str, int] = {}
    conn = await asyncpg.connect(dsn)
    try:
        tables = [
            r["table_name"]
            for r in await conn.fetch(
                """SELECT table_name FROM information_schema.tables
                   WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
                   ORDER BY table_name"""
            )
        ]
        for table in tables:
            if table in SKIP_TABLES:
                continue
            columns = [
                r["column_name"]
                for r in await conn.fetch(
                    """SELECT column_name FROM information_schema.columns
                       WHERE table_schema = 'public' AND table_name = $1
                         AND is_generated = 'NEVER'
                       ORDER BY ordinal_position""",
                    table,
                )
            ]
            select_cols = ", ".join(
                "NULL" if (table, c) in BLANK_COLUMNS else f'"{c}"' for c in columns
            )
            where = ""
            if table == "app_documents":
                skipped = ", ".join(f"'{c}'" for c in sorted(SKIP_DOCUMENT_COLLECTIONS))
                where = f" WHERE collection NOT IN ({skipped})"
            order = " ORDER BY 1"
            query = f'SELECT {select_cols} FROM "{table}"{where}{order}'
            count = await conn.fetchval(f"SELECT count(*) FROM ({query}) s")
            if not count:
                continue

            buffer = io.BytesIO()
            await conn.copy_from_query(
                query, output=buffer, format="csv", header=False
            )
            path = SNAPSHOT_DIR / f"{table}.csv"
            with path.open("w", encoding="utf-8", newline="") as fh:
                csv.writer(fh, lineterminator="\n").writerow(columns)
                fh.write(buffer.getvalue().decode("utf-8"))
            counts[table] = count
    finally:
        await conn.close()

    (SNAPSHOT_DIR / "manifest.json").write_text(
        json.dumps({"tables": counts}, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return counts


def main() -> None:
    counts = asyncio.run(export_snapshot())
    for table, count in sorted(counts.items()):
        print(f"  {table}: {count}")
    print(f"Saved {sum(counts.values())} rows from {len(counts)} tables to {SNAPSHOT_DIR}")


if __name__ == "__main__":
    main()
