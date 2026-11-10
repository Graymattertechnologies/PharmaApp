from __future__ import annotations

from datetime import date, datetime, timezone

BASE = "/api/v1/stores/s1/customers"


def _today() -> date:
    return datetime.now(timezone.utc).date()


def _make_customer(client, mobile="9876543210", key="cust-archive") -> str:
    response = client.post(
        BASE,
        json={"name": "Ramesh Babu", "mobile": mobile},
        headers={"Idempotency-Key": key, "X-Store-Role": "owner"},
    )
    assert response.status_code == 201
    return response.json()["id"]


def _make_refill(client, customer_id, key="refill-archive") -> dict:
    response = client.post(
        f"{BASE}/{customer_id}/refills",
        json={
            "medicine_id": "m-telma",
            "quantity": 1,
            "repeat_days": 30,
            "first_due_date": _today().isoformat(),
            "remind_offset": 0,
        },
        headers={"Idempotency-Key": key, "X-Store-Role": "owner"},
    )
    assert response.status_code == 201
    return response.json()


def test_archive_hides_customer_from_list_but_keeps_record(client):
    customer_id = _make_customer(client)

    archived = client.post(f"{BASE}/{customer_id}/archive", headers={"X-Store-Role": "owner"})
    assert archived.status_code == 200
    assert archived.json()["archived"] is True

    listing = client.get(BASE).json()
    assert listing["counts"]["all"] == 0
    assert listing["items"] == []

    # The record itself still resolves so it can be shown/restored.
    fetched = client.get(f"{BASE}/{customer_id}")
    assert fetched.status_code == 200
    assert fetched.json()["archived"] is True


def test_archive_stops_active_refills(client):
    customer_id = _make_customer(client)
    refill = _make_refill(client, customer_id)
    assert refill["status"] == "active"

    client.post(f"{BASE}/{customer_id}/archive", headers={"X-Store-Role": "owner"})

    refills = client.get(f"{BASE}/{customer_id}/refills").json()
    assert len(refills) == 1
    assert refills[0]["status"] == "stopped"


def test_archive_is_idempotent(client):
    customer_id = _make_customer(client)
    first = client.post(f"{BASE}/{customer_id}/archive", headers={"X-Store-Role": "owner"})
    second = client.post(f"{BASE}/{customer_id}/archive", headers={"X-Store-Role": "owner"})
    assert first.status_code == 200
    assert second.status_code == 200
    assert second.json()["archived"] is True
    assert client.get(BASE).json()["counts"]["all"] == 0


def test_restore_brings_customer_back(client):
    customer_id = _make_customer(client)
    client.post(f"{BASE}/{customer_id}/archive", headers={"X-Store-Role": "owner"})

    restored = client.post(f"{BASE}/{customer_id}/restore", headers={"X-Store-Role": "owner"})
    assert restored.status_code == 200
    assert restored.json()["archived"] is False
    assert client.get(BASE).json()["counts"]["all"] == 1


def test_archive_unknown_customer_returns_404(client):
    response = client.post(f"{BASE}/does-not-exist/archive", headers={"X-Store-Role": "owner"})
    assert response.status_code == 404
    assert response.json()["code"] == "CUSTOMER_NOT_FOUND"


def test_archive_requires_write_role(client):
    customer_id = _make_customer(client)
    response = client.post(f"{BASE}/{customer_id}/archive", headers={"X-Store-Role": "staff"})
    assert response.status_code == 403
    assert client.get(BASE).json()["counts"]["all"] == 1


def test_archive_is_store_scoped(client):
    customer_id = _make_customer(client)
    response = client.post(
        f"/api/v1/stores/s2/customers/{customer_id}/archive", headers={"X-Store-Role": "owner"}
    )
    assert response.status_code == 404
    assert client.get(BASE).json()["counts"]["all"] == 1
