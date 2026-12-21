"""Udhaar on a bill is written to the Udhaar book (real PostgreSQL schema).

Runs inside a transaction that is rolled back, so nothing is kept. Skipped
when the local database is not reachable.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from uuid import uuid4

import asyncpg
import pytest

from app.core.config import get_settings
from app.modules.udhaar_credit_payments import bill_sync

# Read before the shared test setup blanks DATABASE_URL for isolated tests.
_DB_URL = get_settings().asyncpg_url
STORE = "test-store-bill-sync"


@pytest.fixture
def anyio_backend():
    return "asyncio"


async def _connect():
    if not _DB_URL.strip():
        pytest.skip("DATABASE_URL is not configured")
    try:
        return await asyncpg.connect(_DB_URL, timeout=3)
    except Exception as exc:  # pragma: no cover - depends on the machine
        pytest.skip(f"PostgreSQL not reachable: {exc}")


async def _balance(conn, customer_id):
    return await conn.fetchval(
        "SELECT balance_paise FROM udhaar_accounts WHERE store_id = $1 AND customer_id = $2",
        STORE, customer_id,
    )


def _bill(**extra):
    bill = {
        "id": str(uuid4()),
        "invoice_number": "INV-TEST-1",
        "customer_name": "Ravi",
        "customer_phone": "+91 98765 43210",
        "due_amount": 255.9,
        "created_at": datetime.now(timezone.utc),
    }
    bill.update(extra)
    return bill


@pytest.mark.anyio
async def test_udhaar_bill_payments_and_reversal_reach_the_udhaar_book():
    conn = await _connect()
    tr = conn.transaction()
    await tr.start()
    try:
        bill = _bill()
        assert await bill_sync.record_bill_credit(conn, STORE, bill, "owner-1") == 25590
        customer = await conn.fetchrow(
            "SELECT id, name, mobile FROM crm_customers WHERE store_id = $1", STORE
        )
        # A new customer, with the phone saved the way the customer list saves it.
        assert customer["name"] == "Ravi" and customer["mobile"] == "9876543210"
        assert await _balance(conn, customer["id"]) == 25590

        # Saving the same bill again (a retry) writes nothing more.
        assert await bill_sync.record_bill_credit(conn, STORE, bill, "owner-1") == 0

        # A later payment on the bill pays down the book, once.
        pay_id = str(uuid4())
        assert await bill_sync.record_bill_payment(conn, STORE, bill, pay_id, 100, "UPI", "owner-1") == 10000
        assert await bill_sync.record_bill_payment(conn, STORE, bill, pay_id, 100, "UPI", "owner-1") == 0
        assert await _balance(conn, customer["id"]) == 15590
        mode = await conn.fetchval(
            "SELECT payment_mode FROM udhaar_transactions WHERE idempotency_key = $1",
            f"billpay:{pay_id}",
        )
        assert mode == "upi"

        # Reversing that payment makes the money owed again.
        assert await bill_sync.record_bill_reversal(conn, STORE, bill, pay_id, 100, "owner-1") == 10000
        assert await _balance(conn, customer["id"]) == 25590

        # A second bill for the same phone (written differently) is the same customer.
        second = _bill(customer_phone="9876543210", due_amount=10)
        await bill_sync.record_bill_credit(conn, STORE, second, "owner-1")
        assert await conn.fetchval("SELECT COUNT(*) FROM crm_customers WHERE store_id = $1", STORE) == 1
        assert await _balance(conn, customer["id"]) == 26590

        # A payment bigger than the book balance (paid in the book already)
        # never takes the book below zero.
        await conn.execute(
            "UPDATE udhaar_accounts SET balance_paise = 0 WHERE store_id = $1", STORE
        )
        await conn.execute(
            """INSERT INTO udhaar_transactions
               (id, account_id, store_id, customer_id, transaction_type, amount_paise,
                transaction_date, note, payment_mode, created_at, actor_id, idempotency_key)
               SELECT $1, a.id, a.store_id, a.customer_id, 'PAYMENT', 26590, CURRENT_DATE,
                      'paid in book', 'cash', NOW(), 'owner-1', 'book-pay'
                 FROM udhaar_accounts a WHERE a.store_id = $2""",
            uuid4().hex, STORE,
        )
        assert await bill_sync.record_bill_payment(conn, STORE, second, str(uuid4()), 10, "CASH", "owner-1") == 0
    finally:
        await tr.rollback()
        await conn.close()


@pytest.mark.anyio
async def test_paying_in_the_udhaar_book_pays_the_oldest_bills_first():
    if not _DB_URL.strip():
        pytest.skip("DATABASE_URL is not configured")
    from sqlalchemy import text
    from sqlalchemy.ext.asyncio import AsyncSession, create_async_engine

    url = _DB_URL.replace("postgresql://", "postgresql+asyncpg://", 1)
    engine = create_async_engine(url)
    try:
        async with engine.connect() as sa_conn:
            trans = await sa_conn.begin()
            try:
                session = AsyncSession(bind=sa_conn)
                # SQLAlchemy only sends BEGIN on its first statement: run one
                # now so the direct writes below are inside the rolled-back
                # transaction too (otherwise they are saved for real).
                await sa_conn.execute(text("SELECT 1"))
                raw = (await sa_conn.get_raw_connection()).driver_connection
                assert raw.is_in_transaction()
                shop = await raw.fetchval("SELECT id::text FROM shops ORDER BY created_at LIMIT 1")
                if not shop:
                    pytest.skip("No shop in the local database")

                async def make_bill(total, minutes_ago):
                    bill_id = str(uuid4())
                    created = datetime.now(timezone.utc).replace(microsecond=0) - timedelta(minutes=minutes_ago)
                    await raw.execute(
                        """INSERT INTO bills (id, store_id, invoice_number, customer_name, customer_phone,
                                              total, subtotal, paid_amount, due_amount, payment_status, created_at)
                           VALUES ($1, $2, $3, 'Sync test', '9000000777', $4, $4, 0, $4, 'CREDIT', $5)""",
                        bill_id, shop, f"INV-SYNC-{minutes_ago}", total, created,
                    )
                    await bill_sync.record_bill_credit(
                        raw, shop,
                        {"id": bill_id, "invoice_number": f"INV-SYNC-{minutes_ago}", "customer_name": "Sync test",
                         "customer_phone": "9000000777", "due_amount": total, "created_at": created},
                        "owner-1",
                    )
                    return bill_id

                older = await make_bill(100.0, 30)
                newer = await make_bill(50.0, 10)
                customer = await raw.fetchval(
                    "SELECT id FROM crm_customers WHERE store_id = $1 AND mobile = '9000000777'", shop
                )

                # Rs 120 paid in the Udhaar book: the older bill in full, Rs 20 of the newer one.
                applied = await bill_sync.apply_book_payment_to_bills(
                    session, shop, customer, "book-entry-1", 12000, "upi", "dev-user"
                )
                assert applied == 12000
                rows = {
                    str(r["id"]): r for r in await raw.fetch(
                        "SELECT id, due_amount, payment_status FROM bills WHERE id = ANY($1::uuid[])",
                        [older, newer],
                    )
                }
                assert rows[older]["due_amount"] == 0 and rows[older]["payment_status"] == "PAID"
                assert rows[newer]["due_amount"] == 30 and rows[newer]["payment_status"] == "PARTIAL"
                mode = await raw.fetchval(
                    "SELECT mode FROM customer_payments WHERE idempotency_key = $1",
                    f"book:book-entry-1:{older}",
                )
                assert mode == "UPI"

                # The same book payment again (a retry) pays nothing more.
                assert await bill_sync.apply_book_payment_to_bills(
                    session, shop, customer, "book-entry-1", 12000, "upi", "dev-user"
                ) == 0
            finally:
                await trans.rollback()
    finally:
        await engine.dispose()


@pytest.mark.anyio
async def test_walk_in_bill_with_no_phone_is_not_added():
    conn = await _connect()
    tr = conn.transaction()
    await tr.start()
    try:
        bill = _bill(customer_name="Walk-in customer", customer_phone=None)
        assert await bill_sync.record_bill_credit(conn, STORE, bill, "owner-1") == 0
        assert await conn.fetchval("SELECT COUNT(*) FROM crm_customers WHERE store_id = $1", STORE) == 0
    finally:
        await tr.rollback()
        await conn.close()
