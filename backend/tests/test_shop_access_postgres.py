"""Who may reach which shop, with real sign-in tokens.

Needs a disposable PostgreSQL database set up with ``python -m scripts.init_db``
and ``python -m scripts.seed_snapshot``; skipped otherwise:

    BUGFIX_TEST_DSN=postgresql://... python -m pytest tests/test_shop_access_postgres.py
"""

from __future__ import annotations

import os
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, AsyncIterator

import asyncpg
import pytest
from httpx import ASGITransport, AsyncClient

DSN = os.getenv("BUGFIX_TEST_DSN", "")
pytestmark = [
    pytest.mark.skipif(not DSN, reason="BUGFIX_TEST_DSN is not set"),
    pytest.mark.anyio,
    pytest.mark.real_sign_in,
]


@pytest.fixture
def anyio_backend() -> str:
    return "asyncio"


class World:
    def __init__(self, conn: asyncpg.Connection, client: AsyncClient) -> None:
        self.conn, self.client = conn, client
        self.shop, self.other_shop = str(uuid.uuid4()), str(uuid.uuid4())
        self.tokens: dict[str, str] = {}

    async def add_user(self, name: str, role: str, shop: str | None) -> None:
        from app.common.security import encode_access_token

        user, session = str(uuid.uuid4()), str(uuid.uuid4())
        await self.conn.execute(
            "INSERT INTO users (id, full_name, role, status) VALUES ($1, $2, $3, 'ACTIVE')", user, name, role
        )
        if shop:
            await self.conn.execute(
                "INSERT INTO shops (id, shop_name, owner_user_id) VALUES ($1, $2, $3)", shop, f"{name} Medicals", user
            )
            await self.conn.execute("UPDATE users SET owner_store_id = $1 WHERE id = $2", shop, user)
        await self.conn.execute(
            """INSERT INTO sessions (id, user_id, refresh_token_hash, token_family_id, expires_at)
               VALUES ($1, $2, $3, $4, $5)""",
            session, user, uuid.uuid4().hex, str(uuid.uuid4()), datetime.now(timezone.utc) + timedelta(hours=1),
        )
        self.tokens[name] = encode_access_token({"sub": user, "sid": session, "role": role})

    async def status(self, who: str | None, method: str, path: str, acting: str | None = None, **kw: Any) -> int:
        return (await self.call(who, method, path, acting, **kw)).status_code

    async def call(self, who: str | None, method: str, path: str, acting: str | None = None, **kw: Any) -> Any:
        headers = {**kw.pop("headers", {})}
        if who:
            headers["Authorization"] = f"Bearer {self.tokens[who]}"
        if acting:
            headers["X-Acting-Store"] = acting
        return await self.client.request(method, f"/api/v1{path}", headers=headers, **kw)


@pytest.fixture
async def world(monkeypatch: pytest.MonkeyPatch) -> AsyncIterator[World]:
    from app.db.postgres import _init_connection
    from app.main import app, settings

    for field in ("database_url", "DATABASE_URL", "postgres_url", "postgres_dsn"):
        monkeypatch.setattr(settings, field, DSN)
    conn = await asyncpg.connect(DSN)
    await _init_connection(conn)
    async with app.router.lifespan_context(app):
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test", follow_redirects=True) as client:
            w = World(conn, client)
            await w.add_user("owner", "SHOP_OWNER", w.shop)
            await w.add_user("other", "SHOP_OWNER", w.other_shop)
            await w.add_user("admin", "SUPER_ADMIN", None)
            yield w
    await conn.close()


SHOP_PAGES = [
    "/stores/{s}/inventory",
    "/stores/{s}/inventory/expiry",
    "/stores/{s}/inventory/low-stock",
    "/stores/{s}/inventory/reconciliations",
    "/stores/{s}/purchase-invoices/",
    "/stores/{s}/suppliers",
    "/stores/{s}/purchase-orders",
    "/stores/{s}/customers",
    "/stores/{s}/refills/due",
    "/stores/{s}/udhaar",
    "/stores/{s}/special-orders",
    "/stores/{s}/dashboard/today",
    "/sales-reports?store_id={s}",
]


@pytest.mark.parametrize("page", SHOP_PAGES)
async def test_each_shop_page_is_private_to_its_shop(world: World, page: str) -> None:
    path = page.format(s=world.shop)
    assert await world.status(None, "GET", path) == 401
    assert await world.status("owner", "GET", path) == 200
    assert await world.status("other", "GET", path) == 403
    assert await world.status("admin", "GET", path, acting=world.shop) == 200


async def test_typed_headers_do_not_open_a_shop(world: World) -> None:
    fake = {"X-Role": "superadmin", "X-Store-Id": world.shop, "X-Store-Role": "owner", "X-Dev-Stores": world.shop}
    for page in ("/stores/{s}/suppliers", "/stores/{s}/customers", "/stores/{s}/dashboard/today"):
        assert await world.status(None, "GET", page.format(s=world.shop), headers=fake) == 401


async def test_placeholder_shops_are_gone(world: World) -> None:
    for shop in ("main_store", "default_store", "s1"):
        assert await world.status("admin", "GET", f"/stores/{shop}/inventory") == 404
        assert await world.status("owner", "GET", f"/stores/{shop}/inventory") == 403


