"""Regression tests for the bugs reported on 15 December 2026.

They run the real app against a disposable PostgreSQL database set up with
``python -m scripts.init_db``. Without BUGFIX_TEST_DSN the module is skipped, so
the normal suite never touches a live database:

    BUGFIX_TEST_DSN=postgresql://... python -m pytest tests/test_bugfixes_dec15_postgres.py
"""

from __future__ import annotations

import os
import uuid
from datetime import date, timedelta
from typing import Any, AsyncIterator

import asyncpg
import pytest
from httpx import ASGITransport, AsyncClient

DSN = os.getenv("BUGFIX_TEST_DSN", "")
pytestmark = [
    pytest.mark.skipif(not DSN, reason="BUGFIX_TEST_DSN is not set"),
    pytest.mark.anyio,
]
LATER = (date.today() + timedelta(days=700)).isoformat()


@pytest.fixture
def anyio_backend() -> str:
    return "asyncio"


class World:
    """Two shops and a Super Admin, with the app running on the test database."""

    def __init__(self, conn: asyncpg.Connection, client: AsyncClient) -> None:
        self.conn, self.client = conn, client
        self.shop, self.other_shop = str(uuid.uuid4()), str(uuid.uuid4())
        self.owner = {"sub": str(uuid.uuid4()), "role": "SHOP_OWNER", "storeId": self.shop}
        self.other_owner = {"sub": str(uuid.uuid4()), "role": "SHOP_OWNER", "storeId": self.other_shop}
        self.admin = {"sub": str(uuid.uuid4()), "role": "SUPER_ADMIN"}

    def sign_in(self, user: dict[str, Any]) -> None:
        from app.common.deps import get_current_user
        from app.main import app

        app.dependency_overrides[get_current_user] = lambda: user

    async def call(self, method: str, path: str, **kwargs: Any) -> Any:
        return await self.client.request(method, f"/api/v1{path}", **kwargs)

    async def add_stock(self, name: str, unit: str, batch: str, expiry: date, quantity: int = 10) -> tuple[str, str]:
        from app.modules.stock import core as stock

        product_id = await stock.ensure_product(self.conn, self.shop, name=name, base_unit=unit)
        added = await stock.receive(
            self.conn, self.shop, product_id=product_id, batch_number=batch, expiry_date=expiry, quantity=quantity
        )
        return product_id, added["id"]

    async def quantity(self, batch: str) -> float | None:
        value = await self.conn.fetchval(
            "SELECT current_quantity FROM batches WHERE store_id = $1 AND batch_number = $2", self.shop, batch
        )
        return None if value is None else float(value)


@pytest.fixture
async def world(monkeypatch: pytest.MonkeyPatch) -> AsyncIterator[World]:
    from app.main import app, settings

    # conftest blanks the database settings; turn them on for these tests only.
    for field in ("database_url", "DATABASE_URL", "postgres_url", "postgres_dsn"):
        monkeypatch.setattr(settings, field, DSN)
    from app.db.postgres import _init_connection

    conn = await asyncpg.connect(DSN)
    await _init_connection(conn)
    async with app.router.lifespan_context(app):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test", follow_redirects=True) as client:
            w = World(conn, client)
            for user in (w.owner, w.other_owner, w.admin):
                await conn.execute(
                    "INSERT INTO users (id, full_name, role, status) VALUES ($1, 'Bugfix Test', $2, 'ACTIVE')",
                    user["sub"], user["role"],
                )
            for shop, owner in ((w.shop, w.owner), (w.other_shop, w.other_owner)):
                await conn.execute(
                    "INSERT INTO shops (id, shop_name, owner_user_id) VALUES ($1, 'Bugfix Shop', $2)", shop, owner["sub"]
                )
            w.sign_in(w.owner)
            try:
                yield w
            finally:
                app.dependency_overrides.clear()
                await conn.close()


