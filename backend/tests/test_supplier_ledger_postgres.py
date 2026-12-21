"""Supplier ledger against a real PostgreSQL database.

These tests need a disposable database that already has ``schema.sql`` and the
supplier ledger tables (migration 0018). Point ``SUPPLIER_LEDGER_TEST_DSN`` at
it; without that variable the module is skipped, so the normal suite never
touches a live database. Every test creates its own shops and suppliers with
made-up names, and removes them afterwards.
"""

from __future__ import annotations

import os
import uuid
from datetime import date, timedelta
from decimal import Decimal
from typing import Any, AsyncIterator

import asyncpg
import pytest
from httpx import ASGITransport, AsyncClient

TEST_DSN = os.getenv("SUPPLIER_LEDGER_TEST_DSN", "")
pytestmark = [
    pytest.mark.skipif(not TEST_DSN, reason="SUPPLIER_LEDGER_TEST_DSN is not set"),
    # anyio ships with FastAPI, so no extra pytest plugin is needed.
    pytest.mark.anyio,
]


@pytest.fixture
def anyio_backend() -> str:
    return "asyncio"

LEDGER_TABLES = (
    "supplier_payment_allocations",
    "supplier_ledger_entries",
    "supplier_payments",
    "supplier_opening_balances",
    "supplier_payable_invoices",
)


def _d(value: Any) -> Decimal:
    return Decimal(str(value)).quantize(Decimal("0.01"))


class World:
    """Two shops, an owner for each, and suppliers to work with."""

    def __init__(self, pool: asyncpg.Pool) -> None:
        self.pool = pool
        self.shop_a = str(uuid.uuid4())
        self.shop_b = str(uuid.uuid4())
        self.owner_a = {"sub": str(uuid.uuid4()), "role": "SHOP_OWNER", "storeId": self.shop_a}
        self.owner_b = {"sub": str(uuid.uuid4()), "role": "SHOP_OWNER", "storeId": self.shop_b}
        self.supplier_a = str(uuid.uuid4())
        self.supplier_a2 = str(uuid.uuid4())
        self.supplier_b = str(uuid.uuid4())

    async def seed(self) -> None:
        async with self.pool.acquire() as conn:
            for shop, name in ((self.shop_a, "Test Shop A"), (self.shop_b, "Test Shop B")):
                await conn.execute(
                    "INSERT INTO shops (id, shop_name) VALUES ($1, $2)", shop, name
                )
            for sid, shop, name, phone in (
                (self.supplier_a, self.shop_a, "Alpha Test Distributors", "9000000001"),
                (self.supplier_a2, self.shop_a, "Beta Test Agencies", "9000000002"),
                (self.supplier_b, self.shop_b, "Gamma Test Pharma", "9000000003"),
            ):
                await conn.execute(
                    """INSERT INTO suppliers (id, store_id, name, phone, status)
                       VALUES ($1, $2, $3, $4, 'ACTIVE')""",
                    sid,
                    shop,
                    name,
                    phone,
                )

    async def cleanup(self) -> None:
        async with self.pool.acquire() as conn:
            for table in LEDGER_TABLES:
                await conn.execute(
                    f"DELETE FROM {table} WHERE store_id = ANY($1::text[])",
                    [self.shop_a, self.shop_b],
                )
            # Shops cascade to suppliers, purchase orders, stock and movements.
            await conn.execute(
                "DELETE FROM shops WHERE id = ANY($1::uuid[])", [self.shop_a, self.shop_b]
            )


@pytest.fixture
async def world() -> AsyncIterator[World]:
    pool = await asyncpg.create_pool(TEST_DSN, min_size=1, max_size=5)
    w = World(pool)
    await w.seed()
    try:
        yield w
    finally:
        await w.cleanup()
        await pool.close()


def _client(world: World, user: dict[str, Any]) -> AsyncClient:
    from app.common.deps import get_current_user
    from app.main import app

    app.state.pg_pool = world.pool
    app.dependency_overrides[get_current_user] = lambda: user
    return AsyncClient(transport=ASGITransport(app=app), base_url="http://test")


