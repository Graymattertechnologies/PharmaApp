"""The shop's single stock list (app.modules.stock.core) against PostgreSQL.

Uses a throw-away shop id and removes its rows afterwards. Skipped when the
local PostgreSQL database is not reachable.
"""

from __future__ import annotations

import uuid
from datetime import date, timedelta

import asyncpg
import pytest

from app.core.config import get_settings
from app.core.errors import ApiError
from app.modules.stock import core as stock

STORE = f"test-stock-{uuid.uuid4().hex[:8]}"
# Read before the shared test setup blanks DATABASE_URL for isolated tests.
_DB_URL = get_settings().asyncpg_url
_TABLES = ("stock_transactions", "stock_balances", "batches", "inventory_thresholds", "stock_products")


async def _connect():
    url = _DB_URL
    if not url.strip():
        pytest.skip("DATABASE_URL is not configured")
    try:
        conn = await asyncpg.connect(url, timeout=3)
    except Exception as exc:  # pragma: no cover - depends on the machine
        pytest.skip(f"PostgreSQL not reachable: {exc}")
    if not await conn.fetchval("SELECT to_regclass('stock_products') IS NOT NULL"):
        await conn.close()
        pytest.skip("Run scripts.init_db first (stock_products missing)")
    return conn


async def _cleanup(conn) -> None:
    for table in _TABLES:
        await conn.execute(f"DELETE FROM {table} WHERE store_id = $1", STORE)


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.fixture
async def conn():
    connection = await _connect()
    await _cleanup(connection)
    try:
        yield connection
    finally:
        await _cleanup(connection)
        await connection.close()


async def _stock_dolo(conn):
    pid = await stock.ensure_product(conn, STORE, name="Dolo 650", selling_price=30, reorder_level=10)
    soon = date.today() + timedelta(days=40)
    later = date.today() + timedelta(days=400)
    await stock.receive(conn, STORE, product_id=pid, batch_number="late", expiry_date=later, quantity=50)
    await stock.receive(conn, STORE, product_id=pid, batch_number="early", expiry_date=soon, quantity=20)
    return pid


@pytest.mark.anyio
async def test_same_medicine_from_different_screens_stays_one_product(conn):
    first = await stock.ensure_product(conn, STORE, name="Pan 40")
    again = await stock.ensure_product(conn, STORE, name="pan 40", product_id="MED-999")
    assert first == again


@pytest.mark.anyio
async def test_sale_takes_earliest_expiry_first(conn):
    pid = await _stock_dolo(conn)
    allocations = await stock.issue_fefo(conn, STORE, pid, 25)
    taken = {a["batch_number"]: a["quantity_taken"] for a in allocations}
    assert taken == {"EARLY": 20, "LATE": 5}
    items = {i["batch_number"]: i["quantity"] for i in await stock.list_items(conn, STORE)}
    assert items == {"EARLY": 0, "LATE": 45}


@pytest.mark.anyio
async def test_short_stock_changes_nothing(conn):
    pid = await _stock_dolo(conn)
    with pytest.raises(ApiError) as error:
        async with conn.transaction():
            await stock.issue_fefo(conn, STORE, pid, 500)
    assert error.value.code == "INSUFFICIENT_STOCK"
    assert sum(i["quantity"] for i in await stock.list_items(conn, STORE)) == 70


@pytest.mark.anyio
async def test_every_change_is_in_the_ledger_and_balances_match(conn):
    pid = await _stock_dolo(conn)
    early = next(i for i in await stock.list_items(conn, STORE) if i["batch_number"] == "EARLY")
    await stock.issue_from_batch(conn, STORE, early["id"], 5, movement_type=stock.SALES_OUT)
    await stock.set_batch_quantity(conn, STORE, early["id"], 12, reason="Counted")
    ledger_total = await conn.fetchval(
        "SELECT SUM(quantity) FROM stock_transactions WHERE store_id = $1 AND product_id = $2", STORE, pid
    )
    batch_total = await conn.fetchval(
        "SELECT SUM(current_quantity) FROM batches WHERE store_id = $1 AND product_id = $2", STORE, pid
    )
    balance_total = await conn.fetchval(
        "SELECT SUM(current_quantity) FROM stock_balances WHERE store_id = $1 AND product_id = $2", STORE, pid
    )
    assert float(ledger_total) == float(batch_total) == float(balance_total) == 62


@pytest.mark.anyio
async def test_repeated_posting_with_same_key_counts_once(conn):
    pid = await stock.ensure_product(conn, STORE, name="Azee 500")
    for _ in range(2):
        await stock.receive(
            conn,
            STORE,
            product_id=pid,
            batch_number="AZ1",
            expiry_date=date.today() + timedelta(days=200),
            quantity=10,
            idempotency_key="INVOICE-1:AZ1",
        )
    assert [i["quantity"] for i in await stock.list_items(conn, STORE)] == [10]


@pytest.mark.anyio
async def test_expired_batch_cannot_be_sold_but_shows_in_summary(conn):
    pid = await stock.ensure_product(conn, STORE, name="Old syrup", reorder_level=2)
    batch = await stock.receive(
        conn, STORE, product_id=pid, batch_number="X1", expiry_date=date.today() - timedelta(days=3), quantity=4
    )
    with pytest.raises(ApiError) as error:
        await stock.issue_from_batch(conn, STORE, batch["id"], 1)
    assert error.value.code == "BATCH_EXPIRED"
    summary = await stock.summary(conn, STORE)
    assert summary["totalItems"] == 1 and summary["expiring30"] == 1


@pytest.mark.anyio
async def test_disposed_batch_leaves_the_expiry_and_low_stock_counts(conn):
    pid = await stock.ensure_product(conn, STORE, name="Old syrup", reorder_level=2)
    expired = await stock.receive(
        conn, STORE, product_id=pid, batch_number="X1", expiry_date=date.today() - timedelta(days=3), quantity=4
    )
    await stock.receive(
        conn, STORE, product_id=pid, batch_number="X2", expiry_date=date.today() + timedelta(days=300), quantity=20
    )
    before = await stock.summary(conn, STORE)
    assert before["expiring30"] == 1 and before["lowStock"] == 0
    # Disposed: the expired batch is emptied, as the Dispose batch screen does.
    await stock.issue_from_batch(
        conn, STORE, expired["id"], 4, movement_type=stock.ADJUST_SUBTRACT, allow_expired=True
    )
    after = await stock.summary(conn, STORE)
    assert after["expiring30"] == 0 and after["expiring90"] == 0
    # The medicine still has 20 fresh units above its reorder level of 2.
    assert after["lowStock"] == 0
