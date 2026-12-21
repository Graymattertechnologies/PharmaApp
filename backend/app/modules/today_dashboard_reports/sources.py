"""Read-only adapters for the tables available in the shared PostgreSQL schema.

Stock is read from the shop's single stock list (batches + stock_products), the
same data Home, Stock & batches and the Medicines catalogue show.

Sources without an equivalent table or the necessary fields remain explicitly
unavailable; they are not inferred from unrelated records.
"""

from datetime import date, datetime, timedelta, timezone
from typing import Protocol

from .facts import (
    CloseFact,
    CreditFact,
    DeliveryFact,
    ExpiryFact,
    Fact,
    LowStockFact,
)

IST = timezone(timedelta(hours=5, minutes=30))  # India has no daylight saving


class TaskSource(Protocol):
    name: str

    async def fetch(self, store_id: str, now: datetime) -> list[Fact]: ...


def _today(now: datetime) -> date:
    return now.astimezone(IST).date()


def _to_paise(rupees) -> int:
    """NUMERIC rupees from the schema -> integer paise."""
    return int(round(float(rupees) * 100))


def _qty_text(qty, unit: str) -> str:
    return f"{float(qty):g} {unit}"


class _PostgresSource:
    """Shared pool handle for every real adapter."""

    def __init__(self, pool) -> None:
        self._pool = pool


class PostgresInventorySource(_PostgresSource):
    """Expiry and low-stock facts from the shop's stock list (batches + stock_products).

    Same rules as the rest of the app: sellable stock is unexpired stock, a medicine
    is low when its sellable stock is at or below its reorder level, and medicines
    that were never stocked are not counted.
    """

    name = "inventory"

    async def fetch(self, store_id: str, now: datetime) -> list[Fact]:
        today = _today(now)
        facts: list[Fact] = []

        rows = await self._pool.fetch(
            """
            SELECT b.id, b.batch_number, b.expiry_date, b.current_quantity, b.base_unit,
                   b.mrp, COALESCE(p.name, b.product_id) AS product_name
            FROM batches b
            LEFT JOIN stock_products p
                 ON p.store_id = b.store_id AND p.product_id = b.product_id
            WHERE b.store_id = $1
              AND b.is_active
              AND b.current_quantity > 0
              AND NOT COALESCE(p.archived, FALSE)
              AND b.expiry_date <= $2::date + INTERVAL '90 days'
            ORDER BY b.expiry_date
            """,
            store_id,
            today,
        )
        for r in rows:
            facts.append(
                ExpiryFact(
                    key=f"expiry:{r['id']}",
                    medicine=r["product_name"],
                    batch_no=r["batch_number"],
                    quantity_text=_qty_text(r["current_quantity"], (r["base_unit"] or "units").lower()),
                    days_to_expiry=(r["expiry_date"] - today).days,
                    value_paise=_to_paise((r["mrp"] or 0) * r["current_quantity"]),
                )
            )

        rows = await self._pool.fetch(
            """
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
            """,
            store_id,
            today,
        )
        for r in rows:
            qty = float(r["qty"])
            unit = (r["base_unit"] or "units").lower()
            facts.append(
                LowStockFact(
                    key=f"low_stock:{r['product_id']}",
                    medicine=r["name"],
                    out_of_stock=qty <= 0,
                    value_paise=0,
                    stock_text=_qty_text(qty, unit),
                    minimum_text=f"{float(r['reorder_level']):g}",
                )
            )
        return facts


