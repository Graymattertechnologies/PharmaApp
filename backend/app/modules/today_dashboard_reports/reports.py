"""Summary-tab and Purchases-tab report reads.

Read-only views for the daily summary (design frames 08/09) and the purchase
register (frames 10/11). Every read follows the module boundary:

* A day the owner confirmed comes from daily_store_summaries (owned by this
  module, see migration 0002) and is shown exactly as confirmed.
* Any other day is computed live from the shop's own records, the same ones the
  rest of the app shows: bills (sales and credit given), customer_payments
  (credit collected), confirmed purchase_invoices (purchases) and the stock
  ledger (expired stock written off). Days run midnight to midnight in IST.
* A source table that does not exist gives None ('not known'), never a made-up zero.
* Purchase invoices belong to Members 3/4. Until their tables are merged, to_regclass
  returns NULL and we report available=False — an honest 'nothing to read yet', never
  demo data, and never zero presented as a real total.
"""

import calendar
from datetime import date, datetime, timedelta, timezone

from asyncpg import Pool

from .schemas import (
    DailySummary,
    PurchaseLine,
    PurchaseRegisterResponse,
    PurchaseRegisterRow,
    StockNow,
    TrendPoint,
    TrendResponse,
)

IST = timezone(timedelta(hours=5, minutes=30))  # India has no daylight saving
WEEK_DAYS = 7


class SummaryConflictError(Exception):
    """Raised when a confirmed daily summary is submitted again with different values."""


def _to_paise(rupees) -> int | None:
    if rupees is None:
        return None
    return int(round(float(rupees) * 100))


# Medicines at or below their reorder level, counting only unexpired stock:
# the same rule as the Low stock page and the Today tab.
_LOW_STOCK_SQL = """
        SELECT COUNT(*) AS n, COUNT(*) FILTER (WHERE qty <= 0) AS out_of_stock
        FROM (
            SELECT p.product_id, p.name, p.base_unit,
                   COALESCE(SUM(b.current_quantity) FILTER (
                       WHERE b.is_active AND b.expiry_date >= $2::date), 0) AS qty,
                   COALESCE(t.reorder_point, 10) AS reorder_level
            FROM stock_products p
            JOIN batches b ON b.store_id = p.store_id AND b.product_id = p.product_id
            LEFT JOIN inventory_thresholds t
                 ON t.store_id = p.store_id AND t.product_id = p.product_id
            WHERE p.store_id = $1 AND NOT COALESCE(p.archived, FALSE)
            GROUP BY p.product_id, p.name, p.base_unit, t.reorder_point
            HAVING COUNT(b.id) FILTER (WHERE b.is_active) > 0
               AND COALESCE(SUM(b.current_quantity) FILTER (
                       WHERE b.is_active AND b.expiry_date >= $2::date), 0)
                   <= COALESCE(t.reorder_point, 10)
        ) items
"""

# A supplier invoice counts as confirmed by the purchase module's own rule
# (purchase_invoice_scanning/router.py): its confirm step sets payment_status,
# and either column may carry the final state.
_CONFIRMED_INVOICE = (
    "(UPPER(COALESCE(pi.status, '')) IN ('CONFIRMED', 'POSTED', 'PAID') "
    "OR UPPER(COALESCE(pi.payment_status, '')) IN ('CONFIRMED', 'POSTED', 'PAID'))"
)

# Day of a timestamp in India Standard Time.
_IST_DAY = "({col} AT TIME ZONE 'Asia/Kolkata')::date"


async def _tables_exist(pool: Pool, *names: str) -> bool:
    checks = " AND ".join(f"to_regclass('{n}') IS NOT NULL" for n in names)
    return bool(await pool.fetchval(f"SELECT {checks}"))


async def _by_day(pool: Pool, sql: str, *args) -> dict[date, float]:
    return {r["d"]: float(r["amount"] or 0) for r in await pool.fetch(sql, *args)}


