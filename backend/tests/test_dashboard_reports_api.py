import asyncio
from datetime import date, datetime, timedelta

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.modules.today_dashboard_reports import deps, reports, service
from app.modules.today_dashboard_reports.facts import CreditFact, ExpiryFact, RefillFact
from app.modules.today_dashboard_reports.repository import InMemoryTaskStateRepo
from app.modules.today_dashboard_reports.router import router
from app.modules.today_dashboard_reports.service import IST
from app.modules.today_dashboard_reports.sources import (
    PostgresCreditSource,
    PostgresInventorySource,
    PostgresSalesReportSource,
    PostgresSupplierSource,
)

NOW = datetime(2026, 10, 12, 18, 40, tzinfo=IST)
OWNER = {"X-Dev-Role": "owner", "X-Dev-Stores": "demo-store"}
STAFF = {"X-Dev-Role": "staff", "X-Dev-Stores": "demo-store"}


class FakeSource:
    def __init__(self, name, facts=None, error=None, delay=0.0):
        self.name, self._facts, self._error, self._delay = name, facts or [], error, delay

    async def fetch(self, store_id, now):
        if self._delay:
            await asyncio.sleep(self._delay)
        if self._error:
            raise self._error
        return self._facts


class FakeSummaryPool:
    def __init__(self):
        self.values = None

    async def execute(self, _query, *args):
        if self.values is None:
            self.values = args

    async def fetchrow(self, _query, *_args):
        if self.values is None:
            return None
        values = self.values
        return {
            "summary_date": values[1],
            "total_sales_amount": values[2],
            "total_purchases_amount": values[3],
            "udhaar_collected_amount": values[4],
            "udhaar_issued_amount": values[5],
            "expired_stock_value": values[6],
            "low_stock_sku_count": values[7],
            "created_at": NOW,
        }


class MissingSalesTablePool:
    def __init__(self):
        self.calls = []

    async def fetchval(self, query, *_args):
        self.calls.append(query)
        return False


def make_client(sources, now=NOW):
    app = FastAPI()
    app.include_router(router, prefix="/api/v1")
    repo = InMemoryTaskStateRepo()
    app.dependency_overrides[deps.get_sources] = lambda: sources
    app.dependency_overrides[deps.get_now] = lambda: now
    app.dependency_overrides[deps.get_repo] = lambda: repo
    return TestClient(app), app


def default_sources():
    return [
        FakeSource("inventory", [ExpiryFact(key="expiry:b1", medicine="Augmentin 625", batch_no="AB1", quantity_text="18 strips",
                                            days_to_expiry=12, value_paise=720000)]),
        FakeSource("refills", [RefillFact(key="refill:c1", customer="Lakshmi", purpose="BP", medicine_text="x", days_overdue=3)]),
        FakeSource("credit", [CreditFact(key="credit:c2", customer="Venkata Rao", balance_paise=425000, days_since_payment=45)]),
    ]


URL = "/api/v1/stores/demo-store/dashboard/today"


def test_today_returns_ranked_tasks_counts_and_glance():
    client, _ = make_client(default_sources())
    r = client.get(URL, headers=OWNER)
    assert r.status_code == 200
    body = r.json()
    assert [t["key"] for t in body["tasks"]] == ["credit:c2", "expiry:b1", "refill:c1"]
    assert body["counts"] == {"urgent": 2, "soon": 1, "routine": 0, "snoozed": 0, "done_today": 0}
    assert body["glance"]["expiring_30_days_value_paise"] == 720000
    assert body["glance"]["credit_to_collect_paise"] == 425000
    assert all(s["ok"] for s in body["source_status"])


def test_failed_source_gives_partial_result_not_an_error():
    sources = default_sources()
    sources[2] = FakeSource("credit", error=RuntimeError("boom"))
    client, _ = make_client(sources)
    body = client.get(URL, headers=OWNER).json()
    assert {t["key"] for t in body["tasks"]} == {"expiry:b1", "refill:c1"}
    assert {"source": "credit", "ok": False, "error": "unavailable"} in body["source_status"]
    assert body["glance"]["credit_to_collect_paise"] is None  # unknown, never shown as zero
    assert body["glance"]["expiring_30_days_value_paise"] == 720000


