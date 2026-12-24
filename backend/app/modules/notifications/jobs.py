"""Alerts the server raises by itself.

* Low stock: once when a medicine drops to its reorder level, however that
  happened (a bill, a stock count, a new reorder level, a batch expiring), and
  again only after its stock has recovered.
* Once a day: batches expiring within 90, 60 and 30 days, overdue udhaar and
  refills that are due. ``alert_log`` remembers each one, so it is sent once.
* Once a day: old alerts are removed.
"""

from __future__ import annotations

import asyncio
import logging
from datetime import date, datetime, timedelta, timezone
from typing import Any

from app.modules.notifications import service
from app.modules.stock.core import DEFAULT_REORDER_LEVEL, pool_of
from app.modules.udhaar_credit_payments.service import OVERDUE_AFTER_DAYS, oldest_unpaid_credit_date

logger = logging.getLogger("pharmacy.notifications")

INDIA = timezone(timedelta(hours=5, minutes=30))
CHECK_EVERY_SECONDS = 60
FIRST_CHECK_AFTER_SECONDS = 15
DAILY_FROM_HOUR = 8
EXPIRY_TIERS = (30, 60, 90)
# More than this many of one kind at once become a single alert.
MAX_SINGLE_ALERTS = 3
KEEP_READ_DAYS = 90
KEEP_UNREAD_DAYS = 180


def _today() -> date:
    return datetime.now(INDIA).date()


def _names(names: list[str]) -> str:
    """'A, B, C and 4 more'"""
    unique = list(dict.fromkeys(names))
    shown = ", ".join(unique[:3])
    more = len(unique) - 3
    return f"{shown} and {more} more" if more > 0 else shown


async def _lock(conn: Any, store_id: str) -> None:
    # One check per shop at a time, also across several running servers.
    await conn.execute("SELECT pg_advisory_xact_lock(hashtext($1))", f"alerts:{store_id}")


async def _not_sent_yet(conn: Any, store_id: str, keys: list[str]) -> set[str]:
    """Records [keys] as sent and returns the ones that were not sent before."""
    if not keys:
        return set()
    rows = await conn.fetch(
        """INSERT INTO alert_log (store_id, alert_key)
           SELECT $1, k FROM unnest($2::text[]) AS k
           ON CONFLICT DO NOTHING RETURNING alert_key""",
        store_id,
        keys,
    )
    return {r["alert_key"] for r in rows}


async def check_low_stock(db: Any, store_id: str) -> int:
    """Alert the owner about medicines that became low. Returns how many did."""
    async with pool_of(db).acquire() as conn, conn.transaction():
        await _lock(conn, store_id)
        owner = await service.shop_owner(conn, store_id)
        if owner is None:
            return 0
        # The same rule as the Low stock page: unexpired stock of all batches.
        rows = await conn.fetch(
            """SELECT p.product_id, p.name, COALESCE(t.reorder_point, $2) AS reorder_level,
                      COALESCE(SUM(b.current_quantity) FILTER (
                          WHERE b.is_active AND b.expiry_date > CURRENT_DATE), 0) AS quantity
                 FROM stock_products p
                 LEFT JOIN inventory_thresholds t
                        ON t.store_id = p.store_id AND t.product_id = p.product_id
                 LEFT JOIN batches b ON b.store_id = p.store_id AND b.product_id = p.product_id
                WHERE p.store_id = $1 AND p.archived = FALSE
                GROUP BY p.product_id, p.name, t.reorder_point
               HAVING COUNT(b.id) FILTER (WHERE b.is_active) > 0""",
            store_id,
            DEFAULT_REORDER_LEVEL,
        )
        low = {r["product_id"]: r for r in rows if r["quantity"] <= r["reorder_level"]}
        await conn.execute(
            "DELETE FROM low_stock_alerts WHERE store_id = $1 AND NOT (product_id = ANY($2::text[]))",
            store_id,
            list(low),
        )
        added = await conn.fetch(
            """INSERT INTO low_stock_alerts (store_id, product_id)
               SELECT $1, k FROM unnest($2::text[]) AS k
               ON CONFLICT DO NOTHING RETURNING product_id""",
            store_id,
            list(low),
        )
        new = sorted((low[r["product_id"]] for r in added), key=lambda r: r["name"].casefold())
        if len(new) > MAX_SINGLE_ALERTS:
            await service.insert(
                conn,
                user_id=owner,
                store_id=store_id,
                title=f"{len(new)} medicines are low on stock",
                message=_names([r["name"] for r in new]),
                type_="LOW_STOCK",
                link_type="low_stock",
            )
        else:
            for r in new:
                left = float(r["quantity"])
                await service.insert(
                    conn,
                    user_id=owner,
                    store_id=store_id,
                    title="Low stock alert" if left > 0 else "Out of stock",
                    message=(
                        f"{r['name']} is running low ({left:g} left, reorder at {float(r['reorder_level']):g})."
                        if left > 0
                        else f"{r['name']} has nothing left to sell."
                    ),
                    type_="LOW_STOCK",
                    link_type="low_stock",
                    link_id=r["product_id"],
                )
        return len(new)