async def live_figures(
    pool: Pool, store_id: str, first: date, last: date
) -> dict[str, dict[date, float] | None]:
    """Per-day money figures (rupees) from the shop's records, first..last inclusive.

    A key maps to None when its source table is missing; a day with no activity
    is simply absent from its dict (a real zero).
    """
    out: dict[str, dict[date, float] | None] = {
        "sales": None, "issued": None, "collected": None, "purchases": None, "expired": None,
    }
    bills_day = _IST_DAY.format(col="b.created_at")
    if await _tables_exist(pool, "bills", "customer_payments"):
        # A payment saved with the bill (same timestamp) is money taken at the
        # counter; the rest of the bill was sold on udhaar.
        rows = await pool.fetch(
            f"""
            SELECT {bills_day} AS d,
                   SUM(b.total) AS sales,
                   SUM(GREATEST(b.total - COALESCE(at_bill.amount, 0), 0)) AS issued
            FROM bills b
            LEFT JOIN LATERAL (
                SELECT SUM(cp.amount) AS amount FROM customer_payments cp
                WHERE cp.bill_id::text = b.id::text AND cp.created_at = b.created_at
                  AND COALESCE(cp.status, 'SUCCESS') = 'SUCCESS'
            ) at_bill ON TRUE
            WHERE b.store_id::text = $1 AND {bills_day} BETWEEN $2::date AND $3::date
            GROUP BY 1
            """,
            store_id, first, last,
        )
        out["sales"] = {r["d"]: float(r["sales"] or 0) for r in rows}
        out["issued"] = {r["d"]: float(r["issued"] or 0) for r in rows}
        # Later payments against bills, and payments with no bill, are credit collected.
        pay_day = _IST_DAY.format(col="cp.created_at")
        out["collected"] = await _by_day(
            pool,
            f"""
            SELECT {pay_day} AS d, SUM(cp.amount) AS amount
            FROM customer_payments cp
            LEFT JOIN bills b ON b.id::text = cp.bill_id::text
            WHERE cp.store_id::text = $1
              AND COALESCE(cp.status, 'SUCCESS') = 'SUCCESS'
              AND NOT (b.id IS NOT NULL AND cp.created_at = b.created_at)
              -- Paid in the Udhaar book: counted with the book below.
              AND COALESCE(cp.idempotency_key, '') NOT LIKE 'book:%'
              AND {pay_day} BETWEEN $2::date AND $3::date
            GROUP BY 1
            """,
            store_id, first, last,
        )
    if await _tables_exist(pool, "udhaar_transactions"):
        # Udhaar written in the Udhaar book and money collected there count as
        # credit too. Entries a bill wrote to the book (keys 'bill:',
        # 'billpay:', 'billrev:') are left out: the bill is counted above.
        book = await pool.fetch(
            """
            SELECT transaction_date AS d,
                   SUM(amount_paise) FILTER (WHERE transaction_type = 'CREDIT') AS issued,
                   SUM(amount_paise) FILTER (WHERE transaction_type = 'PAYMENT') AS collected
            FROM udhaar_transactions
            WHERE store_id = $1 AND transaction_date BETWEEN $2::date AND $3::date
              AND idempotency_key NOT LIKE 'bill:%'
              AND idempotency_key NOT LIKE 'billpay:%'
              AND idempotency_key NOT LIKE 'billrev:%'
            GROUP BY 1
            """,
            store_id, first, last,
        )
        for key in ("issued", "collected"):
            per_day = out[key] if out[key] is not None else {}
            for r in book:
                per_day[r["d"]] = per_day.get(r["d"], 0.0) + float(r[key] or 0) / 100
            out[key] = per_day
    if await _tables_exist(pool, "purchase_invoices"):
        # Same invoices as the Purchases tab: confirmed ones, on the day confirmed.
        inv_day = _IST_DAY.format(col="COALESCE(pi.confirmed_at, pi.created_at)")
        out["purchases"] = await _by_day(
            pool,
            f"""
            SELECT {inv_day} AS d, SUM(COALESCE(pi.grand_total, pi.total_amount)) AS amount
            FROM purchase_invoices pi
            WHERE pi.store_id::text = $1 AND {_CONFIRMED_INVOICE}
              AND {inv_day} BETWEEN $2::date AND $3::date
            GROUP BY 1
            """,
            store_id, first, last,
        )
    if await _tables_exist(pool, "stock_transactions", "batches"):
        # Stock taken out of a batch that had already expired, valued at MRP like
        # the "expiring" figures on the Today tab.
        move_day = _IST_DAY.format(col="st.created_at")
        out["expired"] = await _by_day(
            pool,
            f"""
            SELECT {move_day} AS d, SUM(ABS(st.quantity) * COALESCE(b.mrp, 0)) AS amount
            FROM stock_transactions st
            JOIN batches b ON b.id = st.batch_id AND b.store_id = st.store_id
            WHERE st.store_id::text = $1
              AND st.movement_type = 'ADJUSTMENT_SUBTRACT'
              AND b.expiry_date <= {move_day}
              AND {move_day} BETWEEN $2::date AND $3::date
            GROUP BY 1
            """,
            store_id, first, last,
        )
    return out


