"""Bring tickets from the first version of the support screens into the current ones.

That version saved to ``support_tickets``; the app now reads ``tickets``, so the
older tickets stopped showing. This copies them with their messages and files.
The old tables are only read, and running it again copies nothing twice.

    python -m scripts.copy_old_tickets            # show what would be copied
    python -m scripts.copy_old_tickets --apply    # copy
"""

from __future__ import annotations

import asyncio
import sys
from typing import Any

import asyncpg

from app.core.config import get_settings
from app.modules.offline_sync_reliability.ticket_store import ensure_ticket_tables


async def copy_old_tickets(pool: Any, *, apply: bool) -> list[str]:
    """Copy what is missing; returns the numbers of those tickets."""
    if not await pool.fetchval("SELECT to_regclass('support_tickets')"):
        return []
    await ensure_ticket_tables(pool)
    async with pool.acquire() as conn, conn.transaction():
        rows = await conn.fetch(
            """SELECT * FROM support_tickets o
                WHERE store_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tickets t WHERE t.id = o.id)
                ORDER BY created_at"""
        )
        if not apply or not rows:
            return [r["ticket_number"] for r in rows]
        # New tickets continue after the highest old number.
        await conn.execute(
            """SELECT setval('ticket_number_seq', GREATEST(
                 (SELECT CASE WHEN is_called THEN last_value ELSE last_value - 1 END FROM ticket_number_seq),
                 (SELECT max(substring(ticket_number FROM '[0-9]+$')::bigint) FROM support_tickets), 1001))"""
        )
        numbers = []
        for row in rows:
            number = row["ticket_number"]
            if await conn.fetchval("SELECT 1 FROM tickets WHERE ticket_number = $1", number):
                number = f"TKT-{await conn.fetchval('''SELECT nextval('ticket_number_seq')''')}"
            numbers.append(number)
            await conn.execute(
                """INSERT INTO tickets
                     (id, ticket_number, store_id, created_by_user_id, client_request_id, subject, description,
                      category, priority, status, related_operation_id, related_module, assigned_to_user_id,
                      last_activity_by, last_activity_at, resolved_at, closed_at, created_at, updated_at)
                   SELECT id, $2, store_id::text, created_by_user_id::text, client_request_id::text, subject,
                          description, category, priority, status, related_operation_id, related_module,
                          assigned_to_user_id::text, last_activity_by, last_activity_at, resolved_at, closed_at,
                          created_at, updated_at
                     FROM support_tickets WHERE id = $1""",
                row["id"],
                number,
            )
            # Lines saved in the same instant keep their order (seq) through the added microseconds.
            await conn.execute(
                """INSERT INTO ticket_events
                     (id, ticket_id, store_id, type, visibility, author_role, author_user_id, body,
                      from_status, to_status, attachment_ids, meta, created_at)
                   SELECT id, ticket_id, $2, type, visibility, author_role, author_user_id::text, body,
                          from_status, to_status, attachment_ids::text[], meta,
                          created_at + (row_number() OVER (PARTITION BY created_at ORDER BY seq) - 1)
                                       * interval '1 microsecond'
                     FROM support_ticket_events WHERE ticket_id = $1""",
                row["id"],
                str(row["store_id"]),
            )
            await conn.execute(
                """INSERT INTO ticket_attachments
                     (id, ticket_id, store_id, file_name, content_type, size, data, created_at)
                   SELECT a.id, a.ticket_id, $2, a.file_name, a.content_type, a.size, b.data, a.created_at
                     FROM support_ticket_attachments a
                     JOIN support_ticket_attachment_blobs b ON b.attachment_id = a.id
                    WHERE a.ticket_id = $1""",
                row["id"],
                str(row["store_id"]),
            )
        return numbers


async def main() -> None:
    apply = "--apply" in sys.argv[1:]
    async with asyncpg.create_pool(get_settings().asyncpg_url, min_size=1, max_size=2) as pool:
        numbers = await copy_old_tickets(pool, apply=apply)
    print(f"{'Copied' if apply else 'Would copy'} {len(numbers)} ticket(s): {', '.join(numbers) or '-'}")


if __name__ == "__main__":
    asyncio.run(main())