def test_slow_source_times_out(monkeypatch):
    monkeypatch.setattr(service, "SOURCE_TIMEOUT_SECONDS", 0.05)
    sources = default_sources()
    sources[2] = FakeSource("credit", delay=0.5)
    client, _ = make_client(sources)
    body = client.get(URL, headers=OWNER).json()
    assert {"source": "credit", "ok": False, "error": "timeout"} in body["source_status"]


def test_staff_never_receive_credit_data():
    client, _ = make_client(default_sources())
    body = client.get(URL, headers=STAFF).json()
    assert all(t["category"] != "credit" for t in body["tasks"])
    assert body["glance"]["credit_to_collect_paise"] is None
    assert "Venkata" not in client.get(URL, headers=STAFF).text


def test_other_store_is_forbidden_with_stable_error_shape():
    client, _ = make_client(default_sources())
    r = client.get("/api/v1/stores/other-store/dashboard/today", headers=OWNER)
    assert r.status_code == 403
    assert r.json() == {"detail": "You do not have access to this store.", "code": "STORE_FORBIDDEN"}


def test_auth_stub_is_off_outside_development(monkeypatch):
    from app.core.config import get_settings
    client, app = make_client(default_sources())
    s = get_settings().model_copy(update={"app_env": "production"})
    app.dependency_overrides[get_settings] = lambda: s
    r = client.get(URL, headers=OWNER)
    assert r.status_code == 401 and r.json()["code"] == "AUTH_NOT_CONFIGURED"


def test_category_filter_and_counts_stay_whole():
    client, _ = make_client(default_sources())
    body = client.get(URL + "?category=expiry", headers=OWNER).json()
    assert [t["key"] for t in body["tasks"]] == ["expiry:b1"]
    assert body["counts"]["urgent"] == 2  # counts are not affected by the filter


def snooze_url(key): return f"/api/v1/stores/demo-store/dashboard/tasks/{key}/snooze"
def done_url(key): return f"/api/v1/stores/demo-store/dashboard/tasks/{key}/done"
def reopen_url(key): return f"/api/v1/stores/demo-store/dashboard/tasks/{key}/reopen"


def test_snooze_hides_task_and_is_idempotent():
    client, _ = make_client(default_sources())
    for _ in range(2):  # repeating must not change the result
        r = client.post(snooze_url("expiry:b1"), json={"until": "2026-10-13"}, headers=OWNER)
        assert r.status_code == 200 and r.json()["status"] == "snoozed"
    body = client.get(URL, headers=OWNER).json()
    assert "expiry:b1" not in [t["key"] for t in body["tasks"]]
    assert body["counts"]["snoozed"] == 1 and body["counts"]["urgent"] == 1
    shown = client.get(URL + "?include_hidden=true", headers=OWNER).json()
    assert [t["state"] for t in shown["tasks"] if t["key"] == "expiry:b1"] == ["snoozed"]


def test_snooze_returns_when_date_arrives():
    client, app = make_client(default_sources())
    client.post(snooze_url("expiry:b1"), json={"until": "2026-10-13"}, headers=OWNER)
    app.dependency_overrides[deps.get_now] = lambda: NOW + timedelta(days=1)
    assert "expiry:b1" in [t["key"] for t in client.get(URL, headers=OWNER).json()["tasks"]]


@pytest.mark.parametrize("until", ["2026-10-12", "2026-10-01", "2026-11-12"])
def test_snooze_rejects_bad_dates(until):
    client, _ = make_client(default_sources())
    r = client.post(snooze_url("expiry:b1"), json={"until": until}, headers=OWNER)
    assert r.status_code == 400 and r.json()["code"] == "INVALID_SNOOZE_DATE"


