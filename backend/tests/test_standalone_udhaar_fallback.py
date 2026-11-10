from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.modules.customers_refills_prescriptions.dependencies import (
    get_repository,
    get_store_profile,
)
from app.modules.customers_refills_prescriptions.interfaces import StoreProfile
from app.modules.customers_refills_prescriptions.repository import InMemoryRepository

BASE = "/api/v1/stores/s1/customers"


@pytest.fixture()
def standalone_client():
    """Real app wiring minus the cross-module services (no udhaar override)."""

    repo = InMemoryRepository()
    app.dependency_overrides[get_repository] = lambda: repo
    app.dependency_overrides[get_store_profile] = lambda: StoreProfile("s1", "Standalone")
    with TestClient(app) as test_client:
        # Exercise the standalone Mongo-era fallback without routing requests to
        # the developer's live PostgreSQL database.
        app.state.database_backend = "mongodb"
        yield test_client
    app.dependency_overrides.clear()


def test_create_and_list_without_udhaar_module(standalone_client):
    created = standalone_client.post(
        BASE,
        json={"name": "Ramesh Babu", "mobile": "9876543210"},
        headers={"Idempotency-Key": "standalone-1", "X-Store-Role": "owner"},
    )
    assert created.status_code == 201
    assert created.json()["outstanding_balance"] == 0.0

    listing = standalone_client.get(BASE)
    assert listing.status_code == 200
    assert listing.json()["counts"]["all"] == 1


def test_opening_balance_still_requires_udhaar_module(standalone_client):
    response = standalone_client.post(
        BASE,
        json={"name": "Has Balance", "opening_udhaar_balance": 50},
        headers={"Idempotency-Key": "standalone-2", "X-Store-Role": "owner"},
    )
    assert response.status_code == 503
    assert response.json()["code"] == "UDHAAR_UNAVAILABLE"
