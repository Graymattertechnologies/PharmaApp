from datetime import datetime, time, timedelta, timezone
from typing import Any

from app.core.errors import ApiError
from app.db.postgres import get_pg_connection


def _period_range(date_value: str | None, period: str = "daily") -> tuple[datetime, datetime, str, str]:
    if date_value:
        try:
            day = datetime.strptime(date_value, "%Y-%m-%d").date()
        except ValueError:
            raise ApiError(400, "VALIDATION_ERROR", "Use date format YYYY-MM-DD") from None
    else:
        day = datetime.now(timezone.utc).date()

    norm_period = (period or "daily").strip().lower()
    if norm_period not in ("daily", "weekly", "monthly", "yearly"):
        raise ApiError(400, "VALIDATION_ERROR", "Period must be daily, weekly, monthly, or yearly")

    end = datetime.combine(day + timedelta(days=1), time.min, tzinfo=timezone.utc)
    if norm_period == "daily":
        start = datetime.combine(day, time.min, tzinfo=timezone.utc)
    elif norm_period == "weekly":
        start = datetime.combine(day - timedelta(days=6), time.min, tzinfo=timezone.utc)
    elif norm_period == "monthly":
        first_of_month = day.replace(day=1)
        start = datetime.combine(first_of_month, time.min, tzinfo=timezone.utc)
        if day.month == 12:
            next_month = day.replace(year=day.year + 1, month=1, day=1)
        else:
            next_month = day.replace(month=day.month + 1, day=1)
        end = datetime.combine(next_month, time.min, tzinfo=timezone.utc)
    else:  # yearly
        first_of_year = day.replace(month=1, day=1)
        next_year = day.replace(year=day.year + 1, month=1, day=1)
        start = datetime.combine(first_of_year, time.min, tzinfo=timezone.utc)
        end = datetime.combine(next_year, time.min, tzinfo=timezone.utc)

    return start, end, day.isoformat(), norm_period