def _day_paise(figures: dict[str, dict[date, float] | None], key: str, day: date) -> int | None:
    per_day = figures.get(key)
    if per_day is None:
        return None
    return _to_paise(per_day.get(day, 0))


async def daily_summary(
    pool: Pool, store_id: str, day: date, today: date | None = None
) -> DailySummary:
    row = await pool.fetchrow(
        """
        SELECT summary_date, total_sales_amount, total_purchases_amount,
               udhaar_collected_amount, udhaar_issued_amount,
               expired_stock_value, low_stock_sku_count, created_at
        FROM daily_store_summaries
        WHERE store_id = $1 AND summary_date = $2::date
        """,
        store_id,
        day,
    )
    if row is None:
        # Not confirmed: show the day as the shop's records have it right now.
        figures = await live_figures(pool, store_id, day, day)
        low_count = None
        if today is not None and day == today and await _tables_exist(
            pool, "batches", "stock_products", "inventory_thresholds"
        ):
            # Low stock is a 'right now' figure, so it is only known for today.
            low_count = (await pool.fetchrow(_LOW_STOCK_SQL, store_id, today))["n"]
        return DailySummary(
            summary_date=day,
            confirmed=False,
            live=True,
            note="Live figures from your bills, payments and confirmed supplier "
            "invoices. They update as you work.",
            total_sales_paise=_day_paise(figures, "sales", day),
            total_purchases_paise=_day_paise(figures, "purchases", day),
            udhaar_collected_paise=_day_paise(figures, "collected", day),
            udhaar_issued_paise=_day_paise(figures, "issued", day),
            expired_stock_value_paise=_day_paise(figures, "expired", day),
            low_stock_sku_count=low_count,
        )
    return DailySummary(
        summary_date=row["summary_date"],
        confirmed=True,
        note=None,
        confirmed_at=row["created_at"],
        total_sales_paise=_to_paise(row["total_sales_amount"]),
        total_purchases_paise=_to_paise(row["total_purchases_amount"]),
        udhaar_collected_paise=_to_paise(row["udhaar_collected_amount"]),
        udhaar_issued_paise=_to_paise(row["udhaar_issued_amount"]),
        expired_stock_value_paise=_to_paise(row["expired_stock_value"]),
        low_stock_sku_count=row["low_stock_sku_count"],
    )


async def trend(pool: Pool, store_id: str, today: date) -> TrendResponse:
    rows = await pool.fetch(
        """
        SELECT summary_date, total_sales_amount, total_purchases_amount
        FROM daily_store_summaries
        WHERE store_id = $1
          AND summary_date BETWEEN $2::date - $3::int AND $2::date
        """,
        store_id,
        today,
        WEEK_DAYS - 1,
    )
    by_date = {r["summary_date"]: r for r in rows}
    # Days nobody confirmed use the same live figures as the daily summary.
    live = await live_figures(pool, store_id, today - timedelta(days=WEEK_DAYS - 1), today)
    points: list[TrendPoint] = []
    for offset in range(WEEK_DAYS - 1, -1, -1):
        day = today - timedelta(days=offset)
        r = by_date.get(day)
        points.append(
            TrendPoint(
                summary_date=day,
                total_sales_paise=(
                    _to_paise(r["total_sales_amount"]) if r else _day_paise(live, "sales", day)
                ),
                total_purchases_paise=(
                    _to_paise(r["total_purchases_amount"]) if r else _day_paise(live, "purchases", day)
                ),
            )
        )
    return TrendResponse(points=points)


