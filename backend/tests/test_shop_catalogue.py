"""The Medicines catalogue as a view of the shop's single stock list.

Runs against the local PostgreSQL database with a throw-away shop id and
removes its rows afterwards. Skipped when the database is not reachable.
"""

from __future__ import annotations

import uuid
from datetime import date, timedelta

import pytest
from fastapi import HTTPException

from app.core.config import get_settings
from app.modules.catalogue_search_units.shop_catalogue import (
    DETAILS,
    ShopCatalogue,
    _shared_match,
    stock_name,
)
from app.modules.stock import core as stock

STORE = f"test-cat-{uuid.uuid4().hex[:8]}"
_DB_URL = get_settings().asyncpg_url
_TABLES = ("stock_transactions", "stock_balances", "batches", "inventory_thresholds", "stock_products")


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.fixture
async def shop():
    if not _DB_URL.strip():
        pytest.skip("DATABASE_URL is not configured")
    from app.db.postgres import create_postgres_database

    try:
        db = await create_postgres_database(_DB_URL)
    except Exception as exc:  # pragma: no cover - depends on the machine
        pytest.skip(f"PostgreSQL not reachable: {exc}")

    async def cleanup():
        for table in _TABLES:
            await db.pool.execute(f"DELETE FROM {table} WHERE store_id = $1", STORE)
        await db.pool.execute(
            "DELETE FROM app_documents WHERE collection = $1 AND payload->>'store_id' = $2", DETAILS, STORE
        )

    await cleanup()
    try:
        yield ShopCatalogue(db, STORE)
    finally:
        await cleanup()
        await db.close()


def test_stock_name_adds_strength_only_when_missing():
    assert stock_name("Dolo", 650, "mg") == "Dolo 650mg"
    assert stock_name("Dolo 650", 650.0, "mg") == "Dolo 650"
    assert stock_name("Betadine", 10, "%") == "Betadine 10%"
    assert stock_name("Cotton roll") == "Cotton roll"


def test_shared_details_match_by_name_and_strength():
    shared = [
        {"brand_name": "Crocin 500 Advance", "strength_value": 500.0, "status": "active", "generic_name": "Paracetamol"},
        {"brand_name": "Pan 40", "strength_value": 40.0, "status": "active"},
    ]
    assert _shared_match("Crocin Advance 500mg", shared)["generic_name"] == "Paracetamol"
    assert _shared_match("Pan 40mg", shared)["brand_name"] == "Pan 40"
    assert _shared_match("Pan 20mg", shared) is None


@pytest.mark.anyio
async def test_catalogue_shows_the_stock_list(shop):
    created = await shop.create({
        "brand_name": "Testolin",
        "strength_value": 250,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "generic_name": "Testamine",
        "unit_conversions": [{"pack_unit": "strip", "factor": 10}],
        "low_stock_threshold": 15,
    })
    pid = created["id"]
    assert created["brand_name"] == "Testolin 250mg"

    # A new medicine is in the stock list straight away, but not stocked yet.
    med = await shop.get(pid)
    assert med["stocked"] is False and med["current_stock"] == 0
    assert med["low_stock_threshold"] == 15
    assert med["generic_name"] == "Testamine"

    # Stock received anywhere shows in the catalogue; expired stock is not sellable.
    async with shop.pool.acquire() as conn:
        await stock.receive(conn, STORE, product_id=pid, batch_number="OK1",
                            expiry_date=date.today() + timedelta(days=200), quantity=12)
        await stock.receive(conn, STORE, product_id=pid, batch_number="OLD",
                            expiry_date=date.today() - timedelta(days=5), quantity=40)
    med = await shop.get(pid)
    assert med["stocked"] is True
    assert med["current_stock"] == 12
    assert med["current_stock"] <= med["low_stock_threshold"]  # low, like on Home
    assert {b["batch_number"] for b in med["batches"]} == {"OK1", "OLD"}

    # The same name cannot be added twice.
    with pytest.raises(HTTPException) as dup:
        await shop.create({"brand_name": "Testolin 250mg", "form": "tablet", "category": "medicine", "base_unit": "tablet"})
    assert dup.value.status_code == 409

    # Renaming and a new reorder level reach the stock list.
    med = await shop.update(pid, {"brand_name": "Testolin Forte", "low_stock_threshold": 5})
    assert med["brand_name"] == "Testolin Forte 250mg"
    assert med["generic_name"] == "Testamine"
    async with shop.pool.acquire() as conn:
        items = await stock.list_items(conn, STORE)
    assert {i["medicine_name"] for i in items} == {"Testolin Forte 250mg"}
    assert all(i["reorder_level"] == 5 for i in items)

    # Deactivating hides it from the stock list; reactivating brings it back.
    assert (await shop.set_active(pid, False))["status"] == "inactive"
    async with shop.pool.acquire() as conn:
        assert await stock.list_items(conn, STORE) == []
    assert [m["id"] for m in await shop.list(status="active")] == []
    assert (await shop.set_active(pid, True))["status"] == "active"
    assert [m["id"] for m in await shop.list()] == [pid]


@pytest.mark.anyio
async def test_a_syrup_is_counted_in_bottles(shop):
    created = await shop.create({
        "brand_name": "Coughex Syrup 100ml",
        "form": "syrup",
        "category": "medicine",
        "base_unit": "bottle",
        "unit_conversions": [{"pack_unit": "bottle", "factor": 1}],
    })
    pid = created["id"]
    med = await shop.get(pid)
    assert med["form"] == "syrup" and med["base_unit"] == "bottle"

    # Stock received with the old "TABLET" default still lands in bottles.
    async with shop.pool.acquire() as conn:
        batch = await stock.receive(conn, STORE, product_id=pid, batch_number="SY1",
                                    expiry_date=date.today() + timedelta(days=300), quantity=6)
    assert batch["base_unit"] == "BOTTLE"

    # Changing the unit moves the batches with it.
    await shop.update(pid, {"base_unit": "ml"})
    async with shop.pool.acquire() as conn:
        unit = await conn.fetchval("SELECT base_unit FROM batches WHERE store_id = $1 AND product_id = $2", STORE, pid)
    assert unit == "ML"


def test_form_follows_the_stock_unit_when_none_saved():
    from app.modules.catalogue_search_units.shop_catalogue import form_for_unit

    assert form_for_unit("BOTTLE") == "syrup"
    assert form_for_unit("tube") == "cream_gel"
    assert form_for_unit("SACHET") == "powder"
    assert form_for_unit("TABLET") == "tablet"
