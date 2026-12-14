"""Bulk stock import against a real PostgreSQL database.

Needs a disposable database with ``schema.sql`` and migrations up to 0019.
Point ``STOCK_IMPORT_TEST_DSN`` at it; without that variable the module is
skipped, so the normal suite never touches a live database. Each test makes
its own shops and owners with made-up names and removes them afterwards.
"""

from __future__ import annotations

import os
import uuid
from datetime import date, timedelta
from typing import Any, AsyncIterator

import asyncpg
import pytest
from httpx import ASGITransport, AsyncClient

TEST_DSN = os.getenv("STOCK_IMPORT_TEST_DSN", "")
pytestmark = [
    pytest.mark.skipif(not TEST_DSN, reason="STOCK_IMPORT_TEST_DSN is not set"),
    pytest.mark.anyio,
]

NEXT_YEAR = date.today().year + 1


@pytest.fixture
def anyio_backend() -> str:
    return "asyncio"


class World:
    def __init__(self, pool: asyncpg.Pool) -> None:
        self.pool = pool
        self.shop_a = str(uuid.uuid4())
        self.shop_b = str(uuid.uuid4())
        self.owner_a_id = str(uuid.uuid4())
        self.owner_b_id = str(uuid.uuid4())
        self.owner_a = {"sub": self.owner_a_id, "role": "SHOP_OWNER", "storeId": self.shop_a}
        self.owner_b = {"sub": self.owner_b_id, "role": "SHOP_OWNER", "storeId": self.shop_b}

    async def seed(self) -> None:
        async with self.pool.acquire() as conn:
            for user_id, shop, name in (
                (self.owner_a_id, self.shop_a, "Import Test Shop A"),
                (self.owner_b_id, self.shop_b, "Import Test Shop B"),
            ):
                await conn.execute(
                    "INSERT INTO users (id, full_name, role, status) VALUES ($1, 'Import Test Owner', 'SHOP_OWNER', 'ACTIVE')",
                    user_id,
                )
                await conn.execute(
                    "INSERT INTO shops (id, shop_name, owner_user_id) VALUES ($1, $2, $3)", shop, name, user_id
                )

    async def cleanup(self) -> None:
        async with self.pool.acquire() as conn:
            shops = [self.shop_a, self.shop_b]
            await conn.execute("DELETE FROM audit_logs WHERE store_id::text = ANY($1::text[])", shops)
            # Shops cascade to imports, stock and movements.
            await conn.execute("DELETE FROM shops WHERE id = ANY($1::uuid[])", shops)
            await conn.execute(
                "DELETE FROM users WHERE id = ANY($1::uuid[])", [self.owner_a_id, self.owner_b_id]
            )

    async def stock(self, shop: str) -> list[dict[str, Any]]:
        rows = await self.pool.fetch(
            """SELECT medicine_name, barcode, batch_number, expiry_date, quantity, selling_price, reorder_level
                 FROM inventory_items WHERE store_id = $1 ORDER BY medicine_name, batch_number""",
            shop,
        )
        return [dict(r) for r in rows]

    async def movements(self, shop: str) -> list[dict[str, Any]]:
        rows = await self.pool.fetch(
            """SELECT movement_type, quantity, reason, client_ref
                 FROM stock_movements WHERE store_id = $1 ORDER BY client_ref""",
            shop,
        )
        return [dict(r) for r in rows]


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


@pytest.fixture(autouse=True)
def _clear_overrides() -> Any:
    yield
    from app.main import app

    app.dependency_overrides.clear()


def _client(world: World, user: dict[str, Any]) -> AsyncClient:
    from app.common.deps import get_current_user
    from app.main import app

    app.state.pg_pool = world.pool
    app.dependency_overrides[get_current_user] = lambda: user
    return AsyncClient(transport=ASGITransport(app=app), base_url="http://test")


def _csv(*lines: str) -> bytes:
    return ("\n".join(lines) + "\n").encode("utf-8")


HEADER = "Item Name,Barcode,Batch No,Exp,Cl. Stock,MRP,P.Rate"


