"""Dispose batch: request a disposal, then approve it to take the stock off."""

import copy
from contextlib import asynccontextmanager

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.common.deps import get_current_user, get_db
from app.core.errors import install_error_handlers
from app.modules.expiry_low_stock_reconciliation import router as module

STORE = "store-1"
BASE = f"/stores/{STORE}/inventory/expiry/disposals"
OWNER = {"sub": "owner-1", "role": "SHOP_OWNER", "storeId": STORE}

ROWS = [
    {"batch_id": "BAT-EXP", "product_id": "P1", "product_name": "ORS Powder",
     "batch_number": "OR1120", "expiry_date": "2025-02-28", "days_left": -600,
     "status": "EXPIRED", "quantity_base": 12.0, "base_unit": "tablet", "pack_equivalent": None},
    {"batch_id": "BAT-OK", "product_id": "P2", "product_name": "Paracetamol",
     "batch_number": "PC1", "expiry_date": "2028-01-31", "days_left": 400,
     "status": "OK", "quantity_base": 50.0, "base_unit": "tablet", "pack_equivalent": None},
]


class FakeCollection:
    def __init__(self):
        self.docs = []

    async def find_one(self, query):
        for d in self.docs:
            if all(d.get(k) == v for k, v in query.items()):
                return copy.deepcopy(d)
        return None

    def find(self, query):
        async def _gen():
            for d in self.docs:
                if all(d.get(k) == v for k, v in query.items()):
                    yield copy.deepcopy(d)
        return _gen()

    async def insert_one(self, doc):
        self.docs.append(copy.deepcopy(doc))

    async def update_one(self, query, update):
        for d in self.docs:
            if all(d.get(k) == v for k, v in query.items()):
                d.update(update["$set"])


class FakeConn:
    @asynccontextmanager
    async def transaction(self):
        yield


class FakePool:
    @asynccontextmanager
    async def acquire(self):
        yield FakeConn()


class FakeDb:
    def __init__(self):
        self.disposals = FakeCollection()
        self.pool = FakePool()


@pytest.fixture
def setup(monkeypatch):
    db = FakeDb()
    posted = []

    async def fake_rows(_db, _store):
        return ROWS

    async def fake_resolve(_pool, _user, store_id):
        return store_id

    async def fake_issue(conn, store_id, batch_id, quantity, **kw):
        posted.append({"batch_id": batch_id, "quantity": quantity, **kw})
        return {"current_quantity": 12.0 - quantity, "transaction_id": "TX-1"}

    monkeypatch.setattr(module, "_expiry_rows", fake_rows)
    monkeypatch.setattr(module, "resolve_store_id", fake_resolve)
    monkeypatch.setattr(module.stock, "issue_from_batch", fake_issue)
    monkeypatch.setattr(module.stock, "pool_of", lambda d: d.pool)

    app = FastAPI()
    install_error_handlers(app)
    app.include_router(module.router)
    app.state.db = db
    user = {"value": OWNER}
    app.dependency_overrides[get_current_user] = lambda: user["value"]
    app.dependency_overrides[get_db] = lambda: object()
    return TestClient(app), db, posted, user


def _request(client, **overrides):
    body = {"batch_id": "BAT-EXP", "quantity_base": 12, "disposal_type": "DESTROYED",
            "note": "expired", **overrides}
    return client.post(BASE, json=body)


def test_request_saves_a_pending_disposal_without_touching_stock(setup):
    client, db, posted, _ = setup
    r = _request(client)
    assert r.status_code == 201
    body = r.json()
    assert body["status"] == "PENDING_APPROVAL" and body["transaction_id"] is None
    assert body["product_name"] == "ORS Powder" and body["quantity_base"] == 12
    assert len(db.disposals.docs) == 1
    assert posted == []


def test_approve_takes_the_stock_off_the_batch(setup):
    client, db, posted, _ = setup
    disposal_id = _request(client, quantity_base=5).json()["id"]
    r = client.post(f"{BASE}/{disposal_id}/approve")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "APPROVED"
    assert body["transaction_id"] == "TX-1" and body["new_balance_base"] == 7
    assert posted[0]["batch_id"] == "BAT-EXP" and posted[0]["quantity"] == 5
    assert posted[0]["movement_type"] == "ADJUSTMENT_SUBTRACT"
    assert posted[0]["allow_expired"] is True
    assert posted[0]["idempotency_key"] == f"DISPOSAL:{disposal_id}"


def test_return_to_supplier_is_a_return_out_movement(setup):
    client, _, posted, _ = setup
    disposal_id = _request(client, disposal_type="SUPPLIER_RETURN").json()["id"]
    client.post(f"{BASE}/{disposal_id}/approve")
    assert posted[0]["movement_type"] == "RETURN_OUT"


def test_approving_twice_posts_once(setup):
    client, _, posted, _ = setup
    disposal_id = _request(client).json()["id"]
    first = client.post(f"{BASE}/{disposal_id}/approve").json()
    second = client.post(f"{BASE}/{disposal_id}/approve").json()
    assert first == second and len(posted) == 1


@pytest.mark.parametrize(
    "overrides, code",
    [
        ({"batch_id": "NOPE"}, "BATCH_NOT_FOUND"),
        ({"batch_id": "BAT-OK"}, "BATCH_NOT_DISPOSABLE"),
        ({"quantity_base": 13}, "INSUFFICIENT_STOCK"),
        ({"disposal_type": "LOST"}, "INVALID_DISPOSAL_TYPE"),
    ],
)
def test_bad_requests_are_refused_with_a_clear_reason(setup, overrides, code):
    client, db, _, _ = setup
    r = _request(client, **overrides)
    assert r.status_code in (400, 404, 422)
    assert code in r.text
    assert db.disposals.docs == []


def test_only_the_owner_can_approve(setup):
    client, _, posted, user = setup
    disposal_id = _request(client).json()["id"]
    user["value"] = {"sub": "staff-1", "role": "STAFF", "storeId": STORE}
    r = client.post(f"{BASE}/{disposal_id}/approve")
    assert r.status_code == 403 and posted == []


def test_unknown_disposal_is_not_found(setup):
    client, _, _, _ = setup
    r = client.post(f"{BASE}/DSP-MISSING/approve")
    assert r.status_code == 404 and "DISPOSAL_NOT_FOUND" in r.text


def test_list_shows_pending_requests(setup):
    client, _, _, _ = setup
    _request(client)
    body = client.get(BASE, params={"status": "PENDING_APPROVAL"}).json()
    assert body["total"] == 1 and body["items"][0]["batch_number"] == "OR1120"
