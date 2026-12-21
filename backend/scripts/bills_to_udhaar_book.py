"""Add bills already sold on udhaar to the Udhaar book.

New udhaar bills are written to the Udhaar book as they are saved. Bills saved
before that only changed the billing customer's balance, so the Udhaar book
does not show them. This adds each such bill once (what it still has unpaid),
finding the customer by phone or adding them to the customer list.

    python -m scripts.bills_to_udhaar_book

Safe to run again: bills already in the Udhaar book are skipped. Everything
runs in one transaction. ``seed_snapshot`` runs it too.
"""

from __future__ import annotations

import asyncio

import asyncpg

from app.core.config import get_settings
from app.modules.udhaar_credit_payments.bill_sync import sync_existing_bills


async def _main() -> None:
    settings = get_settings()
    if not settings.asyncpg_url:
        raise RuntimeError("Set DATABASE_URL in backend/.env first.")
    conn = await asyncpg.connect(settings.asyncpg_url)
    try:
        async with conn.transaction():
            added = await sync_existing_bills(conn)
    finally:
        await conn.close()
    print(f"Added {added} udhaar bill(s) to the Udhaar book." if added else "Every udhaar bill is already in the Udhaar book.")


def main() -> None:
    asyncio.run(_main())


if __name__ == "__main__":
    main()
