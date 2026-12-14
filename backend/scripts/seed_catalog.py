"""Load the merged master catalogue into PostgreSQL.

Run after ``init_db``:

    python -m scripts.seed_catalog            # skip when already populated
    python -m scripts.seed_catalog --force    # replace existing rows

The source is ``backend/data/master_catalog.csv``, produced by
``scripts/build_master_catalog.py`` from the supplied product exports. Each
row is copied as a catalogue item with a stable barcode, so re-running is
idempotent and a shop that imported an item keeps the same barcode.
"""

from __future__ import annotations

import argparse
import asyncio

import asyncpg

from app.core.config import get_settings
from app.modules.catalog import master

BATCH = 5_000


async def seed_catalog(force: bool = False) -> dict[str, int]:
    settings = get_settings()
    dsn = settings.database_dsn
    if not dsn:
        raise RuntimeError(
            "Set DATABASE_URL (or POSTGRES_URL) in backend/.env before seeding."
        )
    if not master.available():
        raise RuntimeError(
            f"{master.MASTER_CSV} is missing; run "
            "`python -m scripts.build_master_catalog` first."
        )

    pool = await asyncpg.create_pool(dsn, min_size=1, max_size=2)
    try:
        async with pool.acquire() as conn:
            if force:
                await conn.execute("TRUNCATE catalog_items")
            existing = int(await conn.fetchval("SELECT COUNT(*) FROM catalog_items"))
            if existing and not force:
                print(f"catalog_items already has {existing:,} rows; nothing to do.")
                return {"seeded": 0, "existing": existing}

            seeded = 0
            async with conn.transaction():
                for batch in master.record_batches(BATCH):
                    await conn.copy_records_to_table(
                        "catalog_items",
                        records=batch,
                        columns=master.COPY_COLUMNS,
                    )
                    seeded += len(batch)
            print(f"Seeded {seeded:,} catalogue items from {master.MASTER_CSV.name}.")
            return {"seeded": seeded, "existing": existing}
    finally:
        await pool.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--force",
        action="store_true",
        help="replace the current catalogue rows instead of skipping",
    )
    args = parser.parse_args()
    asyncio.run(seed_catalog(force=args.force))


if __name__ == "__main__":
    main()