def test_snooze_accepts_the_30_day_limit():
    client, _ = make_client(default_sources())
    assert client.post(snooze_url("expiry:b1"), json={"until": "2026-11-11"}, headers=OWNER).status_code == 200


def test_snooze_schema_error_is_422():
    client, _ = make_client(default_sources())
    assert client.post(snooze_url("expiry:b1"), json={"until": "not-a-date"}, headers=OWNER).status_code == 422


def test_bad_task_key_is_400():
    client, _ = make_client(default_sources())
    r = client.post(done_url("nonsense"), headers=OWNER)
    assert r.status_code == 400 and r.json()["code"] == "INVALID_TASK_KEY"


def test_done_hides_for_today_and_returns_tomorrow():
    client, app = make_client(default_sources())
    assert client.post(done_url("credit:c2"), headers=OWNER).json()["status"] == "done"
    body = client.get(URL, headers=OWNER).json()
    assert "credit:c2" not in [t["key"] for t in body["tasks"]] and body["counts"]["done_today"] == 1
    app.dependency_overrides[deps.get_now] = lambda: NOW + timedelta(days=1)
    assert "credit:c2" in [t["key"] for t in client.get(URL, headers=OWNER).json()["tasks"]]


def test_reopen_brings_task_back_and_is_safe_to_repeat():
    client, _ = make_client(default_sources())
    client.post(done_url("credit:c2"), headers=OWNER)
    for _ in range(2):
        assert client.post(reopen_url("credit:c2"), headers=OWNER).json()["status"] == "open"
    assert "credit:c2" in [t["key"] for t in client.get(URL, headers=OWNER).json()["tasks"]]


def test_state_is_per_store():
    client, _ = make_client(default_sources())
    h = {"X-Dev-Role": "owner", "X-Dev-Stores": "demo-store,store-b"}
    client.post(done_url("credit:c2"), headers=h)
    other = client.get("/api/v1/stores/store-b/dashboard/today", headers=h).json()
    assert "credit:c2" in [t["key"] for t in other["tasks"]]


def test_actions_also_check_store_access():
    client, _ = make_client(default_sources())
    r = client.post("/api/v1/stores/other-store/dashboard/tasks/credit:c2/done", headers=OWNER)
    assert r.status_code == 403 and r.json()["code"] == "STORE_FORBIDDEN"


# --- Reports (Summary and Purchases tabs) ---


def test_daily_summary_is_pending_when_nothing_is_confirmed():
    client, _ = make_client(default_sources())
    r = client.get("/api/v1/stores/demo-store/dashboard/reports/daily-summary", headers=OWNER)
    assert r.status_code == 200
    body = r.json()
    assert body["confirmed"] is False
    assert body["summary_date"] == "2026-10-12"
    assert body["total_sales_paise"] is None  # waiting, never zero


def test_daily_summary_accepts_an_explicit_date():
    client, _ = make_client(default_sources())
    r = client.get(
        "/api/v1/stores/demo-store/dashboard/reports/daily-summary?date=2026-10-10", headers=OWNER
    )
    assert r.status_code == 200 and r.json()["summary_date"] == "2026-10-10"


def test_trend_returns_seven_days_when_the_pool_exists_only():
    # No pool in the test app: the response is honestly empty, not fabricated.
    client, _ = make_client(default_sources())
    r = client.get("/api/v1/stores/demo-store/dashboard/reports/trend", headers=OWNER)
    assert r.status_code == 200
    assert r.json() == {
        "points": [],
        "generated_at": NOW.isoformat(),
        "error": "Database not configured",
    }


def test_stock_now_is_unavailable_without_a_database():
    client, _ = make_client(default_sources())
    body = client.get("/api/v1/stores/demo-store/dashboard/reports/stock-now", headers=OWNER).json()
    assert body["available"] is False and body["expiring_30"] is None


def test_purchase_register_is_unavailable_without_a_database():
    client, _ = make_client(default_sources())
    body = client.get(
        "/api/v1/stores/demo-store/dashboard/reports/purchase-register?q=INV", headers=OWNER
    ).json()
    assert body["available"] is False and body["rows"] == [] and body["total_paise"] is None
    assert body["generated_at"] == NOW.isoformat()


