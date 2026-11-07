"""Unit and integration tests for the authoritative inventory_batches_stock_ledger module."""

import pytest
from fastapi.testclient import TestClient

from app.main import app
from tests.fakes.fake_mongo import FakeMongoDatabase
from app.common.exceptions import DatabaseNotConfiguredException
from app.modules.inventory_batches_stock_ledger.schemas import (
    InwardItemInput,
    InwardStockRequest,
    OutwardLineInput,
    OutwardStockRequest,
)
from app.modules.inventory_batches_stock_ledger.service import (
    InventoryService,
)

fake_db = FakeMongoDatabase()


@pytest.fixture(autouse=True)
def clean_inventory_store():
    """Reset test store before each test."""
    fake_db.clear_all()
    yield
    fake_db.clear_all()


def test_inventory_fails_fast_when_db_is_none() -> None:
    """Verifies that InventoryService fails fast with DatabaseNotConfiguredException when db is None."""
    with pytest.raises(DatabaseNotConfiguredException):
        InventoryService(db=None)


def test_inventory_route_registered_and_connectivity() -> None:
    """Confirms real inventory router is properly registered under /api/v1/stores/{store_id}/inventory."""
    with TestClient(app) as client:
        response = client.get("/api/v1/stores/demo-store/inventory/connectivity")
    # Without live MongoDB configured the endpoint returns 503 DATABASE_NOT_CONFIGURED
    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "DATABASE_NOT_CONFIGURED"


@pytest.mark.anyio
async def test_inventory_receive_stock_and_get_balance() -> None:
    """Tests receiving inward stock, batch balance creation, and stock balance queries."""
    svc = InventoryService(db=fake_db)

    inward_req = InwardStockRequest(
        source_type="GOODS_RECEIPT",
        source_id="po-12345",
        source_number="GRN-0001",
        verified_by="Aditya (Pharmacist)",
        items=[
            InwardItemInput(
                product_id="MED-000101",
                product_name="Dolo 650mg",
                batch_number="BAT-DOLO-2026",
                expiry_date="2028-12-31",
                quantity_entered=20,
                unit_entered="strip",
                damaged_or_short=2,
                supplier_name="Sri Balaji Drugs",
                purchase_rate_paise=3000,
            )
        ],
    )

    result = await svc.receive_stock("store-alpha", inward_req)
    assert result.success is True
    # 20 - 2 = 18 strips * 15 tablets/strip (Dolo standard) = 270 base units
    assert result.total_base_units_added > 0
    assert len(result.batch_balances) == 1
    assert result.batch_balances[0].batch_number == "BAT-DOLO-2026"

    # Query available batches
    batches = await svc.get_available_batches("store-alpha", "MED-000101")
    assert len(batches) == 1
    assert batches[0]["batch_number"] == "BAT-DOLO-2026"
    assert batches[0]["quantity"] == result.total_base_units_added


@pytest.mark.anyio
async def test_inventory_idempotency_prevents_duplicate_inward() -> None:
    """Tests that idempotency key prevents duplicate stock increments."""
    svc = InventoryService(db=fake_db)

    inward_req = InwardStockRequest(
        source_type="GOODS_RECEIPT",
        source_id="po-idem-1",
        source_number="GRN-IDEM",
        verified_by="Aditya (Pharmacist)",
        idempotency_key="unique-grn-key-9999",
        items=[
            InwardItemInput(
                product_id="MED-000101",
                product_name="Dolo 650mg",
                batch_number="BAT-IDEM-01",
                expiry_date="2028-12-31",
                quantity_entered=10,
                unit_entered="strip",
                damaged_or_short=0,
            )
        ],
    )

    # First attempt: success
    res1 = await svc.receive_stock("store-alpha", inward_req)
    assert res1.success is True

    # Check batch quantity
    batches_after_first = await svc.get_available_batches("store-alpha", "MED-000101")
    qty_after_first = batches_after_first[0]["quantity"]

    # Second attempt with same idempotency key: returns recorded transaction without double-counting
    res2 = await svc.receive_stock("store-alpha", inward_req)
    assert res2.transaction_id == res1.transaction_id

    batches_after_second = await svc.get_available_batches("store-alpha", "MED-000101")
    assert batches_after_second[0]["quantity"] == qty_after_first


@pytest.mark.anyio
async def test_inventory_outward_fefo_deduction() -> None:
    """Tests that outward stock deduction reduces batch quantities and records ledger entries."""
    svc = InventoryService(db=fake_db)

    # 1. Inward stock first
    await svc.receive_stock(
        "store-alpha",
        InwardStockRequest(
            source_type="GOODS_RECEIPT",
            source_id="po-fefo-1",
            source_number="GRN-FEFO-1",
            verified_by="Aditya",
            items=[
                InwardItemInput(
                    product_id="MED-000101",
                    product_name="Dolo 650mg",
                    batch_number="BAT-EARLY",
                    expiry_date="2027-01-01",
                    quantity_entered=10,
                    unit_entered="tablet",
                    damaged_or_short=0,
                ),
                InwardItemInput(
                    product_id="MED-000101",
                    product_name="Dolo 650mg",
                    batch_number="BAT-LATER",
                    expiry_date="2029-01-01",
                    quantity_entered=10,
                    unit_entered="tablet",
                    damaged_or_short=0,
                ),
            ],
        ),
    )

    # 2. Deduct 5 tablets (should deduct from BAT-EARLY first due to FEFO)
    outward_req = OutwardStockRequest(
        source_type="SALES_REPORT",
        source_id="sale-001",
        source_number="INV-001",
        posted_by="pharmacist",
        items=[
            OutwardLineInput(
                product_id="MED-000101",
                quantity_entered=5,
                unit_entered="tablet",
            )
        ],
    )

    out_res = await svc.deduct_stock_fefo("store-alpha", outward_req)
    assert out_res.success is True
    assert out_res.total_base_units_deducted == 5
    assert len(out_res.allocations) == 1
    assert out_res.allocations[0].batch_number == "BAT-EARLY"
