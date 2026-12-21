"""Bill lines are matched to master-catalogue medicines for the owner to confirm."""

import re
from typing import Any

import pytest
from starlette.testclient import TestClient

import app.db.postgres as postgres
from app.main import app
from app.modules.purchase_invoice_scanning.catalogue_match import (
    clean_bill_name,
    match_bill_lines,
    rank_candidates,
)

BASE = "/api/v1/stores/store_01/purchase-invoices"

CATALOGUE = [
    {"id": "g1", "name": "Glycomet 850 Tablet", "manufacturer": "USV Ltd", "composition": "Metformin 850mg", "pack": "strip of 10 tablets"},
    {"id": "g2", "name": "Glycomet 850 SR Tablet", "manufacturer": "USV Ltd", "composition": "Metformin 850mg", "pack": "strip of 10 tablet sr"},
    {"id": "g3", "name": "Glycomet 500 SR Tablet", "manufacturer": "USV Ltd", "composition": "Metformin 500mg", "pack": ""},
    {"id": "d1", "name": "Dolo 650 Tablet", "manufacturer": "Micro Labs", "composition": "Paracetamol 650mg", "pack": ""},
    {"id": "d2", "name": "Dolo 500 Tablet", "manufacturer": "Micro Labs", "composition": "Paracetamol 500mg", "pack": ""},
    {"id": "p1", "name": "PAN 40 Tablet", "manufacturer": "Alkem", "composition": "Pantoprazole 40mg", "pack": ""},
    {"id": "p2", "name": "PAN 20 Tablet", "manufacturer": "Alkem", "composition": "Pantoprazole 20mg", "pack": ""},
    {"id": "m1", "name": "Met XL 25 Tablet", "manufacturer": "", "composition": "", "pack": ""},
    {"id": "m2", "name": "MET XL O 20MG/25MG TABLET", "manufacturer": "", "composition": "", "pack": ""},
    {"id": "e1", "name": "Eterna 4mg Tablet MD", "manufacturer": "", "composition": "", "pack": ""},
]


class FakeCataloguePool:
    """Answers the UNION of ``lower(name) LIKE $n`` look-ups from CATALOGUE."""

    def __init__(self) -> None:
        self.queries = 0

    async def fetch(self, query: str, *patterns: str) -> list[dict[str, Any]]:
        self.queries += 1
        assert "catalog_items" in query
        rows = []
        for pattern in patterns:
            prefix = re.sub(r"\\(.)", r"\1", pattern[:-1])
            rows += [r for r in CATALOGUE if r["name"].lower().startswith(prefix)]
        return rows


def test_cleaning_drops_tax_code_and_pack_count_and_splits_units() -> None:
    assert clean_bill_name("GLYCOMET 850mgTab 58 30049099 US") == "GLYCOMET 850mg Tab 58 US"
    assert clean_bill_name("MET XL 25 TAB 20S") == "MET XL 25 TAB"
    assert clean_bill_name("AUGMENTIN 625 DUO TAB 10'S") == "AUGMENTIN 625 DUO TAB"


def test_plain_and_sr_of_the_same_strength_are_left_to_the_owner() -> None:
    result = rank_candidates("GLYCOMET 850mgTab 58 30049099 US", CATALOGUE)

    names = [s["name"] for s in result["suggestions"]]
    assert names[0] == "Glycomet 850 Tablet"
    assert "Glycomet 850 SR Tablet" in names
    assert result["autoSelect"] is False


def test_a_clear_winner_is_pre_selected() -> None:
    result = rank_candidates("DOLO 650 TAB", CATALOGUE)

    assert result["suggestions"][0]["name"] == "Dolo 650 Tablet"
    assert result["suggestions"][0]["manufacturer"] == "Micro Labs"
    assert result["autoSelect"] is True


def test_a_pack_count_is_not_read_as_a_strength() -> None:
    result = rank_candidates("MET XL 25 TAB 20S", CATALOGUE)

    assert result["suggestions"][0]["name"] == "Met XL 25 Tablet"


def test_a_short_brand_that_is_also_a_bill_word_still_matches() -> None:
    # PAN is ignored when reading a whole bill page (it is a tax id there).
    result = rank_candidates("Pan 40 tab", CATALOGUE)

    assert result["suggestions"][0]["name"] == "PAN 40 Tablet"
    assert result["autoSelect"] is True


def test_no_pre_selection_when_the_bill_does_not_show_the_strength() -> None:
    result = rank_candidates("ETERNA MD TAB (1+1)", CATALOGUE)

    assert result["suggestions"][0]["name"] == "Eterna 4mg Tablet MD"
    assert result["autoSelect"] is False


def test_unknown_and_empty_lines_get_no_suggestions() -> None:
    assert rank_candidates("MACVERT 24 (5+1)", CATALOGUE)["suggestions"] == []
    assert rank_candidates("", CATALOGUE)["suggestions"] == []


@pytest.mark.anyio
async def test_all_lines_are_looked_up_in_one_query_and_keep_their_order() -> None:
    pool = FakeCataloguePool()

    results = await match_bill_lines(pool, ["DOLO 650 TAB", "UNKNOWN THING", "Pan 40 tab"])

    assert pool.queries == 1
    assert [r["input"] for r in results] == ["DOLO 650 TAB", "UNKNOWN THING", "Pan 40 tab"]
    assert results[0]["suggestions"][0]["name"] == "Dolo 650 Tablet"
    assert results[1]["suggestions"] == []
    assert results[2]["suggestions"][0]["name"] == "PAN 40 Tablet"


@pytest.mark.anyio
async def test_a_catalogue_failure_leaves_the_bill_text_alone() -> None:
    class Broken:
        async def fetch(self, *args: Any) -> list:
            raise RuntimeError("database down")

    results = await match_bill_lines(Broken(), ["DOLO 650 TAB"])

    assert results == [{"input": "DOLO 650 TAB", "cleaned": "DOLO 650 TAB", "autoSelect": False, "suggestions": []}]


@pytest.fixture
def client(monkeypatch):
    pool = FakeCataloguePool()

    async def fake_connection(db: Any = None) -> FakeCataloguePool:
        return pool

    monkeypatch.setattr(postgres, "get_pg_connection", fake_connection)
    return TestClient(app)


def test_the_endpoint_returns_a_match_for_each_name(client) -> None:
    res = client.post(f"{BASE}/catalogue-matches", json={"names": ["GLYCOMET 850mgTab 58 30049099 US", "DOLO 650 TAB"]})

    assert res.status_code == 200, res.text
    matches = res.json()["matches"]
    assert [m["autoSelect"] for m in matches] == [False, True]
    assert matches[0]["suggestions"][0]["name"] == "Glycomet 850 Tablet"


@pytest.mark.parametrize("body", [{}, {"names": "DOLO"}, {"names": ["x"] * 101}])
def test_the_endpoint_rejects_a_bad_body(client, body) -> None:
    res = client.post(f"{BASE}/catalogue-matches", json=body)

    assert res.status_code == 422
