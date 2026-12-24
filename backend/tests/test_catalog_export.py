"""Master catalogue download: follows the screen's category and search."""

import csv
import io

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.common.deps import get_current_user, get_db
from app.core.errors import install_error_handlers
from app.modules.catalog import router as module

ITEMS = [
    {"name": f"Dolo {i}", "category": "Tablets", "barcode": None, "defaultPrice": 30.5,
     "manufacturer": "Micro Labs", "composition": "Paracetamol", "dosageForm": "Tablet"}
    for i in range(450)
]


@pytest.fixture
def client(monkeypatch):
    calls = []

    async def seeded(db):
        return None

    async def count_items(db, *, category=None, search=None, include_inactive=False):
        calls.append(("count", category, search))
        return len(ITEMS)

    async def list_items(db, *, category=None, search=None, limit=50, offset=0, **_):
        calls.append(("list", category, search, limit, offset))
        return ITEMS[offset:offset + limit]

    monkeypatch.setattr(module.service, "ensure_seeded", seeded)
    monkeypatch.setattr(module.service, "count_items", count_items)
    monkeypatch.setattr(module.service, "list_items", list_items)
    app = FastAPI()
    install_error_handlers(app)
    app.include_router(module.router)
    app.dependency_overrides[get_current_user] = lambda: {"sub": "u1", "role": "SHOP_OWNER"}
    app.dependency_overrides[get_db] = lambda: object()
    with TestClient(app) as c:
        c.calls = calls
        yield c


def _rows(res):
    assert res.content.startswith("\ufeff".encode())  # Excel reads it as UTF-8
    return list(csv.reader(io.StringIO(res.content.decode("utf-8-sig"))))


def test_export_follows_category_and_search_and_pages_past_200(client):
    res = client.get("/catalog/export", params={"category": "Tablets", "search": "dolo"})
    assert res.status_code == 200
    assert res.headers["x-total-count"] == "450"
    assert "X-Total-Count" in res.headers["access-control-expose-headers"]
    rows = _rows(res)
    assert rows[0][0] == "Name" and len(rows) == 451  # header + every match
    assert rows[1][:2] == ["Dolo 0", "Tablets"]
    assert all(call[1:3] == ("Tablets", "dolo") for call in client.calls)


def test_export_stops_at_the_limit_and_reports_the_full_count(client, monkeypatch):
    monkeypatch.setattr(module, "EXPORT_MAX_ROWS", 300)
    res = client.get("/catalog/export")
    assert res.headers["x-total-count"] == "450"
    assert len(_rows(res)) == 301