async def _upload(client: AsyncClient, data: bytes, name: str = "old-stock.csv") -> dict[str, Any]:
    response = await client.post("/api/stock-imports", files={"file": (name, data, "text/csv")})
    assert response.status_code == 201, response.text
    return response.json()["import"]


async def test_upload_changes_no_stock_and_confirm_adds_it_once(world: World) -> None:
    data = _csv(
        HEADER,
        f"Import Test Dolo 650,,DL1,08/{NEXT_YEAR % 100:02d},20,30.5,21",
        f"Import Test Pan 40,8909999000011,PN9,MAR-{NEXT_YEAR % 100:02d},15,120,90",
        f"Import Test Old Syrup,,OS1,01/2020,3,55,",
        "Import Test Empty,,EM1,2030-01,0,10,",
        "Total,,,38,,,",
    )
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, data)
        summary = job["summary"]
        assert job["status"] == "REVIEW"
        assert job["missingColumns"] == []
        assert summary["counts"] == {"READY": 2, "WARNING": 1, "ERROR": 0, "SKIPPED": 2}
        assert summary["rowsToImport"] == 3
        assert summary["totalQuantity"] == 38
        assert summary["expiredBatches"] == 1
        assert summary["stockValue"] == pytest.approx(20 * 30.5 + 15 * 120 + 3 * 55)
        assert summary["canConfirm"] is True
        # Nothing reaches the shop's stock before confirmation.
        assert await world.stock(world.shop_a) == []

        page = (await client.get(f"/api/stock-imports/{job['id']}", params={"status": "SKIPPED"})).json()["import"]
        assert {r["skipReason"] is not None for r in page["rows"]} == {True}

        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 200, response.text
        confirmed = response.json()["import"]
        assert confirmed["status"] == "CONFIRMED"
        assert confirmed["result"]["created"] == 3
        assert confirmed["result"]["totalQuantity"] == 38

        stock = await world.stock(world.shop_a)
        assert [(s["medicine_name"], s["batch_number"], s["quantity"]) for s in stock] == [
            ("Import Test Dolo 650", "DL1", 20),
            ("Import Test Old Syrup", "OS1", 3),
            ("Import Test Pan 40", "PN9", 15),
        ]
        dolo = stock[0]
        assert dolo["barcode"].startswith("MANUAL-")
        assert dolo["expiry_date"].date() == date(NEXT_YEAR, 8, 31)
        assert dolo["selling_price"] == 30.5 and dolo["reorder_level"] == 10
        movements = await world.movements(world.shop_a)
        assert len(movements) == 3
        assert {(m["movement_type"], m["reason"]) for m in movements} == {("IN", "Opening stock")}
        assert all(m["client_ref"].startswith(f"stock-import:{job['id']}:") for m in movements)

        # A double tap returns the same result and adds nothing.
        again = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert again.status_code == 200 and again.json()["import"]["alreadyConfirmed"] is True
        assert len(await world.stock(world.shop_a)) == 3

        # The same file cannot be imported twice.
        response = await client.post("/api/stock-imports", files={"file": ("copy.csv", data, "text/csv")})
        assert response.status_code == 409
        assert response.json()["code"] == "FILE_ALREADY_IMPORTED"

        # Imported stock shows in the shop's inventory list.
        listed = await client.get("/api/inventory/items")
        assert listed.status_code == 200
        assert {i["medicineName"] for i in listed.json()["items"]} >= {"Import Test Dolo 650", "Import Test Pan 40"}


