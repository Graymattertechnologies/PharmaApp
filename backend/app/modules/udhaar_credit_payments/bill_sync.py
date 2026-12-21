"""Keep the Udhaar book in step with bills sold on udhaar.

A bill sold on udhaar (fully or partly unpaid) used to change only the
billing customer's balance, so the Udhaar book never showed it. These helpers
write the matching Udhaar book entries with the bill's own database
connection, inside the bill's transaction, so the bill and its book entry are
saved together or not at all.

Each entry carries a fixed key so it is written once and can be told apart:

* ``bill:<bill id>``       credit for what the bill left unpaid
* ``billpay:<payment id>`` a later payment against that bill
* ``billrev:<payment id>`` that payment reversed (the money is owed again)

The other way round, a payment taken in the Udhaar book pays that customer's
udhaar bills oldest first (bill payment key ``book:<book entry>:<bill id>``).

Reports use these keys so a rupee on a bill is not counted twice.
"""

from __future__ import annotations

from datetime import date, datetime, timezone
from typing import Any
from uuid import UUID, uuid4

from app.modules.customers_refills_prescriptions import domain

BILL_KEY = "bill:"
BILL_PAYMENT_KEY = "billpay:"
BILL_REVERSAL_KEY = "billrev:"

# A bill with no real customer has nobody to collect from in the book.
_NO_CUSTOMER_NAMES = {"", "walk-in", "walk-in customer"}

# Bill payment modes -> the Udhaar book's three modes.
_BOOK_MODES = {"CASH": "cash", "UPI": "upi"}


def _paise(amount: float) -> int:
    return int(round(float(amount or 0) * 100))


def _day(value: Any) -> date:
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    return date.today()


async def _book_customer(conn: Any, store_id: str, name: str | None, phone: str | None) -> str | None:
    """The Udhaar book customer for a bill: matched by phone, else created."""
    name = (name or "").strip()
    mobile = domain.normalize_mobile(phone)
    if mobile is not None and not domain.is_valid_mobile(mobile):
        mobile = None
    if mobile:
        found = await conn.fetchval(
            "SELECT id FROM crm_customers WHERE store_id = $1 AND mobile = $2 AND NOT archived",
            store_id, mobile,
        )
        if found:
            return str(found)
    if name.lower() in _NO_CUSTOMER_NAMES:
        return None
    if not mobile:
        found = await conn.fetchval(
            """SELECT id FROM crm_customers
                WHERE store_id = $1 AND mobile IS NULL AND lower(name) = lower($2) AND NOT archived
                ORDER BY created_at LIMIT 1""",
            store_id, name,
        )
        if found:
            return str(found)
    customer_id = uuid4().hex
    now = datetime.now(timezone.utc)
    await conn.execute(
        """INSERT INTO crm_customers
           (id, store_id, name, honorific, mobile, whatsapp_same, reminder_language,
            whatsapp_consent, delivers_to_home, notes, opening_udhaar_balance,
            archived, created_at, updated_at)
           VALUES ($1, $2, $3, TRUE, $4, FALSE, 'en', FALSE, FALSE, $5, 0, FALSE, $6, $6)""",
        customer_id, store_id, name[:80], mobile, "Added from a udhaar bill", now,
    )
    return customer_id


async def _apply(
    conn: Any, *, store_id: str, customer_id: str, kind: str, amount_paise: int,
    day: date, note: str, mode: str | None, actor_id: str, key: str,
) -> int:
    """Write one book entry once. Returns the paise written (0 if skipped)."""
    if amount_paise <= 0:
        return 0
    now = datetime.now(timezone.utc)
    await conn.execute(
        """INSERT INTO udhaar_accounts (id, store_id, customer_id, balance_paise, created_at, updated_at)
           VALUES ($1, $2, $3, 0, $4, $4)
           ON CONFLICT ON CONSTRAINT uq_udhaar_accounts_store_customer DO NOTHING""",
        uuid4().hex, store_id, customer_id, now,
    )
    account = await conn.fetchrow(
        "SELECT id FROM udhaar_accounts WHERE store_id = $1 AND customer_id = $2 FOR UPDATE",
        store_id, customer_id,
    )
    if await conn.fetchval(
        "SELECT 1 FROM udhaar_transactions WHERE account_id = $1 AND idempotency_key = $2",
        account["id"], key,
    ):
        return 0
    balance = int(await conn.fetchval(
        """SELECT COALESCE(SUM(CASE WHEN transaction_type = 'CREDIT' THEN amount_paise
                                   ELSE -amount_paise END), 0)
             FROM udhaar_transactions WHERE account_id = $1""",
        account["id"],
    ))
    if kind == "PAYMENT":
        # The customer may already have paid some of it in the Udhaar book:
        # never take the book below zero.
        amount_paise = min(amount_paise, balance)
        if amount_paise <= 0:
            return 0
    await conn.execute(
        """INSERT INTO udhaar_transactions
           (id, account_id, store_id, customer_id, transaction_type, amount_paise,
            transaction_date, note, payment_mode, created_at, actor_id, idempotency_key)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)""",
        uuid4().hex, account["id"], store_id, customer_id, kind, amount_paise,
        day, note[:500], mode, now, actor_id or "system", key,
    )
    new_balance = balance + amount_paise if kind == "CREDIT" else balance - amount_paise
    await conn.execute(
        "UPDATE udhaar_accounts SET balance_paise = $1, updated_at = $2 WHERE id = $3",
        new_balance, now, account["id"],
    )
    return amount_paise