class PostgresCreditSource(_PostgresSource):
    """Outstanding customer balances and payments from the shared schema."""

    name = "credit"

    async def fetch(self, store_id: str, now: datetime) -> list[Fact]:
        today = _today(now)
        # Unpaid bills that are not in the Udhaar book (udhaar on a bill is
        # written there, and counted with the book below).
        rows = await self._pool.fetch(
            """
            SELECT COALESCE(b.customer_id::text, b.customer_name) AS id,
                   MAX(b.customer_name) AS name,
                   SUM(b.due_amount) AS balance,
                   MIN(b.created_at) AS created_at,
                   MAX(cp.created_at) AS last_payment
            FROM bills b
            LEFT JOIN customer_payments cp
              ON cp.bill_id::text = b.id::text AND COALESCE(cp.status, 'SUCCESS') = 'SUCCESS'
            WHERE b.store_id::text = $1 AND b.due_amount > 0
              AND NOT EXISTS (SELECT 1 FROM udhaar_transactions t
                               WHERE t.idempotency_key = 'bill:' || b.id::text)
            GROUP BY 1
            ORDER BY 3 DESC
            """,
            store_id,
        )
        facts: list[Fact] = []
        for r in rows:
            last_payment = r["last_payment"] or r["created_at"]
            last_payment_date = (
                last_payment.astimezone(IST).date()
                if last_payment.tzinfo is not None
                else last_payment.date()
            )
            facts.append(
                CreditFact(
                    key=f"credit:{r['id']}",
                    customer=r["name"],
                    balance_paise=_to_paise(r["balance"]),
                    days_since_payment=max((today - last_payment_date).days, 0),
                )
            )
        # Money owed in the Udhaar book. A credit bill never writes there, so
        # these are separate from the bill balances above.
        has_book = await self._pool.fetchval(
            "SELECT to_regclass('udhaar_accounts') IS NOT NULL "
            "AND to_regclass('udhaar_transactions') IS NOT NULL "
            "AND to_regclass('crm_customers') IS NOT NULL"
        )
        if has_book:
            book = await self._pool.fetch(
                """
                SELECT a.customer_id, c.name, a.balance_paise,
                       COALESCE(
                           MAX(t.transaction_date) FILTER (WHERE t.transaction_type = 'PAYMENT'),
                           MIN(t.transaction_date) FILTER (WHERE t.transaction_type = 'CREDIT'),
                           a.created_at::date
                       ) AS last_payment
                FROM udhaar_accounts a
                JOIN crm_customers c ON c.store_id = a.store_id AND c.id = a.customer_id
                LEFT JOIN udhaar_transactions t
                  ON t.store_id = a.store_id AND t.customer_id = a.customer_id
                WHERE a.store_id = $1 AND a.balance_paise > 0
                GROUP BY a.customer_id, c.name, a.balance_paise, a.created_at
                ORDER BY a.balance_paise DESC
                """,
                store_id,
            )
            for r in book:
                facts.append(
                    CreditFact(
                        key=f"credit:book:{r['customer_id']}",
                        customer=r["name"],
                        balance_paise=int(r["balance_paise"]),
                        days_since_payment=max((today - r["last_payment"]).days, 0),
                    )
                )
        return facts


class PostgresSupplierSource(_PostgresSource):
    """Outstanding purchase orders with an expected date from the shared schema."""

    name = "suppliers"

    async def fetch(self, store_id: str, now: datetime) -> list[Fact]:
        today = _today(now)
        rows = await self._pool.fetch(
            """
            SELECT po.id, po.po_number, s.name AS supplier, po.total,
                   po.expected_date,
                   (SELECT COUNT(*) FROM purchase_order_items pi
                    WHERE pi.purchase_order_id = po.id) AS item_count
            FROM purchase_orders po
            JOIN suppliers s ON s.id = po.supplier_id AND s.store_id = po.store_id
            WHERE po.store_id::text = $1 AND po.status = 'ORDERED'
            ORDER BY po.created_at
            """,
            store_id,
        )
        facts: list[Fact] = []
        for r in rows:
            if not r["expected_date"]:
                continue
            try:
                expected = date.fromisoformat(str(r["expected_date"])[:10])
            except ValueError:
                continue
            facts.append(
                DeliveryFact(
                    key=f"delivery:{r['id']}",
                    order_no=r["po_number"],
                    supplier=r["supplier"],
                    days_late=(today - expected).days,
                    item_count=int(r["item_count"]),
                    value_paise=_to_paise(r["total"]),
                )
            )
        return facts


class PostgresSalesReportSource(_PostgresSource):
    """Whether today's summary is confirmed, using bills and the M11 summary table."""

    name = "sales_reports"

    async def fetch(self, store_id: str, now: datetime) -> list[Fact]:
        today = _today(now)
        sales_table_exists = await self._pool.fetchval(
            "SELECT to_regclass('bills') IS NOT NULL"
        )
        if not sales_table_exists:
            return []
        bills_today = await self._pool.fetchval(
            """
            SELECT COUNT(*) FROM bills
            WHERE store_id::text = $1
              AND (created_at AT TIME ZONE 'Asia/Kolkata')::date = $2::date
            """,
            store_id,
            today,
        )
        if not bills_today:
            return []
        confirmed = await self._pool.fetchval(
            "SELECT 1 FROM daily_store_summaries WHERE store_id::text = $1 AND summary_date = $2::date",
            store_id,
            today,
        )
        return [
            CloseFact(
                key="close:daily_report",
                report_confirmed_today=bool(confirmed),
                past_usual_time=now.astimezone(IST).hour >= 18,
            )
        ]


def make_default_sources(pool) -> list[TaskSource]:
    """Build adapters supported by the shared schema; don't infer missing concepts.

    Refill schedules and offline-sync status have no tables in this app, so they are
    left out rather than reported as "could not load" on every visit.
    """
    return [
        PostgresInventorySource(pool),
        PostgresCreditSource(pool),
        PostgresSupplierSource(pool),
        PostgresSalesReportSource(pool),
    ]


_SOURCE_NAMES = ("inventory", "refills", "credit", "suppliers", "sync", "sales_reports")


class _UnavailableSource:
    """Stands in when there is no database pool at all: the source reports itself
    unavailable instead of silently answering with zero tasks."""

    def __init__(self, name: str) -> None:
        self.name = name

    async def fetch(self, store_id: str, now: datetime) -> list[Fact]:
        raise RuntimeError("source is not represented in the current schema")


def make_unavailable_sources() -> list[TaskSource]:
    return [_UnavailableSource(name) for name in _SOURCE_NAMES]
