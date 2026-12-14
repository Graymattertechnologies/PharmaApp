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


async def _create_po(
    client: AsyncClient, supplier_id: str | None, lines: list[tuple[str, int, float]]
) -> dict[str, Any]:
    response = await client.post(
        "/api/purchase-orders",
        json={
            "supplierId": supplier_id,
            "items": [
                {"medicineName": name, "quantity": qty, "unitCost": cost}
                for name, qty, cost in lines
            ],
        },
    )
    assert response.status_code == 201, response.text
    return response.json()["purchaseOrder"]


async def _receive(client: AsyncClient, order_id: str, bill: dict[str, Any] | None = None):
    return await client.post(f"/api/purchase-orders/{order_id}/receive", json=bill)


async def test_receiving_a_purchase_order_posts_the_bill_to_the_ledger(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        order = await _create_po(client, world.supplier_a, [("Test Tab 500", 10, 12.5)])
        due = (date.today() + timedelta(days=15)).isoformat()
        response = await _receive(client, order["_id"], {"invoiceNumber": "BILL-001", "dueDate": due})
        assert response.status_code == 200, response.text
        assert response.json()["supplierLedgerPosted"] is True

        statement = (
            await client.get(f"/api/supplier-ledger/suppliers/{world.supplier_a}/statement")
        ).json()
        assert statement["supplier_name"] == "Alpha Test Distributors"
        [bill] = statement["outstanding_invoices"]
        assert bill["invoice_number"] == "BILL-001"
        assert bill["due_date"] == due
        assert _d(bill["outstanding_amount"]) == _d("125.00")
        assert _d(statement["closing_balance"]) == _d("125.00")

        # Receiving twice is refused, so the bill can never be posted twice.
        again = await _receive(client, order["_id"])
        assert again.status_code == 400


async def test_an_order_without_a_supplier_is_received_but_not_posted(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        order = await _create_po(client, None, [("Test Syrup", 2, 40)])
        response = await _receive(client, order["_id"])
        assert response.status_code == 200, response.text
        assert response.json()["supplierLedgerPosted"] is False
        ledger = (await client.get("/api/supplier-ledger")).json()
        assert _d(ledger["total_purchases"]) == _d(0)


async def test_a_bad_due_date_receives_nothing(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        order = await _create_po(client, world.supplier_a, [("Test Cap", 5, 10)])
        response = await _receive(
            client,
            order["_id"],
            {"invoiceDate": "2026-12-09", "dueDate": "2026-12-01"},
        )
        assert response.status_code == 400
        detail = (await client.get(f"/api/purchase-orders/{order['_id']}")).json()
        assert detail["purchaseOrder"]["status"] == "ORDERED"
        async with world.pool.acquire() as conn:
            stock = await conn.fetchval(
                "SELECT COUNT(*) FROM inventory_items WHERE store_id = $1", world.shop_a
            )
        assert stock == 0


async def test_payments_go_to_the_oldest_bill_first_and_extra_becomes_advance(
    world: World,
) -> None:
    async with _client(world, world.owner_a) as client:
        first = await _create_po(client, world.supplier_a, [("Test A", 10, 10)])  # 100
        await _receive(client, first["_id"], {"invoiceNumber": "OLD", "invoiceDate": "2026-11-01"})
        second = await _create_po(client, world.supplier_a, [("Test B", 5, 10)])  # 50
        await _receive(client, second["_id"], {"invoiceNumber": "NEW", "invoiceDate": "2026-11-20"})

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
        order = await _create_po(client, world.supplier_a2, [("Test Overdue", 4, 25)])
        past = (date.today() - timedelta(days=5)).isoformat()
        older = (date.today() - timedelta(days=20)).isoformat()
        await _receive(client, order["_id"], {"invoiceDate": older, "dueDate": past})

        overdue = (await client.get("/api/supplier-ledger", params={"filter": "overdue"})).json()
        assert [s["supplier_name"] for s in overdue["suppliers"]] == ["Beta Test Agencies"]
        assert _d(overdue["total_overdue"]) == _d(100)

        report = (await client.get("/api/supplier-ledger/reports/outstanding-invoices", params={"overdue_only": "true"})).json()
        assert len(report) == 1 and report[0]["is_overdue"] and report[0]["days_overdue"] == 5


async def test_reversing_a_payment_restores_what_is_owed(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        order = await _create_po(client, world.supplier_a, [("Test Rev", 1, 300)])
        await _receive(client, order["_id"])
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
    async with _client(world, world.owner_a) as client:
        order = await _create_po(client, world.supplier_a, [("Test Private", 1, 99)])
        await _receive(client, order["_id"])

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