async def record_bill_credit(conn: Any, store_id: str, bill: dict[str, Any], actor_id: str) -> int:
    """Add what a bill left unpaid to the customer's Udhaar book."""
    due_paise = _paise(bill.get("due_amount") or 0)
    if due_paise <= 0:
        return 0
    customer_id = await _book_customer(
        conn, str(store_id), bill.get("customer_name"), bill.get("customer_phone")
    )
    if customer_id is None:
        return 0
    return await _apply(
        conn, store_id=str(store_id), customer_id=customer_id, kind="CREDIT",
        amount_paise=due_paise, day=_day(bill.get("created_at")),
        note=f"Bill {bill.get('invoice_number') or ''}".strip(), mode=None,
        actor_id=actor_id, key=f"{BILL_KEY}{bill['id']}",
    )


async def _bill_book_customer(conn: Any, store_id: str, bill_id: str) -> str | None:
    """The book customer a bill's udhaar was written to, if it was."""
    value = await conn.fetchval(
        "SELECT customer_id FROM udhaar_transactions WHERE store_id = $1 AND idempotency_key = $2",
        str(store_id), f"{BILL_KEY}{bill_id}",
    )
    return str(value) if value else None


async def record_bill_payment(
    conn: Any, store_id: str, bill: dict[str, Any], payment_id: str, amount: float,
    mode: str, actor_id: str,
) -> int:
    """A later payment on a udhaar bill also pays down the Udhaar book."""
    customer_id = await _bill_book_customer(conn, store_id, str(bill["id"]))
    if customer_id is None:
        return 0
    return await _apply(
        conn, store_id=str(store_id), customer_id=customer_id, kind="PAYMENT",
        amount_paise=_paise(amount), day=date.today(),
        note=f"Paid on bill {bill.get('invoice_number') or ''}".strip(),
        mode=_BOOK_MODES.get(str(mode or "").upper(), "other"),
        actor_id=actor_id, key=f"{BILL_PAYMENT_KEY}{payment_id}",
    )


async def record_bill_reversal(
    conn: Any, store_id: str, bill: dict[str, Any], payment_id: str, amount: float, actor_id: str,
) -> int:
    """A reversed bill payment is owed again in the Udhaar book."""
    customer_id = await _bill_book_customer(conn, store_id, str(bill["id"]))
    if customer_id is None:
        return 0
    written = await conn.fetchval(
        "SELECT amount_paise FROM udhaar_transactions WHERE store_id = $1 AND idempotency_key = $2",
        str(store_id), f"{BILL_PAYMENT_KEY}{payment_id}",
    )
    if not written:
        return 0
    return await _apply(
        conn, store_id=str(store_id), customer_id=customer_id, kind="CREDIT",
        amount_paise=int(written), day=date.today(),
        note=f"Payment reversed on bill {bill.get('invoice_number') or ''}".strip(), mode=None,
        actor_id=actor_id, key=f"{BILL_REVERSAL_KEY}{payment_id}",
    )


BOOK_PAYMENT_KEY = "book:"

# Udhaar book modes -> bill payment modes.
_BILL_MODES = {"cash": "CASH", "upi": "UPI"}


def _uuid_or_none(value: str | None) -> str | None:
    try:
        return str(UUID(str(value)))
    except (TypeError, ValueError):
        return None