def _invoice(number: str, **line: Any) -> dict[str, Any]:
    return {
        "supplier_name": "Regression Distributor",
        "invoice_number": number,
        "invoice_date": date.today().isoformat(),
        "items": [{
            "raw_medicine_name": "Regression Tab", "batch_number": f"B-{number}", "expiry_date": LATER,
            "quantity": 20, "unit": "tablet", "unit_cost_price": 2, **line,
        }],
    }


async def test_manual_invoice_is_listed_confirmed_and_added_to_stock_and_ledger(world: World) -> None:
    base = f"/stores/{world.shop}/purchase-invoices"
    created = await world.call("POST", f"{base}/manual", json=_invoice("M-1", free_quantity=2))
    assert created.status_code == 201, created.text
    invoice_id = created.json()["id"]

    assert invoice_id in (await world.call("GET", base)).text
    confirmed = await world.call("POST", f"{base}/{invoice_id}/confirm", json={"idempotency_key": "confirm-M-1"})
    assert confirmed.status_code == 200, confirmed.text
    posted = await world.call("POST", f"{base}/{invoice_id}/post-inventory")
    assert posted.status_code == 200, posted.text

    assert await world.quantity("B-M-1") == 22  # 20 bought + 2 free
    assert posted.json()["supplier_ledger_posted"] is True
    owed = await world.conn.fetchval(
        "SELECT payable_amount FROM supplier_payable_invoices WHERE store_id = $1 AND invoice_id = $2",
        world.shop, invoice_id,
    )
    assert float(owed) == 40


async def test_duplicate_manual_invoice_says_so(world: World) -> None:
    path = f"/stores/{world.shop}/purchase-invoices/manual"
    assert (await world.call("POST", path, json=_invoice("D-1"))).status_code == 201
    again = await world.call("POST", path, json=_invoice("D-1"))
    assert again.status_code == 409
    assert again.json()["code"] == "DUPLICATE_INVOICE_REFERENCE"


async def test_expired_batch_is_never_billed(world: World) -> None:
    yesterday = date.today() - timedelta(days=1)
    _, batch_id = await world.add_stock("Regression Syrup", "BOTTLE", "EXP-1", yesterday)

    async def bill(**line: Any) -> Any:
        return await world.call("POST", "/bills", json={"items": [{"quantity": 1, "unitPrice": 10, **line}]})

    picked = await bill(inventoryItemId=batch_id)
    typed = await bill(medicineName="regression syrup", batchNumber="exp-1")
    assert picked.status_code == 400
    assert (typed.status_code, typed.json()["code"]) == (400, "BATCH_EXPIRED")
    assert await world.quantity("EXP-1") == 10
    # The same batch number on some other medicine is not this batch.
    assert (await bill(medicineName="Something else", batchNumber="EXP-1")).status_code == 201


@pytest.mark.parametrize(
    ("base_unit", "unit", "added"),
    [("PIECE", None, 10), ("PIECE", "strip", 10), ("BOTTLE", "strip", 10), ("TABLET", None, 10), ("TABLET", "strip", 100)],
)
async def test_received_goods_are_counted_in_the_medicines_unit(
    world: World, base_unit: str, unit: str | None, added: int
) -> None:
    product_id, _ = await world.add_stock("Regression Item", base_unit, "OLD", date.fromisoformat(LATER))
    line = {
        "product_id": product_id, "product_name": "Regression Item", "batch_number": "NEW",
        "expiry_date": LATER, "quantity_entered": 10,
    }
    if unit:
        line["unit_entered"] = unit
    response = await world.call("POST", f"/stores/{world.shop}/inventory/receive", json={
        "source_type": "GOODS_RECEIPT", "source_id": "G1", "source_number": "G1", "verified_by": "tester", "items": [line],
    })
    assert response.status_code == 200, response.text
    assert await world.quantity("NEW") == added
    kept = await world.conn.fetchval(
        "SELECT base_unit FROM stock_products WHERE store_id = $1 AND product_id = $2", world.shop, product_id
    )
    assert kept == base_unit