async def test_errors_block_confirm_until_fixed_or_skipped(world: World) -> None:
    data = _csv(
        HEADER,
        "Import Test A,,A1,soon,5,10,",
        "Import Test B,,B1,2030-01,-2,10,",
        "Import Test C,,C1,2030-01,4,10,",
        "import test c,,c1,2030-01,6,10,",
    )
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, data)
        assert job["summary"]["counts"]["ERROR"] == 3
        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 409 and response.json()["code"] == "IMPORT_HAS_ERRORS"
        assert await world.stock(world.shop_a) == []

        rows = (await client.get(f"/api/stock-imports/{job['id']}", params={"status": "ERROR"})).json()["import"]["rows"]
        by_name = {r["values"]["medicineName"].lower(): r for r in rows}
        assert "row 4" in by_name["import test c"]["errors"][0]["message"]

        fixed = await client.patch(
            f"/api/stock-imports/{job['id']}/rows/{by_name['import test a']['rowNo']}",
            json={"values": {"expiryDate": "31/12/2030"}},
        )
        assert fixed.status_code == 200
        assert fixed.json()["import"]["row"]["status"] == "READY"
        await client.patch(
            f"/api/stock-imports/{job['id']}/rows/{by_name['import test b']['rowNo']}",
            json={"values": {"quantity": 2}},
        )
        skipped = await client.post(
            f"/api/stock-imports/{job['id']}/rows/skip",
            json={"rowNos": [by_name["import test c"]["rowNo"]]},
        )
        assert skipped.json()["import"]["summary"]["canConfirm"] is True

        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 200, response.text
        stock = await world.stock(world.shop_a)
        assert [(s["batch_number"], s["quantity"]) for s in stock] == [("A1", 5), ("B1", 2), ("C1", 4)]


async def test_batch_already_in_stock_is_added_only_when_ticked(world: World) -> None:
    expiry = date(NEXT_YEAR, 6, 30)
    async with _client(world, world.owner_a) as client:
        created = await client.post(
            "/api/inventory/items",
            json={
                "medicineName": "Import Test Azee 500",
                "barcode": "",
                "batchNumber": "AZ1",
                "expiryDate": expiry.isoformat(),
                "quantity": 4,
                "sellingPrice": 70,
            },
        )
        assert created.status_code == 201, created.text

        job = await _upload(client, _csv(HEADER, f"IMPORT TEST AZEE-500,,az1,06/{NEXT_YEAR},6,70,"))
        [row] = (await client.get(f"/api/stock-imports/{job['id']}")).json()["import"]["rows"]
        assert row["status"] == "ERROR" and row["existing"]["quantity"] == 4

        ticked = await client.patch(f"/api/stock-imports/{job['id']}/rows/{row['rowNo']}", json={"addToExisting": True})
        assert ticked.json()["import"]["row"]["status"] == "READY"
        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 200, response.text
        assert response.json()["import"]["result"]["addedToExisting"] == 1

        stock = await world.stock(world.shop_a)
        assert [(s["batch_number"], s["quantity"]) for s in stock] == [("AZ1", 10)]
        reasons = [m["reason"] for m in await world.movements(world.shop_a)]
        assert sorted(reasons) == ["Opening stock", "Opening stock"]


async def test_confirm_is_all_or_nothing(world: World, monkeypatch: pytest.MonkeyPatch) -> None:
    from app.modules.stock_import import service

    original = service._write_stock

    async def fail_after_writing(*args: Any, **kwargs: Any) -> Any:
        await original(*args, **kwargs)
        raise RuntimeError("simulated failure after the stock rows were written")

    monkeypatch.setattr(service, "_write_stock", fail_after_writing)
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, _csv(HEADER, "Import Test X,,X1,2030-01,5,10,", "Import Test Y,,Y1,2030-01,5,10,"))
        with pytest.raises(RuntimeError):
            await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert await world.stock(world.shop_a) == []
        assert await world.movements(world.shop_a) == []
        status = await world.pool.fetchval("SELECT status FROM stock_import_jobs WHERE id = $1", job["id"])
        assert status == "REVIEW"


async def test_column_matching_is_required_and_remembered(world: World) -> None:
    data = _csv("Col1,Col2,Col3,Col4,Col5", "Import Test Q,Q1,2030-01,5,10")
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, data)
        assert set(job["missingColumns"]) == {"medicineName", "batchNumber", "expiryDate", "quantity", "sellingPrice"}
        assert job["summary"]["canConfirm"] is False

        mapping = {
            "medicineName": "Col1",
            "batchNumber": "Col2",
            "expiryDate": "Col3",
            "quantity": "Col4",
            "sellingPrice": "Col5",
        }
        response = await client.put(f"/api/stock-imports/{job['id']}/columns", json={"columnMap": mapping})
        assert response.status_code == 200
        assert response.json()["import"]["summary"]["counts"]["READY"] == 1

        # Next file with the same headings starts with the owner's matching.
        second = await _upload(client, _csv("Col1,Col2,Col3,Col4,Col5", "Import Test R,R1,2030-01,5,10"), "next.csv")
        assert second["missingColumns"] == []
        assert second["columnMap"]["medicineName"] == "Col1"


