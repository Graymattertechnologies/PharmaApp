from __future__ import annotations

import asyncio

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.modules.catalogue_search_units.service import SEED_MEDICINES, SeedCatalogueService
from app.modules.customers_refills_prescriptions.dependencies import (
    get_repository,
    get_store_profile,
)
from app.modules.customers_refills_prescriptions.interfaces import StoreProfile
from app.modules.customers_refills_prescriptions.repository import InMemoryRepository

BASE = "/api/v1/stores/s1"

# The exact medicines offered by frontend/lib/screens/setup_refill_screen.dart.
FRONTEND_MEDICINES = {
    "m-telma": "Telma 40",
    "m-metformin": "Metformin 500",
    "m-glycomet": "Glycomet GP 2",
    "m-amlodipine": "Amlodipine 5",
    "m-thyronorm": "Thyronorm 50",
    "m-ecosprin": "Ecosprin 75",
    "m-atorva": "Atorva 10",
    "m-rosuvas": "Rosuvas 10",
    "m-dolo": "Dolo 650",
    "m-pantop": "Pantop 40",
}


def test_seed_catalogue_resolves_every_frontend_medicine():
    catalogue = SeedCatalogueService()
    for medicine_id, expected_name in FRONTEND_MEDICINES.items():
        medicine = asyncio.run(catalogue.get_medicine("s1", medicine_id))
        assert medicine is not None, medicine_id
        assert medicine.name == expected_name
        assert medicine.unit == "strip"


def test_seed_catalogue_returns_none_for_unknown_medicine():
    catalogue = SeedCatalogueService()
    assert asyncio.run(catalogue.get_medicine("s1", "does-not-exist")) is None


def test_seed_catalogue_search_filters_by_name():
    catalogue = SeedCatalogueService()
    results = asyncio.run(catalogue.search_medicines("s1", "telma"))
    assert [m.medicine_id for m in results] == ["m-telma"]


def test_seed_ids_are_unique():
    ids = [m.medicine_id for m in SEED_MEDICINES]
    assert len(ids) == len(set(ids))


@pytest.fixture()
def standalone_client():
    """Real app wiring minus the cross-module services (no catalogue override)."""

    repo = InMemoryRepository()
    app.dependency_overrides[get_repository] = lambda: repo
    app.dependency_overrides[get_store_profile] = lambda: StoreProfile("s1", "Standalone")
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()


def _create_customer(client, mobile="9876543210", key="cust") -> str:
    response = client.post(
        f"{BASE}/customers",
        json={"name": "Ramesh Babu", "mobile": mobile},
        headers={"Idempotency-Key": key, "X-Store-Role": "owner"},
    )
    assert response.status_code == 201
    return response.json()["id"]


def test_save_refill_works_without_module2_override(standalone_client):
    customer_id = _create_customer(standalone_client)

    response = standalone_client.post(
        f"{BASE}/customers/{customer_id}/refills",
        json={
            "medicine_id": "m-telma",
            "quantity": 1,
            "unit": "strip",
            "repeat_days": 30,
            "first_due_date": "2026-10-18",
            "remind_offset": 0,
        },
        headers={"Idempotency-Key": "refill-1", "X-Store-Role": "owner"},
    )

    assert response.status_code == 201
    body = response.json()
    assert body["medicine_name"] == "Telma 40"
    assert body["unit"] == "strip"
    assert body["status"] == "active"

    listed = standalone_client.get(f"{BASE}/customers/{customer_id}/refills")
    assert listed.status_code == 200
    assert [r["id"] for r in listed.json()] == [body["id"]]


def test_unknown_medicine_still_404s_with_seed_catalogue(standalone_client):
    customer_id = _create_customer(standalone_client, key="cust-2")

    response = standalone_client.post(
        f"{BASE}/customers/{customer_id}/refills",
        json={
            "medicine_id": "nope",
            "quantity": 1,
            "repeat_days": 30,
            "first_due_date": "2026-10-18",
        },
        headers={"Idempotency-Key": "refill-bad", "X-Store-Role": "owner"},
    )

    assert response.status_code == 404
    assert response.json()["code"] == "MEDICINE_NOT_FOUND"


def test_medicine_dropdown_reads_the_catalogue_endpoint(standalone_client):
    response = standalone_client.get(f"{BASE}/medicines")
    assert response.status_code == 200
    assert {item["medicine_id"]: item["name"] for item in response.json()} == FRONTEND_MEDICINES


def test_medicine_catalogue_search_endpoint_filters_by_name(standalone_client):
    response = standalone_client.get(f"{BASE}/medicines", params={"search": "pantop"})
    assert response.status_code == 200
    assert [item["medicine_id"] for item in response.json()] == ["m-pantop"]
