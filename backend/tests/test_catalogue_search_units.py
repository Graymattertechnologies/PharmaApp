"""Unit and integration tests for Module 3: Medicine Catalogue, Search and Units."""

import pytest
from fastapi.testclient import TestClient

from app.common.exceptions import DatabaseNotConfiguredException
from app.main import app
from app.modules.catalogue_search_units.service import (
    CatalogueService,
    ConversionError,
    loose_unit_price,
    packs_to_units,
    units_to_packs,
)
from tests.fakes.fake_mongo import FakeMongoDatabase

fake_db = FakeMongoDatabase()


@pytest.fixture(autouse=True)
def reset_catalogue_store():
    fake_db.clear_all()
    app.state.db = fake_db
    yield
    fake_db.clear_all()
    app.state.db = None


client = TestClient(app)


def test_unit_conversion_math_functions() -> None:
    # 2 strips of 15 tablets = 30 tablets
    assert packs_to_units(2, 15) == 30

    # 293 tablets with factor 15 = 19 strips and 8 loose tablets
    packs, loose = units_to_packs(293, 15)
    assert packs == 19
    assert loose == 8

    # Loose unit price: Rs 45.00 / 15 = 3.00
    price = loose_unit_price(45.00, 15)
    assert float(price) == 3.00

    with pytest.raises(ConversionError):
        packs_to_units(-1, 10)

    with pytest.raises(ConversionError):
        units_to_packs(10, 0)


def test_catalogue_service_fails_when_db_is_none() -> None:
    svc = CatalogueService(db=None)
    with pytest.raises(DatabaseNotConfiguredException):
        _ = svc.repo.collection


def test_catalogue_create_search_and_deactivate() -> None:
    # 1. Create a medicine via API
    payload = {
        "catalogue_scope": "shared",
        "brand_name": "Pan 40",
        "generic_name": "Pantoprazole",
        "strength_value": 40.0,
        "strength_unit": "mg",
        "form": "tablet",
        "category": "medicine",
        "base_unit": "tablet",
        "manufacturer": "Alkem",
        "unit_conversions": [{"pack_unit": "strip", "factor": 10}],
    }

    res = client.post("/api/v1/products", json=payload)
    assert res.status_code == 201
    created = res.json()
    assert "id" in created
    med_id = created["id"]

    # 2. Duplicate medicine check (Conflict 409)
    res_dup = client.post("/api/v1/products", json=payload)
    assert res_dup.status_code == 409
    assert res_dup.json()["code"] == "DUPLICATE_MEDICINE"

    # 3. Get medicine detail
    res_get = client.get(f"/api/v1/products/{med_id}")
    assert res_get.status_code == 200
    assert res_get.json()["brand_name"] == "Pan 40"
    assert res_get.json()["status"] == "active"

    # 4. Search medicine
    res_search = client.get("/api/v1/products/search?q=Pantoprazole")
    assert res_search.status_code == 200
    assert len(res_search.json()) == 1
    assert res_search.json()[0]["id"] == med_id

    # 5. Convert units endpoint
    convert_res = client.post(
        "/api/v1/products/convert",
        json={"quantity": 5, "factor": 10, "from_unit": "pack", "pack_price": 50.0},
    )
    assert convert_res.status_code == 200
    assert convert_res.json()["converted_quantity"] == 50
    assert convert_res.json()["loose_unit_price"] == 5.0

    # 6. Deactivate medicine
    res_deact = client.post(f"/api/v1/products/{med_id}/deactivate")
    assert res_deact.status_code == 200
    assert res_deact.json()["status"] == "inactive"