async def check_low_stock_quietly(db: Any, store_id: str) -> None:
    """For use after a stock change: a failure never undoes the change."""
    try:
        await check_low_stock(db, store_id)
    except Exception:
        logger.exception("low stock check failed for %s", store_id)


async def _check_expiry(conn: Any, store_id: str, owner: str, today: date) -> None:
    rows = await conn.fetch(
        """SELECT b.id, b.expiry_date, b.batch_number, COALESCE(p.name, b.product_id) AS name
             FROM batches b
             LEFT JOIN stock_products p ON p.store_id = b.store_id AND p.product_id = b.product_id
            WHERE b.store_id = $1 AND b.is_active AND b.current_quantity > 0
              AND COALESCE(p.archived, FALSE) = FALSE
              AND b.expiry_date BETWEEN $2 AND $3
            ORDER BY b.expiry_date, name""",
        store_id,
        today,
        today + timedelta(days=EXPIRY_TIERS[-1]),
    )
    tiers: dict[int, dict[str, Any]] = {tier: {} for tier in EXPIRY_TIERS}
    for r in rows:
        tier = next(t for t in EXPIRY_TIERS if (r["expiry_date"] - today).days <= t)
        tiers[tier][f"expiry:{r['id']}:{r['expiry_date']}:{tier}"] = r
    for tier, found in tiers.items():
        new_keys = await _not_sent_yet(conn, store_id, list(found))
        new = [r for key, r in found.items() if key in new_keys]
        if not new:
            continue
        one = len(new) == 1
        day = new[0]["expiry_date"]
        await service.insert(
            conn,
            user_id=owner,
            store_id=store_id,
            title=f"{len(new)} batch{'' if one else 'es'} expiring within {tier} days",
            message=(
                f"{new[0]['name']} (batch {new[0]['batch_number']}) expires on {day.day} {day:%b %Y}."
                if one
                else _names([r["name"] for r in new])
            ),
            type_="EXPIRY",
            link_type="expiry",
        )


async def _check_udhaar(conn: Any, store_id: str, owner: str, today: date) -> None:
    rows = await conn.fetch(
        """SELECT a.id, a.balance_paise, c.id AS customer_id, c.name,
                  t.transaction_type, t.amount_paise, t.transaction_date, t.created_at
             FROM udhaar_accounts a
             JOIN crm_customers c ON c.store_id = a.store_id AND c.id = a.customer_id
             JOIN udhaar_transactions t ON t.account_id = a.id
            WHERE a.store_id = $1 AND a.balance_paise > 0""",
        store_id,
    )
    accounts: dict[str, dict[str, Any]] = {}
    for r in rows:
        account = accounts.setdefault(
            r["id"],
            {"name": r["name"], "customer": r["customer_id"], "balance": r["balance_paise"], "transactions": []},
        )
        account["transactions"].append(
            {
                "transaction_type": r["transaction_type"],
                "amount_paise": r["amount_paise"],
                "date": r["transaction_date"].isoformat(),
                "created_at": r["created_at"].isoformat(),
            }
        )
    found: dict[str, dict[str, Any]] = {}
    for account_id, account in accounts.items():
        since = oldest_unpaid_credit_date(account)
        if since is None or (today - since).days < OVERDUE_AFTER_DAYS:
            continue
        found[f"udhaar:{account_id}:{since}"] = {**account, "days": (today - since).days}
    new_keys = await _not_sent_yet(conn, store_id, list(found))
    new = [a for key, a in found.items() if key in new_keys]
    if len(new) > MAX_SINGLE_ALERTS:
        total = sum(a["balance"] for a in new) / 100
        await service.insert(
            conn,
            user_id=owner,
            store_id=store_id,
            title=f"Udhaar overdue for {len(new)} customers",
            message=f"₹{total:.2f} pending from {_names([a['name'] for a in new])}",
            type_="UDHAAR",
            link_type="udhaar",
        )
        return
    for a in new:
        await service.insert(
            conn,
            user_id=owner,
            store_id=store_id,
            title="Udhaar overdue",
            message=f"{a['name']} owes ₹{a['balance'] / 100:.2f}, pending for {a['days']} days.",
            type_="UDHAAR",
            link_type="udhaar",
            link_id=a["customer"],
        )