@pytest.fixture(autouse=True)
def _clear_overrides() -> AsyncIterator[None]:
    yield
    from app.main import app

    app.dependency_overrides.clear()


SUPPLIER_NAMES = {
    "a": "Alpha Test Distributors",
    "a2": "Beta Test Agencies",
    "b": "Gamma Test Pharma",
}


async def _bill(
    world: World,
    supplier_id: str,
    amount: float,
    number: str | None = None,
    invoice_date: str | None = None,
    due_date: str | None = None,
) -> None:
    """Post a supplier bill the way a received purchase or invoice does."""
    from app.modules.supplier_ledger.service import SupplierLedgerService
    from app.modules.supplier_ledger.tables import ensure_ledger_tables

    names = {
        world.supplier_a: SUPPLIER_NAMES["a"],
        world.supplier_a2: SUPPLIER_NAMES["a2"],
        world.supplier_b: SUPPLIER_NAMES["b"],
    }
    bill_id = f"BILL-{uuid.uuid4().hex[:8]}"
    await ensure_ledger_tables(world.pool)
    await SupplierLedgerService(world.pool).post_purchase_invoice_payable(
        store_id=world.shop_a if supplier_id != world.supplier_b else world.shop_b,
        supplier_id=supplier_id,
        supplier_name=names[supplier_id],
        invoice_id=bill_id,
        invoice_number=number or bill_id,
        invoice_date=date.fromisoformat(invoice_date) if invoice_date else date.today(),
        payable_amount=f"{amount:.2f}",
        due_date=date.fromisoformat(due_date) if due_date else None,
        inward_transaction_id=bill_id,
    )