def test_sales_source_returns_empty_without_querying_a_missing_table():
    pool = MissingSalesTablePool()
    facts = asyncio.run(PostgresSalesReportSource(pool).fetch("demo-store", NOW))
    assert facts == []
    assert len(pool.calls) == 1
    assert "to_regclass" in pool.calls[0]


def test_purchase_register_paginates_and_returns_total_filtered_count():
    class PurchasePool:
        def __init__(self):
            self.invoice_query_args = None

        async def fetchval(self, query, *_args):
            return 1 if "to_regclass" in query else 123

        async def fetch(self, query, *args):
            if "FROM purchase_invoices pi" in query:
                self.invoice_query_args = args
                return [{
                    "id": 10,
                    "invoice_no": "INV-10",
                    "invoice_date": date(2026, 10, 10),
                    "supplier": "Supplier",
                    "total_amount": 120.50,
                    "item_count": 1,
                }]
            return []

    pool = PurchasePool()
    client, app = make_client(default_sources())
    app.dependency_overrides[deps.get_pool] = lambda: pool

    response = client.get(
        "/api/v1/stores/demo-store/dashboard/reports/purchase-register"
        "?limit=10&offset=20",
        headers=OWNER,
    )

    assert response.status_code == 200
    assert response.json()["total_count"] == 123
    assert len(response.json()["rows"]) == 1
    assert response.json()["generated_at"] == NOW.isoformat()
    assert pool.invoice_query_args[-2:] == (10, 20)


def test_inventory_source_reads_the_shop_stock_list():
    class InventoryPool:
        async def fetch(self, query, *_args):
            assert "batches b" in query
            if "b.batch_number" in query:
                return [{
                    "id": "batch-1",
                    "batch_number": "B-1",
                    "expiry_date": date(2026, 10, 20),
                    "current_quantity": 5,
                    "base_unit": "BOTTLE",
                    "mrp": 12.5,
                    "product_name": "Medicine",
                }]
            assert "stock_products" in query and "reorder_point" in query
            return [{
                "product_id": "P-1",
                "name": "Medicine",
                "base_unit": "TABLET",
                "qty": 3,
                "reorder_level": 10,
            }]

    facts = asyncio.run(PostgresInventorySource(InventoryPool()).fetch("demo-store", NOW))
    assert len(facts) == 2
    assert facts[0].medicine == "Medicine"
    assert facts[0].value_paise == 6250
    assert "bottle" in facts[0].quantity_text
    assert facts[1].out_of_stock is False
    assert facts[1].minimum_text == "10"


class CreditPool:
    """Bill balances, and optionally an Udhaar book."""

    def __init__(self, book=False):
        self.book = book

    async def fetchval(self, query, *_args):
        assert "to_regclass('udhaar_accounts')" in query
        return self.book

    async def fetch(self, query, *_args):
        if "FROM udhaar_accounts a" in query:
            return [{
                "customer_id": "crm-1",
                "name": "Book customer",
                "balance_paise": 85000,
                "last_payment": (NOW - timedelta(days=45)).date(),
            }]
        assert "customer_payments" in query
        return [{
            "id": "customer-1",
            "name": "Customer",
            "balance": 25.5,
            "created_at": NOW - timedelta(days=60),
            "last_payment": NOW - timedelta(days=20),
        }]


def test_credit_source_uses_customer_balance_and_payments():
    facts = asyncio.run(PostgresCreditSource(CreditPool()).fetch("demo-store", NOW))
    assert len(facts) == 1
    assert facts[0].balance_paise == 2550
    assert facts[0].days_since_payment == 20
    assert facts[0].credit_limit_paise is None