async def stock_now(pool: Pool, store_id: str, today: date) -> StockNow:
    """Current stock health from the shop's stock list (batches + stock_products)."""
    has_tables = await pool.fetchval(
        "SELECT to_regclass('batches') IS NOT NULL AND to_regclass('stock_products') IS NOT NULL"
    )
    if not has_tables:
        return StockNow(available=False, note="Inventory data is unavailable.")

    window = """
        FROM batches b
        LEFT JOIN stock_products p ON p.store_id = b.store_id AND p.product_id = b.product_id
        WHERE b.store_id = $1
          AND b.is_active
          AND b.current_quantity > 0
          AND NOT COALESCE(p.archived, FALSE)
          AND b.expiry_date BETWEEN $2::date + $3::int AND $2::date + $4::int
    """
    row30 = await pool.fetchrow(
        "SELECT COUNT(*) AS n, COALESCE(SUM(b.mrp * b.current_quantity), 0) AS value" + window,
        store_id, today, 0, 30,
    )
    expiring_60 = await pool.fetchval("SELECT COUNT(*)" + window, store_id, today, 31, 60)
    expiring_90 = await pool.fetchval("SELECT COUNT(*)" + window, store_id, today, 61, 90)
    low = await pool.fetchrow(_LOW_STOCK_SQL, store_id, today)
    return StockNow(
        available=True,
        expiring_30=row30["n"],
        expiring_30_value_paise=_to_paise(row30["value"]),
        expiring_60=expiring_60,
        expiring_90=expiring_90,
        below_minimum=low["n"],
        out_of_stock=low["out_of_stock"],
    )


async def write_daily_summary(
    pool: Pool, store_id: str, day: date,
    total_sales_paise: int | None, total_purchases_paise: int | None,
    udhaar_collected_paise: int | None, udhaar_issued_paise: int | None,
    expired_stock_value_paise: int | None, low_stock_sku_count: int | None
) -> DailySummary:
    """Write a confirmed daily summary once into daily_store_summaries.

    Repeating the same confirmation is idempotent. A different confirmation for an
    already-confirmed day is rejected rather than silently overwriting the report.
    All amounts are integer paise (1 rupee = 100 paise). We convert to rupees
    for storage since the DB columns are NUMERIC(12,2) rupees.
    """
    # Convert paise → rupees for DB storage (columns are NUMERIC(12,2) rupees)
    total_sales_rupees = total_sales_paise / 100 if total_sales_paise is not None else None
    total_purchases_rupees = total_purchases_paise / 100 if total_purchases_paise is not None else None
    udhaar_collected_rupees = udhaar_collected_paise / 100 if udhaar_collected_paise is not None else None
    udhaar_issued_rupees = udhaar_issued_paise / 100 if udhaar_issued_paise is not None else None
    expired_stock_value_rupees = expired_stock_value_paise / 100 if expired_stock_value_paise is not None else None

    await pool.execute(
        """
        INSERT INTO daily_store_summaries
        (store_id, summary_date, total_sales_amount, total_purchases_amount,
         udhaar_collected_amount, udhaar_issued_amount, expired_stock_value,
         low_stock_sku_count, idempotency_key, created_at, updated_at)
        VALUES ($1, $2::date, $3, $4, $5, $6, $7, $8, gen_random_uuid(), now(), now())
        ON CONFLICT (store_id, summary_date) DO NOTHING
        """,
        store_id, day, total_sales_rupees, total_purchases_rupees,
        udhaar_collected_rupees, udhaar_issued_rupees, expired_stock_value_rupees, low_stock_sku_count,
    )
    summary = await daily_summary(pool, store_id, day)
    submitted = (
        total_sales_paise,
        total_purchases_paise,
        udhaar_collected_paise,
        udhaar_issued_paise,
        expired_stock_value_paise,
        low_stock_sku_count,
    )
    saved = (
        summary.total_sales_paise,
        summary.total_purchases_paise,
        summary.udhaar_collected_paise,
        summary.udhaar_issued_paise,
        summary.expired_stock_value_paise,
        summary.low_stock_sku_count,
    )
    if submitted != saved:
        raise SummaryConflictError("A different summary has already been confirmed for this date.")
    return summary


def _expiry(value) -> date | None:
    """An invoice line's expiry, which the purchase module stores as text.

    Invoices print month and year ('2028-07'); that means the last day of the
    month. Anything unreadable is None rather than an error for the whole page.
    """
    if value is None or isinstance(value, date):
        return value
    text = str(value).strip()
    try:
        return date.fromisoformat(text[:10])
    except ValueError:
        pass
    try:
        year, month = (int(p) for p in text.split("-")[:2])
        return date(year, month, calendar.monthrange(year, month)[1])
    except (ValueError, TypeError):
        return None


