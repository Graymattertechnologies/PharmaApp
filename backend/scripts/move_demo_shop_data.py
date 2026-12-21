"""Move customers, refills, udhaar and special orders off the demo shop 's1'.

The app used to save these to a fixed demo shop id ``s1`` while bills, stock
and the Home figures used the signed-in shop's real id, so Home never saw any
udhaar. The app now uses the signed-in shop everywhere; this moves the rows
already saved under ``s1`` to the real shop so nothing seems to disappear.

    python -m scripts.move_demo_shop_data            # show what would move
    python -m scripts.move_demo_shop_data --apply    # move it

By default the rows go to the shop of the owner in ``SEED_OWNER_IDENTIFIER``
(the demo owner you sign in with). Pass ``--to <shop id>`` to choose another.

Everything runs in one transaction: if anything fails, nothing changes.
Running it again after a move finds nothing to do. ``seed_snapshot`` runs it
too, so a fresh setup is already correct.
"""

from __future__ import annotations

import argparse
import asyncio

import asyncpg

from app.core.config import get_settings

DEMO_STORE_ID = "s1"


async def _target_store(conn: asyncpg.Connection, identifier: str) -> str | None:
    value = await conn.fetchval(
        """SELECT owner_store_id::text FROM users
            WHERE (phone_e164 = $1 OR email_normalized = lower($1))
              AND owner_store_id IS NOT NULL
            LIMIT 1""",
        identifier.strip(),
    )
    return str(value) if value else None


async def _tables_to_move(conn: asyncpg.Connection) -> dict[str, int]:
    """Tables with a text store_id column that hold rows for the demo shop."""
    rows = await conn.fetch(
        """SELECT table_name FROM information_schema.columns
            WHERE table_schema = 'public' AND column_name = 'store_id'
              AND data_type IN ('character varying', 'text')
            ORDER BY table_name"""
    )
    counts: dict[str, int] = {}
    for r in rows:
        table = r["table_name"]
        n = await conn.fetchval(f'SELECT COUNT(*) FROM "{table}" WHERE store_id = $1', DEMO_STORE_ID)
        if n:
            counts[table] = int(n)
    return counts


async def move_demo_shop_data(
    conn: asyncpg.Connection,
    *,
    target: str | None = None,
    apply: bool = False,
) -> dict[str, int]:
    """Move every 's1' row to ``target``. Returns rows per table."""
    settings = get_settings()
    target = target or await _target_store(conn, settings.seed_owner_identifier)
    if not target:
        raise RuntimeError(
            "Could not find the owner's shop. Pass --to <shop id> "
            "or check SEED_OWNER_IDENTIFIER in backend/.env."
        )
    if target == DEMO_STORE_ID:
        raise RuntimeError("The target shop cannot be the demo shop itself.")
    counts = await _tables_to_move(conn)
    if not apply or not counts:
        return counts

    tables = list(counts)
    async with conn.transaction():
        # Customers are linked to their refills, udhaar and orders by
        # (store_id, customer_id), so the links are lifted while every table
        # changes shop together, then put back. Putting them back re-checks
        # every row, so a broken link stops the move and nothing changes.
        fks = await conn.fetch(
            """SELECT c.conname, c.conrelid::regclass::text AS tbl,
                      pg_get_constraintdef(c.oid) AS def
                 FROM pg_constraint c
                WHERE c.contype = 'f'
                  AND (c.conrelid::regclass::text = ANY($1::text[])
                       OR c.confrelid::regclass::text = ANY($1::text[]))""",
            tables,
        )
        for fk in fks:
            await conn.execute(f'ALTER TABLE {fk["tbl"]} DROP CONSTRAINT "{fk["conname"]}"')
        for table in tables:
            await conn.execute(
                f'UPDATE "{table}" SET store_id = $1 WHERE store_id = $2', target, DEMO_STORE_ID
            )
        for fk in fks:
            await conn.execute(f'ALTER TABLE {fk["tbl"]} ADD CONSTRAINT "{fk["conname"]}" {fk["def"]}')
    return counts


async def _main(target: str | None, apply: bool) -> None:
    settings = get_settings()
    if not settings.asyncpg_url:
        raise RuntimeError("Set DATABASE_URL in backend/.env first.")
    conn = await asyncpg.connect(settings.asyncpg_url)
    try:
        resolved = target or await _target_store(conn, settings.seed_owner_identifier)
        counts = await move_demo_shop_data(conn, target=resolved, apply=apply)
    finally:
        await conn.close()
    if not counts:
        print("Nothing saved under the demo shop 's1'. Nothing to move.")
        return
    for table, n in counts.items():
        print(f"  {table}: {n} rows")
    if apply:
        print(f"Moved {sum(counts.values())} rows from 's1' to shop {resolved}.")
    else:
        print(f"These rows would move from 's1' to shop {resolved}. Run again with --apply to move them.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--to", dest="target", help="shop id to move the rows to")
    parser.add_argument("--apply", action="store_true", help="move the rows (otherwise only show them)")
    args = parser.parse_args()
    asyncio.run(_main(args.target, args.apply))


if __name__ == "__main__":
    main()