def test_credit_source_adds_the_udhaar_book():
    # Udhaar written in the Udhaar book is owed too, next to unpaid bills.
    facts = asyncio.run(PostgresCreditSource(CreditPool(book=True)).fetch("demo-store", NOW))
    assert [f.key for f in facts] == ["credit:customer-1", "credit:book:crm-1"]
    assert facts[1].customer == "Book customer"
    assert facts[1].balance_paise == 85000
    assert facts[1].days_since_payment == 45


def test_supplier_source_uses_shared_purchase_order_columns():
    class SupplierPool:
        async def fetch(self, query, *_args):
            assert "purchase_order_id" in query
            return [{
                "id": "po-1",
                "po_number": "PO-1",
                "supplier": "Supplier",
                "total": 125.5,
                "expected_date": "2026-10-10",
                "item_count": 2,
            }]

    facts = asyncio.run(PostgresSupplierSource(SupplierPool()).fetch("demo-store", NOW))
    assert len(facts) == 1
    assert facts[0].days_late == 2
    assert facts[0].value_paise == 12550


def test_sales_source_reads_bills_table():
    class BillsPool:
        def __init__(self):
            self.queries = []

        async def fetchval(self, query, *_args):
            self.queries.append(query)
            if "to_regclass" in query:
                return True
            if "FROM bills" in query:
                return 1
            return None

    pool = BillsPool()
    facts = asyncio.run(PostgresSalesReportSource(pool).fetch("demo-store", NOW))
    assert facts and facts[0].key == "close:daily_report"
    assert any("FROM bills" in query for query in pool.queries)


def test_stock_now_reads_the_shop_stock_list():
    class InventoryPool:
        def __init__(self):
            self.fetchvals = 0

        async def fetchval(self, query, *_args):
            self.fetchvals += 1
            if self.fetchvals == 1:
                assert "batches" in query and "stock_products" in query
                return True
            return 2

        async def fetchrow(self, query, *_args):
            assert "FROM batches b" in query or "FROM stock_products p" in query
            if "value" in query:
                return {"n": 3, "value": 10.5}
            return {"n": 4, "out_of_stock": 1}

    result = asyncio.run(reports.stock_now(InventoryPool(), "demo-store", NOW.date()))
    assert result.available is True
    assert result.expiring_30 == 3
    assert result.expiring_30_value_paise == 1050
    assert result.below_minimum == 4
    assert result.out_of_stock == 1


class LiveShopPool:
    """No confirmed summary; the shop has bills, a payment, an invoice and a write-off."""

    def __init__(self, day):
        self.day = day

    async def fetchval(self, query, *_args):
        assert "to_regclass" in query
        return True

    async def fetchrow(self, query, *_args):
        if "daily_store_summaries" in query:
            return None
        assert "stock_products" in query  # today's low-stock count
        return {"n": 23, "out_of_stock": 5}

    async def fetch(self, query, *_args):
        if "daily_store_summaries" in query:
            return []
        if "FROM bills b" in query:
            return [{"d": self.day, "sales": 128.05, "issued": 100.0}]
        if "FROM customer_payments cp" in query:
            return [{"d": self.day, "amount": 40.0}]
        if "FROM purchase_invoices pi" in query:
            return [{"d": self.day, "amount": 482.43}]
        if "FROM stock_transactions st" in query:
            return [{"d": self.day, "amount": 120.0}]
        if "FROM udhaar_transactions" in query:
            # The Udhaar book: Rs 300 written, Rs 700 collected (paise).
            return [{"d": self.day, "issued": 30000, "collected": 70000}]
        raise AssertionError(query)


def test_daily_summary_is_live_from_shop_records_when_not_confirmed():
    day = NOW.date()
    s = asyncio.run(reports.daily_summary(LiveShopPool(day), "demo-store", day, day))
    assert s.confirmed is False and s.live is True
    assert s.total_sales_paise == 12805
    # Credit on bills plus the Udhaar book.
    assert s.udhaar_issued_paise == 10000 + 30000
    assert s.udhaar_collected_paise == 4000 + 70000
    assert s.total_purchases_paise == 48243
    assert s.expired_stock_value_paise == 12000
    assert s.low_stock_sku_count == 23