async def purchase_register(
    pool: Pool, store_id: str, query: str | None, *, limit: int = 50, offset: int = 0
) -> PurchaseRegisterResponse:
    """Confirmed supplier invoices, read from purchase_invoices (Members 3/4's table).

    The register lists only confirmed invoices (see _CONFIRMED_INVOICE) — drafts
    never appear here.
    """
    has_table = await pool.fetchval("SELECT CASE WHEN to_regclass('purchase_invoices') IS NOT NULL THEN 1 ELSE 0 END")
    if not has_table:
        return PurchaseRegisterResponse(
            available=False,
            note="The purchase module has not been merged yet, so there are no invoices to show.",
        )

    pattern = f"%{query}%"
    total_count = await pool.fetchval(
        f"""
        SELECT COUNT(*)
        FROM purchase_invoices pi
        LEFT JOIN suppliers s ON s.id::text = pi.supplier_id::text AND s.store_id::text = pi.store_id::text
        WHERE pi.store_id::text = $1
          AND {_CONFIRMED_INVOICE}
          AND ($2::text = '' OR pi.invoice_number ILIKE $3
               OR COALESCE(pi.supplier_name, s.name) ILIKE $3)
        """,
        store_id,
        query or "",
        pattern,
    )
    rows = await pool.fetch(
        f"""
        SELECT pi.id, pi.invoice_number AS invoice_no, pi.invoice_date,
               COALESCE(pi.supplier_name, s.name) AS supplier,
               COALESCE(pi.grand_total, pi.total_amount) AS total_amount,
               (SELECT COUNT(*) FROM purchase_invoice_items pl
                WHERE pl.purchase_invoice_id = pi.id) AS item_count
        FROM purchase_invoices pi
        LEFT JOIN suppliers s ON s.id::text = pi.supplier_id::text AND s.store_id::text = pi.store_id::text
        WHERE pi.store_id::text = $1
          AND {_CONFIRMED_INVOICE}
          AND ($2::text = '' OR pi.invoice_number ILIKE $3
               OR COALESCE(pi.supplier_name, s.name) ILIKE $3)
        ORDER BY pi.invoice_date DESC NULLS LAST, pi.id DESC
        LIMIT $4 OFFSET $5
        """,
        store_id,
        query or "",
        pattern,
        limit,
        offset,
    )
    if not rows:
        return PurchaseRegisterResponse(
            available=True, rows=[], total_paise=0, total_count=total_count
        )

    invoice_ids = [r["id"] for r in rows]
    line_rows = await pool.fetch(
        """
        SELECT pl.purchase_invoice_id AS invoice_id,
               COALESCE(pl.product_name, pl.medicine_name, pl.raw_medicine_name) AS medicine,
               pl.batch_number, pl.expiry_date,
               pl.quantity, pl.line_total AS line_amount
        FROM purchase_invoice_items pl
        JOIN purchase_invoices pi ON pi.id = pl.purchase_invoice_id AND pi.store_id::text = $2
        WHERE pl.purchase_invoice_id = ANY($1)
        """,
        invoice_ids,
        store_id,
    )
    lines_by_invoice: dict[str, list[PurchaseLine]] = {}
    for lr in line_rows:
        lines_by_invoice.setdefault(str(lr["invoice_id"]), []).append(
            PurchaseLine(
                medicine=lr["medicine"],
                batch_no=lr["batch_number"],
                expiry_date=_expiry(lr["expiry_date"]),
                quantity=float(lr["quantity"]) if lr["quantity"] is not None else None,
                amount_paise=_to_paise(lr["line_amount"]),
            )
        )
    rows_out: list[PurchaseRegisterRow] = [
        PurchaseRegisterRow(
            invoice_id=str(r["id"]),
            invoice_no=r["invoice_no"],
            invoice_date=r["invoice_date"],
            supplier=r["supplier"],
            total_paise=_to_paise(r["total_amount"]),
            item_count=r["item_count"],
            lines=lines_by_invoice.get(str(r["id"])),
        )
        for r in rows
    ]
    total = sum(r.total_paise for r in rows_out)
    return PurchaseRegisterResponse(
        available=True, rows=rows_out, total_paise=total, total_count=total_count
    )