async def overview(
    db: Any,
    store_id: str,
    date_value: str | None = None,
    period: str = "daily",
) -> dict[str, Any]:
    start, end, day_label, norm_period = _period_range(date_value, period)
    start_date = start.date()
    end_date = end.date()
    pool = await get_pg_connection(db)

    async with pool.acquire() as conn:
        sales_row = await conn.fetchrow(
            """SELECT
                 COUNT(*) AS bills,
                 COALESCE(SUM(total), 0) AS revenue,
                 COALESCE(SUM(paid_amount), 0) AS paid,
                 COALESCE(SUM(due_amount), 0) AS due
               FROM bills
               WHERE store_id = $1 AND created_at >= $2 AND created_at < $3""",
            store_id,
            start,
            end,
        )
        top_rows = await conn.fetch(
            """SELECT item->>'medicineName' AS medicine_name,
                      SUM((item->>'quantity')::int) AS quantity,
                      SUM((item->>'lineTotal')::float) AS revenue
               FROM bills, LATERAL jsonb_array_elements(items) AS item
               WHERE store_id = $1 AND created_at >= $2 AND created_at < $3
               GROUP BY 1
               ORDER BY quantity DESC
               LIMIT 8""",
            store_id,
            start,
            end,
        )
        inventory_row = await conn.fetchrow(
            """SELECT
                 COUNT(*) AS items,
                 COUNT(*) FILTER (WHERE quantity <= reorder_level) AS low_stock,
                 COUNT(*) FILTER (
                   WHERE expiry_date IS NOT NULL
                     AND expiry_date < NOW() + INTERVAL '30 days'
                 ) AS expiring_30,
                 COUNT(*) FILTER (
                   WHERE expiry_date IS NOT NULL
                     AND expiry_date < NOW() + INTERVAL '90 days'
                 ) AS expiring_90,
                 COALESCE(SUM(quantity * selling_price), 0) AS stock_value
               FROM inventory_items
               WHERE store_id = $1 AND archived = FALSE""",
            store_id,
        )
        customers_row = await conn.fetchrow(
            """SELECT
                 COUNT(*) AS total,
                 COALESCE(SUM(balance) FILTER (WHERE balance > 0), 0) AS outstanding,
                 COUNT(*) FILTER (WHERE balance > 0) AS with_dues
               FROM customers WHERE store_id = $1""",
            store_id,
        )
        udhaar_outstanding_row = await conn.fetchrow(
            """SELECT
                 COUNT(*) FILTER (WHERE balance_paise > 0) AS with_dues,
                 COALESCE(SUM(balance_paise) FILTER (WHERE balance_paise > 0), 0) AS outstanding_paise
               FROM udhaar_accounts
               WHERE store_id = $1""",
            store_id,
        )
        udhaar_paid_rows = await conn.fetch(
            """SELECT
                 COALESCE(payment_mode, 'other') AS payment_mode,
                 COUNT(*) AS payment_count,
                 COALESCE(SUM(amount_paise), 0) AS paid_paise
               FROM udhaar_transactions
               WHERE store_id = $1
                 AND transaction_type = 'PAYMENT'
                 AND transaction_date >= $2
                 AND transaction_date < $3
               GROUP BY 1""",
            store_id,
            start_date,
            end_date,
        )
        trend_rows = await conn.fetch(
            """SELECT date_trunc('day', created_at AT TIME ZONE 'UTC') AS day,
                      COALESCE(SUM(total), 0) AS revenue,
                      COUNT(*) AS bills
               FROM bills
               WHERE store_id = $1 AND created_at >= $2 AND created_at < $3
               GROUP BY 1 ORDER BY 1""",
            store_id,
            end - timedelta(days=7),
            end,
        )
        udhaar_trend_rows = await conn.fetch(
            """SELECT transaction_date AS day,
                      COALESCE(SUM(amount_paise), 0) AS paid_paise
               FROM udhaar_transactions
               WHERE store_id = $1
                 AND transaction_type = 'PAYMENT'
                 AND transaction_date >= $2
                 AND transaction_date < $3
               GROUP BY 1 ORDER BY 1""",
            store_id,
            (end - timedelta(days=7)).date(),
            end_date,
        )

    anchor_day = datetime.strptime(day_label, "%Y-%m-%d").date()
    buckets: dict[str, dict[str, Any]] = {}
    for offset in range(7):
        bucket_day = (anchor_day - timedelta(days=6 - offset)).isoformat()
        buckets[bucket_day] = {"date": bucket_day, "revenue": 0.0, "bills": 0, "udhaarCollected": 0.0}
    for row in trend_rows:
        key = row["day"].date().isoformat()
        if key in buckets:
            buckets[key]["revenue"] = round(float(row["revenue"]), 2)
            buckets[key]["bills"] = int(row["bills"])
    for row in udhaar_trend_rows:
        key = row["day"].isoformat()
        if key in buckets:
            buckets[key]["udhaarCollected"] = round(float(row["paid_paise"]) / 100.0, 2)

    bill_count = int(sales_row["bills"]) if sales_row else 0
    revenue = float(sales_row["revenue"]) if sales_row else 0.0
    bill_paid = float(sales_row["paid"]) if sales_row else 0.0

    udhaar_collected = 0.0
    udhaar_payments_count = 0
    udhaar_by_mode: dict[str, float] = {"cash": 0.0, "upi": 0.0, "other": 0.0}
    for row in udhaar_paid_rows:
        mode = str(row["payment_mode"] or "other").lower()
        amt = round(float(row["paid_paise"] or 0) / 100.0, 2)
        udhaar_collected += amt
        udhaar_payments_count += int(row["payment_count"] or 0)
        udhaar_by_mode[mode] = round(udhaar_by_mode.get(mode, 0.0) + amt, 2)
    udhaar_collected = round(udhaar_collected, 2)
    total_paid = round(bill_paid + udhaar_collected, 2)

    # Prefer live udhaar_accounts balance when present; fall back to customers.balance
    acct_outstanding = (
        round(float(udhaar_outstanding_row["outstanding_paise"]) / 100.0, 2)
        if udhaar_outstanding_row
        else 0.0
    )
    acct_with_dues = int(udhaar_outstanding_row["with_dues"]) if udhaar_outstanding_row else 0
    cust_outstanding = round(float(customers_row["outstanding"]), 2) if customers_row else 0.0
    cust_with_dues = int(customers_row["with_dues"]) if customers_row else 0
    effective_outstanding = acct_outstanding if acct_outstanding > 0 or acct_with_dues > 0 else cust_outstanding
    effective_with_dues = acct_with_dues if acct_outstanding > 0 or acct_with_dues > 0 else cust_with_dues

    return {
        "date": day_label,
        "period": norm_period,
        "sales": {
            "bills": bill_count,
            "revenue": round(revenue, 2),
            "billPaid": round(bill_paid, 2),
            "udhaarCollected": udhaar_collected,
            "udhaarPaymentsCount": udhaar_payments_count,
            "udhaarByMode": udhaar_by_mode,
            "paid": total_paid,
            "due": round(float(sales_row["due"]), 2) if sales_row else 0.0,
            "averageBill": round(revenue / bill_count, 2) if bill_count else 0,
        },
        "topMedicines": [
            {
                "medicineName": row["medicine_name"] or "Unknown",
                "quantity": int(row["quantity"] or 0),
                "revenue": round(float(row["revenue"] or 0), 2),
            }
            for row in top_rows
        ],
        "inventory": {
            "items": int(inventory_row["items"]) if inventory_row else 0,
            "lowStock": int(inventory_row["low_stock"]) if inventory_row else 0,
            "expiring30": int(inventory_row["expiring_30"]) if inventory_row else 0,
            "expiring90": int(inventory_row["expiring_90"]) if inventory_row else 0,
            "stockValue": round(float(inventory_row["stock_value"]), 2) if inventory_row else 0.0,
        },
        "customers": {
            "total": int(customers_row["total"]) if customers_row else 0,
            "outstanding": effective_outstanding,
            "withDues": effective_with_dues,
        },
        "last7Days": [buckets[key] for key in sorted(buckets)],
    }