def test_live_summary_of_a_quiet_past_day_is_zero_and_low_stock_unknown():
    day = NOW.date()
    past = day - timedelta(days=3)
    s = asyncio.run(reports.daily_summary(LiveShopPool(day), "demo-store", past, day))
    # Nothing happened that day: a real zero, not 'waiting'.
    assert s.live is True and s.total_sales_paise == 0 and s.udhaar_collected_paise == 0
    # Stock levels are only known for today.
    assert s.low_stock_sku_count is None


def test_trend_uses_live_figures_for_unconfirmed_days():
    day = NOW.date()
    t = asyncio.run(reports.trend(LiveShopPool(day), "demo-store", day))
    assert len(t.points) == 7
    assert t.points[-1].total_sales_paise == 12805
    assert t.points[-1].total_purchases_paise == 48243
    assert t.points[0].total_sales_paise == 0


def test_register_counts_invoices_the_purchase_module_confirmed():
    # The purchase module's confirm step sets payment_status, not status.
    assert "pi.payment_status" in reports._CONFIRMED_INVOICE
    assert "pi.status" in reports._CONFIRMED_INVOICE


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("2028-07", date(2028, 7, 31)),
        ("2028-02", date(2028, 2, 29)),
        ("2027-09-15", date(2027, 9, 15)),
        (date(2027, 1, 1), date(2027, 1, 1)),
        ("soon", None),
        (None, None),
    ],
)
def test_invoice_line_expiry_reads_month_and_year(raw, expected):
    assert reports._expiry(raw) == expected


def test_daily_summary_confirmation_requires_explicit_nonnegative_values():
    client, _ = make_client(default_sources())
    url = "/api/v1/stores/demo-store/dashboard/reports/confirm-summary"
    assert client.post(url, headers=OWNER).status_code == 422
    payload = {
        "total_sales_paise": -1,
        "total_purchases_paise": 0,
        "udhaar_collected_paise": 0,
        "udhaar_issued_paise": 0,
        "expired_stock_value_paise": 0,
        "low_stock_sku_count": 0,
    }
    assert client.post(url, json=payload, headers=OWNER).status_code == 422
    assert client.post(
        url,
        json={
            "total_sales_paise": 0,
            "total_purchases_paise": 0,
            "udhaar_collected_paise": 0,
            "udhaar_issued_paise": 0,
            "expired_stock_value_paise": 0,
            "low_stock_sku_count": 0,
        },
        headers=STAFF,
    ).status_code == 403


def test_daily_summary_confirmation_is_idempotent_but_cannot_overwrite():
    client, app = make_client(default_sources())
    pool = FakeSummaryPool()
    app.dependency_overrides[deps.get_pool] = lambda: pool
    url = "/api/v1/stores/demo-store/dashboard/reports/confirm-summary"
    payload = {
        "total_sales_paise": 12345,
        "total_purchases_paise": 8000,
        "udhaar_collected_paise": 100,
        "udhaar_issued_paise": 200,
        "expired_stock_value_paise": 300,
        "low_stock_sku_count": 4,
    }

    first = client.post(url, json=payload, headers=OWNER)
    repeated = client.post(url, json=payload, headers=OWNER)
    changed = client.post(
        url, json={**payload, "total_sales_paise": 999}, headers=OWNER
    )

    assert first.status_code == 200 and first.json()["confirmed"] is True
    assert repeated.status_code == 200
    assert changed.status_code == 409
    assert changed.json()["code"] == "SUMMARY_ALREADY_CONFIRMED"


@pytest.mark.parametrize(
    "path",
    [
        "/api/v1/stores/other-store/dashboard/reports/daily-summary",
        "/api/v1/stores/other-store/dashboard/reports/trend",
        "/api/v1/stores/other-store/dashboard/reports/stock-now",
        "/api/v1/stores/other-store/dashboard/reports/purchase-register",
    ],
)
def test_report_endpoints_check_store_access(path):
    client, _ = make_client(default_sources())
    assert client.get(path, headers=OWNER).status_code == 403