async def test_cancelled_import_cannot_be_confirmed(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, _csv(HEADER, "Import Test Z,,Z1,2030-01,5,10,"))
        assert (await client.post(f"/api/stock-imports/{job['id']}/cancel")).status_code == 200
        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 409 and response.json()["code"] == "IMPORT_CANCELLED"
        assert await world.stock(world.shop_a) == []


async def test_other_shops_and_staff_cannot_use_an_import(world: World) -> None:
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, _csv(HEADER, "Import Test S,,S1,2030-01,5,10,"))
    async with _client(world, world.owner_b) as client:
        response = await client.get(f"/api/stock-imports/{job['id']}")
        assert response.status_code == 404
        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 404
    staff = {
        "sub": str(uuid.uuid4()),
        "role": "STAFF",
        "storeId": world.shop_a,
        "permissions": ["billing", "inventory"],
    }
    async with _client(world, staff) as client:
        response = await client.post(f"/api/stock-imports/{job['id']}/confirm")
        assert response.status_code == 403
    assert await world.stock(world.shop_a) == []


async def test_excel_upload_and_template_download(world: World) -> None:
    import io

    from openpyxl import Workbook

    workbook = Workbook()
    sheet = workbook.active
    sheet.append(["Product", "Batch", "Expiry", "Qty", "MRP"])
    sheet.append(["Import Test Excel Tab", "EX1", date.today() + timedelta(days=400), 9, 12.5])
    buffer = io.BytesIO()
    workbook.save(buffer)
    async with _client(world, world.owner_a) as client:
        template = await client.get("/api/stock-imports/template", params={"format": "xlsx"})
        assert template.status_code == 200 and template.content[:2] == b"PK"
        job = await _upload(client, buffer.getvalue(), "stock.xlsx")
        assert job["fileType"] == "xlsx"
        assert job["summary"]["counts"]["READY"] == 1


async def test_skip_all_errors_and_fix_many_rows_at_once(world: World) -> None:
    data = _csv(
        HEADER,
        "Import Test M1,,M1,,5,10,",
        "Import Test M2,,M2,,6,10,",
        "Import Test M3,,M3,2030-01,-1,10,",
    )
    async with _client(world, world.owner_a) as client:
        job = await _upload(client, data)
        assert job["summary"]["counts"]["ERROR"] == 3
        rows = (await client.get(f"/api/stock-imports/{job['id']}")).json()["import"]["rows"]
        no_expiry = [r["rowNo"] for r in rows if r["values"]["medicineName"] in ("Import Test M1", "Import Test M2")]

        response = await client.patch(
            f"/api/stock-imports/{job['id']}/rows", json={"rowNos": no_expiry, "values": {"expiryDate": "06/2031"}}
        )
        assert response.status_code == 200, response.text
        assert response.json()["import"]["summary"]["counts"]["ERROR"] == 1

        bad = await client.patch(f"/api/stock-imports/{job['id']}/rows", json={"rowNos": no_expiry, "values": {"nope": 1}})
        assert bad.status_code == 400

        response = await client.post(f"/api/stock-imports/{job['id']}/rows/skip", json={"status": "ERROR"})
        summary = response.json()["import"]["summary"]
        assert summary["counts"]["SKIPPED"] == 1 and summary["canConfirm"] is True

        assert (await client.post(f"/api/stock-imports/{job['id']}/confirm")).status_code == 200
        stock = await world.stock(world.shop_a)
        assert [(s["batch_number"], s["expiry_date"].date()) for s in stock] == [
            ("M1", date(2031, 6, 30)),
            ("M2", date(2031, 6, 30)),
        ]