async def test_purchase_order_receipt_without_a_unit_uses_the_ordered_unit(world: World) -> None:
    syringe, _ = await world.add_stock("Regression Syringe", "PIECE", "OLD-S", date.fromisoformat(LATER))
    tablet, _ = await world.add_stock("Regression Tablet", "TABLET", "OLD-T", date.fromisoformat(LATER))
    base = f"/stores/{world.shop}"
    supplier = await world.call("POST", f"{base}/suppliers", json={"name": "PO Supplier", "phone": "9876543210"})
    assert supplier.status_code == 201, supplier.text
    lines = [
        {"product_id": pid, "product_name": name, "ordered_quantity": 10, "unit": "strip", "unit_rate_paise": 100}
        for pid, name in ((syringe, "Regression Syringe"), (tablet, "Regression Tablet"))
    ]
    order = await world.call("POST", f"{base}/purchase-orders", json={
        "supplier_id": supplier.json()["id"], "supplier_name": "PO Supplier", "items": lines,
    })
    assert order.status_code == 201, order.text
    po_id = order.json()["id"]
    sent = await world.call("POST", f"{base}/purchase-orders/{po_id}/send", json={"channel": "whatsapp", "sent_by": "tester"})
    assert sent.status_code == 200, sent.text
    receipt = await world.call("POST", f"{base}/purchase-orders/{po_id}/receipts", json={"verified_by": "tester", "items": [
        {"product_id": pid, "product_name": name, "received_now": 10, "batch_number": batch, "expiry_date": LATER}
        for pid, name, batch in ((syringe, "Regression Syringe", "R-S"), (tablet, "Regression Tablet", "R-T"))
    ]})
    assert receipt.status_code == 201, receipt.text
    assert await world.quantity("R-S") == 10
    assert await world.quantity("R-T") == 100


async def test_tickets_are_saved_private_to_the_shop_and_reach_super_admin(world: World) -> None:
    upload = await world.call("POST", "/tickets/attachments", data={"storeId": world.shop},
                              files={"file": ("screen shot.png", b"png-bytes", "image/png")})
    assert upload.status_code == 200, upload.text
    request = {
        "storeId": world.shop, "clientRequestId": str(uuid.uuid4()), "subject": "Printer stopped",
        "description": "No print", "category": "BUG", "priority": "HIGH", "attachmentIds": [upload.json()["id"]],
    }
    created = await world.call("POST", "/tickets", json=request)
    assert created.status_code == 201, created.text
    ticket = created.json()
    assert [a["fileName"] for a in ticket["attachments"]] == ["screen shot.png"]
    # Sending the same request again does not open a second ticket.
    repeat = await world.call("POST", "/tickets", json=request)
    assert (repeat.status_code, repeat.json()["id"]) == (200, ticket["id"])
    assert await world.conn.fetchval("SELECT count(*) FROM tickets WHERE store_id = $1", world.shop) == 1

    world.sign_in(world.admin)
    assert (await world.call("GET", "/admin/tickets/stats")).status_code == 200
    listed = (await world.call("GET", "/admin/tickets", params={"view": "all", "sort": "newest"})).json()
    assert ticket["id"] in [t["id"] for t in listed["tickets"]]
    admin_path = f"/admin/tickets/{ticket['id']}"
    file = await world.call("GET", f"{admin_path}/attachments/{upload.json()['id']}")
    assert file.content == b"png-bytes"
    for step in (
        await world.call("POST", f"{admin_path}/messages", json={"body": "secret note", "internal": True}),
        await world.call("POST", f"{admin_path}/messages", json={"body": "Try restarting it"}),
        await world.call("PATCH", f"{admin_path}/assignee", json={"assigneeUserId": world.admin["sub"]}),
        await world.call("PATCH", f"{admin_path}/priority", json={"priority": "LOW"}),
        await world.call("PATCH", f"{admin_path}/status", json={"status": "WAITING_FOR_USER", "note": "Did it work?"}),
    ):
        assert step.status_code == 200, step.text
    assert "secret note" in (await world.call("GET", admin_path)).text

    world.sign_in(world.owner)
    detail = await world.call("GET", f"/tickets/{ticket['id']}", params={"storeId": world.shop})
    assert "Try restarting it" in detail.text
    assert "secret note" not in detail.text
    reply = await world.call("POST", f"/tickets/{ticket['id']}/messages", json={"storeId": world.shop, "body": "Yes"})
    assert reply.json()["status"] == "IN_PROGRESS"
    closed = await world.call("PATCH", f"/tickets/{ticket['id']}/status", json={"storeId": world.shop, "status": "CLOSED"})
    assert (closed.json()["status"], closed.json()["canReply"]) == ("CLOSED", False)

    world.sign_in(world.other_owner)
    assert (await world.call("GET", "/tickets")).json()["tickets"] == []
    assert (await world.call("GET", "/tickets", params={"storeId": world.shop})).status_code == 403
    assert (await world.call("GET", f"/tickets/{ticket['id']}")).status_code == 404