async def test_a_supplier_bill_shows_on_the_statement(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        due = (date.today() + timedelta(days=15)).isoformat()
        await _bill(world, world.supplier_a, 125, "BILL-001", due_date=due)

        statement = (
            await client.get(f"/api/supplier-ledger/suppliers/{world.supplier_a}/statement")
        ).json()
        assert statement["supplier_name"] == "Alpha Test Distributors"
        [bill] = statement["outstanding_invoices"]
        assert bill["invoice_number"] == "BILL-001"
        assert bill["due_date"] == due
        assert _d(bill["outstanding_amount"]) == _d("125.00")
        assert _d(statement["closing_balance"]) == _d("125.00")


async def test_payments_go_to_the_oldest_bill_first_and_extra_becomes_advance(
    world: World,
) -> None:
    async with _client(world, world.owner_a) as client:
        await _bill(world, world.supplier_a, 100, "OLD", invoice_date="2026-11-01")
        await _bill(world, world.supplier_a, 50, "NEW", invoice_date="2026-11-20")

        base = f"/api/supplier-ledger/suppliers/{world.supplier_a}"
        suggestion = (
            await client.post(f"{base}/payments/suggest-allocation", json={"amount": "120.00"})
        ).json()
        picks = {s["invoice_number"]: _d(s["suggested_allocation"]) for s in suggestion["suggestions"]}
        assert picks == {"OLD": _d(100), "NEW": _d(20)}

        body = {
            "payment_date": date.today().isoformat(),
            "amount": "200.00",
            "payment_mode": "UPI",
            "allocations": [
                {
                    "payable_invoice_id": s["payable_invoice_id"],
                    "allocated_amount": s["suggested_allocation"],
                }
                for s in suggestion["suggestions"]
            ],
            "retain_excess_as_advance": True,
        }
        key = {"Idempotency-Key": "pay-test-1"}
        payment = await client.post(f"{base}/payments", json=body, headers=key)
        assert payment.status_code == 201, payment.text

        # A retried request with the same key returns the same payment instead
        # of paying twice.
        repeat = await client.post(f"{base}/payments", json=body, headers=key)
        assert repeat.status_code == 200
        assert repeat.json()["id"] == payment.json()["id"]

        ledger = (await client.get("/api/supplier-ledger")).json()
        [alpha] = [s for s in ledger["suppliers"] if s["supplier_id"] == world.supplier_a]
        assert _d(alpha["total_purchases"]) == _d(150)
        assert _d(alpha["total_payments"]) == _d(200)
        assert _d(alpha["gross_outstanding_payable"]) == _d(30)
        assert _d(alpha["available_advance"]) == _d(80)

        advance = (await client.get("/api/supplier-ledger", params={"filter": "advance"})).json()
        assert [s["supplier_id"] for s in advance["suppliers"]] == [world.supplier_a]


async def test_overdue_bills_show_in_the_filter_and_report(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        past = (date.today() - timedelta(days=5)).isoformat()
        older = (date.today() - timedelta(days=20)).isoformat()
        await _bill(world, world.supplier_a2, 100, invoice_date=older, due_date=past)

        overdue = (await client.get("/api/supplier-ledger", params={"filter": "overdue"})).json()
        assert [s["supplier_name"] for s in overdue["suppliers"]] == ["Beta Test Agencies"]
        assert _d(overdue["total_overdue"]) == _d(100)

        report = (await client.get("/api/supplier-ledger/reports/outstanding-invoices", params={"overdue_only": "true"})).json()
        assert len(report) == 1 and report[0]["is_overdue"] and report[0]["days_overdue"] == 5


async def test_reversing_a_payment_restores_what_is_owed(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        await _bill(world, world.supplier_a, 300)
        base = f"/api/supplier-ledger/suppliers/{world.supplier_a}"
        statement = (await client.get(f"{base}/statement")).json()
        bill_id = statement["outstanding_invoices"][0]["id"]
        payment = (
            await client.post(
                f"{base}/payments",
                json={
                    "payment_date": date.today().isoformat(),
                    "amount": "300.00",
                    "payment_mode": "CASH",
                    "allocations": [{"payable_invoice_id": bill_id, "allocated_amount": "300.00"}],
                },
            )
        ).json()
        paid = (await client.get(f"{base}/statement")).json()
        assert _d(paid["summary"]["gross_outstanding_payable"]) == _d(0)

        reversed_ = await client.post(
            f"{base}/payments/{payment['id']}/reverse", json={"reason": "Entered twice"}
        )
        assert reversed_.status_code == 200, reversed_.text
        after = (await client.get(f"{base}/statement")).json()
        assert _d(after["summary"]["gross_outstanding_payable"]) == _d(300)

        history = (await client.get("/api/supplier-ledger/reports/payments")).json()
        assert [p["status"] for p in history] == ["REVERSED"]


async def test_opening_balance_counts_toward_outstanding(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        response = await client.post(
            f"/api/supplier-ledger/suppliers/{world.supplier_a2}/opening-balances",
            json={
                "balance_type": "OPENING_PAYABLE",
                "amount": "450.00",
                "effective_date": "2026-04-01",
            },
        )
        assert response.status_code == 201, response.text
        ledger = (await client.get("/api/supplier-ledger", params={"search": "beta"})).json()
        [beta] = ledger["suppliers"]
        assert _d(beta["gross_outstanding_payable"]) == _d(450)


async def test_another_shop_cannot_see_or_use_a_supplier(world: World) -> None:
    await _bill(world, world.supplier_a, 99)

    async with _client(world, world.owner_b) as client:
        ledger = (await client.get("/api/supplier-ledger")).json()
        assert [s["supplier_name"] for s in ledger["suppliers"]] == ["Gamma Test Pharma"]
        assert _d(ledger["total_purchases"]) == _d(0)

        statement = await client.get(
            f"/api/supplier-ledger/suppliers/{world.supplier_a}/statement"
        )
        assert statement.status_code == 404
        payment = await client.post(
            f"/api/supplier-ledger/suppliers/{world.supplier_a}/payments",
            json={"payment_date": date.today().isoformat(), "amount": "10.00"},
        )
        assert payment.status_code == 404
        # Naming shop A explicitly is refused outright.
        forced = await client.get("/api/supplier-ledger", params={"storeId": world.shop_a})
        assert forced.status_code == 403