async def apply_book_payment_to_bills(
    session: Any, store_id: str, customer_id: str, book_entry_id: str,
    amount_paise: int, mode: str | None, actor_id: str | None,
) -> int:
    """A payment taken in the Udhaar book also pays that customer's bills.

    The customer's unpaid udhaar bills are paid oldest first, up to the
    amount, so a bill paid in the Udhaar book no longer shows as money to
    collect on Bills. Runs in the Udhaar book's own transaction. Each bill
    payment carries the key ``book:<book entry id>:<bill id>``, so a retried
    request pays nothing twice. Returns the paise applied to bills.
    """
    from sqlalchemy import text

    from app.modules.bills.service import bill_status

    already = await session.scalar(
        text("SELECT 1 FROM customer_payments WHERE idempotency_key LIKE :key LIMIT 1"),
        {"key": f"{BOOK_PAYMENT_KEY}{book_entry_id}:%"},
    )
    if already:
        return 0
    bills = (await session.execute(
        text(
            """SELECT b.id, b.store_id, b.customer_id, b.total, b.due_amount, b.invoice_number
                 FROM bills b
                WHERE b.store_id::text = :store AND b.due_amount > 0
                  AND EXISTS (SELECT 1 FROM udhaar_transactions t
                               WHERE t.store_id = :store AND t.customer_id = :customer
                                 AND t.idempotency_key = 'bill:' || b.id::text)
                ORDER BY b.created_at
                FOR UPDATE OF b"""
        ),
        {"store": str(store_id), "customer": customer_id},
    )).mappings().all()
    remaining = int(amount_paise)
    applied = 0
    now = datetime.now(timezone.utc)
    for bill in bills:
        if remaining <= 0:
            break
        pay = min(remaining, _paise(bill["due_amount"]))
        if pay <= 0:
            continue
        await session.execute(
            text(
                """INSERT INTO customer_payments
                   (id, store_id, customer_id, bill_id, amount, mode, status, note,
                    idempotency_key, created_by, created_at)
                   VALUES (:id, :store, :customer, :bill, :amount, :mode, 'SUCCESS', :note,
                           :key, :actor, :now)"""
            ),
            {
                "id": str(uuid4()), "store": bill["store_id"], "customer": bill["customer_id"],
                "bill": bill["id"], "amount": pay / 100, "mode": _BILL_MODES.get(str(mode or "").lower(), "OTHER"),
                "note": "Paid in Udhaar book", "key": f"{BOOK_PAYMENT_KEY}{book_entry_id}:{bill['id']}",
                "actor": _uuid_or_none(actor_id), "now": now,
            },
        )
        # Same recalculation as a payment taken on the bill itself.
        paid = await session.scalar(
            text(
                """SELECT COALESCE(SUM(amount), 0) FROM customer_payments
                    WHERE store_id = :store AND bill_id = :bill AND status = 'SUCCESS'"""
            ),
            {"store": bill["store_id"], "bill": bill["id"]},
        )
        status, due = bill_status(float(bill["total"]), float(paid or 0))
        await session.execute(
            text(
                """UPDATE bills SET paid_amount = :paid, due_amount = :due, payment_status = :status,
                                    updated_at = :now
                    WHERE id = :bill"""
            ),
            {"paid": round(float(bill["total"]) - due, 2), "due": due, "status": status,
             "now": now, "bill": bill["id"]},
        )
        if bill["customer_id"]:
            await session.execute(
                text(
                    """UPDATE customers
                          SET balance = COALESCE((SELECT SUM(due_amount) FROM bills
                                                   WHERE customer_id = :customer AND store_id = :store), 0),
                              updated_at = :now
                        WHERE id = :customer"""
                ),
                {"customer": bill["customer_id"], "store": bill["store_id"], "now": now},
            )
        remaining -= pay
        applied += pay
    return applied


async def sync_existing_bills(conn: Any, store_id: str | None = None) -> int:
    """Add bills already sold on udhaar (saved before this) to the Udhaar book.

    Safe to run again: a bill already in the book is skipped. Returns how
    many bills were added.
    """
    rows = await conn.fetch(
        """SELECT b.* FROM bills b
            WHERE b.due_amount > 0 AND ($1::text IS NULL OR b.store_id::text = $1)
              AND NOT EXISTS (SELECT 1 FROM udhaar_transactions t
                               WHERE t.idempotency_key = 'bill:' || b.id::text)
            ORDER BY b.created_at""",
        store_id,
    )
    added = 0
    for row in rows:
        bill = dict(row)
        if await record_bill_credit(conn, str(bill["store_id"]), bill, "system"):
            added += 1
    return added