async def _check_refills(conn: Any, store_id: str, owner: str, today: date) -> None:
    rows = await conn.fetch(
        """SELECT r.id, r.medicine_name, r.next_due_date, c.id AS customer_id, c.name
             FROM refills r
             JOIN crm_customers c ON c.store_id = r.store_id AND c.id = r.customer_id
            WHERE r.store_id = $1 AND r.status = 'active' AND r.next_due_date <= $2
              AND NOT c.archived
            ORDER BY r.next_due_date, c.name""",
        store_id,
        today,
    )
    found = {f"refill:{r['id']}:{r['next_due_date']}": r for r in rows}
    new_keys = await _not_sent_yet(conn, store_id, list(found))
    new = [r for key, r in found.items() if key in new_keys]
    if len(new) > MAX_SINGLE_ALERTS:
        await service.insert(
            conn,
            user_id=owner,
            store_id=store_id,
            title=f"{len(new)} refills are due",
            message=_names([r["name"] for r in new]),
            type_="REFILL",
            link_type="refills",
        )
        return
    for r in new:
        day = r["next_due_date"]
        when = "is due today" if day == today else f"was due on {day.day} {day:%b %Y}"
        await service.insert(
            conn,
            user_id=owner,
            store_id=store_id,
            title="Refill due",
            message=f"{r['medicine_name']} for {r['name']} {when}.",
            type_="REFILL",
            link_type="refills",
            link_id=r["customer_id"],
        )


async def run_daily(db: Any, store_id: str, today: date | None = None) -> None:
    """Expiry, udhaar and refill alerts for one shop. Safe to run repeatedly."""
    today = today or _today()
    for check in (_check_expiry, _check_udhaar, _check_refills):
        try:
            async with pool_of(db).acquire() as conn, conn.transaction():
                await _lock(conn, store_id)
                owner = await service.shop_owner(conn, store_id)
                if owner is not None:
                    await check(conn, store_id, owner, today)
        except Exception:  # one kind failing must not stop the others
            logger.exception("%s failed for %s", check.__name__, store_id)


async def clean_up(db: Any) -> None:
    now = datetime.now(timezone.utc)
    await pool_of(db).execute(
        """DELETE FROM notifications
            WHERE (is_read AND created_at < $1) OR created_at < $2""",
        now - timedelta(days=KEEP_READ_DAYS),
        now - timedelta(days=KEEP_UNREAD_DAYS),
    )


async def _shops(db: Any) -> list[str]:
    rows = await pool_of(db).fetch(
        "SELECT id FROM shops WHERE owner_user_id IS NOT NULL AND status = 'ACTIVE'"
    )
    return [str(r["id"]) for r in rows]


async def run_forever(db: Any) -> None:
    """Started with the server; cancelled when it stops."""
    done_for: date | None = None
    await asyncio.sleep(FIRST_CHECK_AFTER_SECONDS)
    while True:
        try:
            now = datetime.now(INDIA)
            daily = done_for != now.date() and now.hour >= DAILY_FROM_HOUR
            for store_id in await _shops(db):
                await check_low_stock_quietly(db, store_id)
                if daily:
                    await run_daily(db, store_id, now.date())
            if daily:
                await clean_up(db)
                done_for = now.date()
        except Exception:
            logger.exception("alert checks failed; trying again shortly")
        await asyncio.sleep(CHECK_EVERY_SECONDS)