async def test_tickets_need_a_signed_in_user(world: World) -> None:
    from app.main import app

    app.dependency_overrides.clear()
    for params in ({}, {"storeId": "all"}, {"storeId": world.shop}):
        assert (await world.call("GET", "/tickets", params=params)).status_code == 401


# --- Bugs reported on 16 December 2026 ---------------------------------------


async def test_same_batch_on_two_lines_is_deducted_for_both(world: World) -> None:
    product_id, batch_id = await world.add_stock("Regression Strips", "PIECE", "DUP", date.fromisoformat(LATER))
    line = {"inventoryItemId": batch_id, "quantity": 2, "unitPrice": 10}
    assert (await world.call("POST", "/bills", json={"items": [line, line]})).status_code == 201
    assert await world.quantity("DUP") == 6

    # Together the two lines need more than is left: nothing is sold.
    line["quantity"] = 4
    refused = await world.call("POST", "/bills", json={"items": [line, line]})
    assert (refused.status_code, refused.json()["code"]) == (400, "INSUFFICIENT_STOCK")
    assert await world.quantity("DUP") == 6

    # Low stock shows the medicine as sold out once the rest is billed.
    line["quantity"] = 3
    assert (await world.call("POST", "/bills", json={"items": [line, line]})).status_code == 201
    listed = (await world.call("GET", f"/stores/{world.shop}/inventory/low-stock")).json()["items"]
    row = next(r for r in listed if r["product_id"] == product_id)
    assert (row["quantity_base"], row["status"]) == (0, "OUT_OF_STOCK")


async def test_one_line_can_be_filled_from_several_batches(world: World) -> None:
    soon = date.today() + timedelta(days=90)
    _, first = await world.add_stock("Regression Multi", "TABLET", "M-SOON", soon)
    _, second = await world.add_stock("Regression Multi", "TABLET", "M-LATE", date.fromisoformat(LATER))
    bill = await world.call("POST", "/bills", json={"items": [
        {"inventoryItemId": first, "quantity": 12, "unitPrice": 2},
        {"inventoryItemId": second, "quantity": 5, "unitPrice": 2},
    ]})
    assert bill.status_code == 201, bill.text
    assert [i["batchNumber"] for i in bill.json()["bill"]["items"]] == ["M-SOON, M-LATE", "M-LATE"]
    assert await world.quantity("M-SOON") == 0
    assert await world.quantity("M-LATE") == 3


async def test_manual_invoice_with_an_expired_medicine_is_refused(world: World) -> None:
    path = f"/stores/{world.shop}/purchase-invoices/manual"
    refused = await world.call("POST", path, json=_invoice("X-1", expiry_date="2004-11"))
    assert refused.status_code == 422
    assert "has expired" in refused.json()["message"]
    this_month = date.today().strftime("%Y-%m")
    assert (await world.call("POST", path, json=_invoice("X-2", expiry_date=this_month))).status_code == 201