async def test_admin_works_inside_the_shop_they_opened(world: World) -> None:
    from app.modules.stock import core as stock

    product = await stock.ensure_product(world.conn, world.shop, name="Acting Test", base_unit="tablet")
    await stock.receive(
        world.conn, world.shop, product_id=product, batch_number="ACT1",
        expiry_date=(datetime.now() + timedelta(days=500)).date(), quantity=30,
    )
    for page in ("/inventory/items", "/bills", "/customers", "/reports/overview", "/products", "/prescriptions"):
        assert await world.status("admin", "GET", page, acting=world.shop) == 200, page
    mine = (await world.call("admin", "GET", "/shops/me", acting=world.shop)).json()
    assert mine["shop"]["shopName"] == "owner Medicals"
    assert "Acting Test" in (await world.call("admin", "GET", "/inventory/items", acting=world.shop)).text
    assert "Acting Test" not in (await world.call("admin", "GET", "/inventory/items", acting=world.other_shop)).text
    assert (await world.call("admin", "GET", "/shops/me", acting=str(uuid.uuid4()))).status_code == 404


async def test_owner_cannot_use_the_admin_shop_header(world: World) -> None:
    mine = (await world.call("other", "GET", "/shops/me", acting=world.shop)).json()
    assert mine["shop"]["shopName"] == "other Medicals"


async def test_the_catalogue_needs_a_sign_in(world: World) -> None:
    medicine = {"brand_name": "Nobody", "form": "tablet", "category": "medicine", "base_unit": "tablet"}
    assert await world.status(None, "GET", "/products") == 401
    assert await world.status(None, "POST", "/products", json=medicine) == 401


async def test_health_is_measured(world: World) -> None:
    assert await world.status(None, "GET", "/integrations/health") == 401
    body = (await world.call("owner", "GET", "/integrations/health")).json()
    by_key = {m["key"]: m["status"] for m in body["modules"]}
    assert by_key["database"] == "OPERATIONAL"
    await world.conn.execute("ALTER TABLE bills RENAME TO bills_hidden")
    try:
        body = (await world.call("owner", "GET", "/integrations/health")).json()
    finally:
        await world.conn.execute("ALTER TABLE bills_hidden RENAME TO bills")
    assert body["overall"] == "UNAVAILABLE"
    assert {m["key"]: m["status"] for m in body["modules"]}["sales"] == "UNAVAILABLE"


async def test_simulated_answers_are_refused(world: World) -> None:
    scan = {"file_name": "a.jpg", "report_reference": "SR-X", "report_date": "2026-12-15"}
    assert await world.status("owner", "POST", "/sales-reports/scan", json=scan) == 410
    op = {"deviceId": "d1", "operations": [{"clientOperationId": "op-1", "module": "inventory"}]}
    body = (await world.call("owner", "POST", "/sync/push", json=op)).json()
    assert body["results"][0]["status"] == "FAILED_PERMANENT"


async def test_a_sales_register_stays_in_its_shop(world: World) -> None:
    import json

    rid = f"SR-{uuid.uuid4().hex[:8]}"
    doc = {
        "id": rid, "store_id": world.shop, "report_reference": rid, "report_date": "2026-12-15", "file_name": "a.jpg",
        "status": "PENDING_REVIEW", "total_lines": 0, "resolved_lines": 0, "unresolved_lines": 0,
        "total_quantity_deducted": 0, "lines": [], "deductions_preview": [], "created_at": "2026-12-15T00:00:00Z",
        "created_by": "t", "created_date": "2026-12-15T00:00:00Z", "is_deleted": False,
    }
    await world.conn.execute(
        "INSERT INTO app_documents (collection, document_id, payload) VALUES ('salesReports', $1, $2::text::jsonb)",
        rid, json.dumps(doc),
    )
    assert await world.status(None, "GET", f"/sales-reports/{rid}") == 401
    assert await world.status("owner", "GET", f"/sales-reports/{rid}") == 200
    assert await world.status("other", "GET", f"/sales-reports/{rid}") == 404
    assert await world.status("other", "DELETE", f"/sales-reports/{rid}") == 404


async def test_suspending_a_shop_stops_saving_but_not_reading(world: World) -> None:
    medicine = {"medicineName": "Suspend Test", "barcode": "SUSP1", "batchNumber": "B1", "quantity": 5,
                "sellingPrice": 10, "expiryDate": "2030-01-31"}
    body = {"status": "SUSPENDED"}
    assert await world.status("admin", "PATCH", f"/admin/shops/{world.shop}/status", json=body) == 200
    blocked = await world.call("owner", "POST", "/inventory/items", json=medicine)
    assert blocked.status_code == 403 and blocked.json()["code"] == "SHOP_SUSPENDED"
    assert await world.status("owner", "POST", f"/stores/{world.shop}/suppliers", json={"name": "X"}) == 403
    assert await world.status("owner", "GET", "/customers") == 200
    ticket = {"category": "OTHER", "subject": "Suspended", "description": "Please reactivate my shop"}
    assert (await world.call("owner", "POST", "/tickets", json=ticket)).json().get("code") != "SHOP_SUSPENDED"
    assert await world.status("admin", "PATCH", f"/admin/shops/{world.shop}/status", json={"status": "ACTIVE"}) == 200
    assert (await world.call("owner", "POST", "/inventory/items", json=medicine)).json().get("code") != "SHOP_SUSPENDED"
