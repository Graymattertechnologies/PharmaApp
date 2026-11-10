from __future__ import annotations

import asyncio

from app.main import app
from app.modules.customers_refills_prescriptions.dependencies import ApiError, get_udhaar_service

BASE = "/api/v1/stores/s1/customers"

# Exactly what the Flutter Add-customer form sends (see add_customer_screen.dart
# and main.dart) including the development headers the client attaches.
FLUTTER_HEADERS = {
    "Content-Type": "application/json",
    "X-User-Id": "dev-user",
    "X-Store-Id": "s1",
    "X-Store-Role": "owner",
    "X-Store-Name": "Sri Sai Medicals",
}
FLUTTER_PAYLOAD = {
    "name": "Ramesh Babu",
    "honorific": True,
    "mobile": "9876543210",
    "whatsapp_same": True,
    "reminder_language": "te",
    "whatsapp_consent": True,
    "delivers_to_home": False,
    "opening_udhaar_balance": 0.0,
}


def _create(client, payload, key="key-1", role="owner"):
    return client.post(
        BASE,
        json=payload,
        headers={"Idempotency-Key": key, "X-Store-Role": role},
    )


def test_create_customer_with_mobile(client):
    response = _create(
        client,
        {
            "name": "Ramesh Babu",
            "honorific": True,
            "mobile": "9876543210",
            "whatsapp_consent": True,
            "reminder_language": "te",
            "opening_udhaar_balance": 100,
        },
    )
    assert response.status_code == 201
    body = response.json()
    assert body["name"] == "Ramesh Babu"
    assert body["mobile_masked"] == "98\u2022\u2022\u2022 \u2022\u2022210"
    assert body["mobile"] == "9876543210"
    assert body["whatsapp_consent"] is True
    assert body["outstanding_balance"] == 100.0


def test_opening_balance_goes_through_udhaar_ledger(client, udhaar):
    _create(client, {"name": "Ramesh Babu", "mobile": "9876543210", "opening_udhaar_balance": 250})
    assert len(udhaar.opening_calls) == 1
    assert udhaar.opening_calls[0]["amount"] == 250


def test_name_only_customer_has_reminders_off(client):
    response = _create(client, {"name": "Lakshmi Devi", "whatsapp_consent": True})
    assert response.status_code == 201
    body = response.json()
    assert body["mobile_masked"] is None
    assert body["whatsapp_consent"] is False
    assert body["whatsapp_same"] is False


def test_invalid_mobile_returns_422(client):
    response = _create(client, {"name": "Bad Number", "mobile": "12345"})
    assert response.status_code == 422
    assert response.json()["detail"]


def test_duplicate_mobile_returns_409_with_existing_name(client):
    _create(client, {"name": "Ramesh Babu", "mobile": "9876543210"}, key="first")
    response = _create(client, {"name": "Someone Else", "mobile": "9876543210"}, key="second")
    assert response.status_code == 409
    body = response.json()
    assert body["code"] == "DUPLICATE_MOBILE"
    assert "Ramesh Babu" in body["detail"]


def test_missing_idempotency_key_returns_400(client):
    response = client.post(BASE, json={"name": "No Key"})
    assert response.status_code == 400
    assert response.json()["code"] == "IDEMPOTENCY_KEY_REQUIRED"


def test_idempotent_create_returns_same_customer(client):
    payload = {"name": "Ramesh Babu", "mobile": "9876543210"}
    first = _create(client, payload, key="same")
    second = _create(client, payload, key="same")
    assert first.status_code == 201
    assert second.status_code == 201
    assert first.json()["id"] == second.json()["id"]
    listing = client.get(BASE).json()
    assert listing["counts"]["all"] == 1


def test_store_isolation(client):
    created = _create(client, {"name": "Ramesh Babu", "mobile": "9876543210"}).json()
    other = client.get(f"/api/v1/stores/s2/customers/{created['id']}")
    assert other.status_code == 404
    assert other.json()["code"] == "CUSTOMER_NOT_FOUND"


def test_staff_cannot_create_but_can_read(client):
    write = _create(client, {"name": "Staff Attempt"}, role="staff")
    assert write.status_code == 403
    read = client.get(BASE, headers={"X-Store-Role": "staff"})
    assert read.status_code == 200


def test_list_search_and_counts(client):
    _create(client, {"name": "Ramesh Babu", "mobile": "9876543210", "opening_udhaar_balance": 40}, key="a")
    _create(client, {"name": "Lakshmi Devi", "mobile": "9876500000"}, key="b")
    _create(client, {"name": "Venkata Rao"}, key="c")

    all_list = client.get(BASE).json()
    assert all_list["counts"]["all"] == 3
    assert all_list["counts"]["owes"] == 1

    search = client.get(BASE, params={"search": "lakshmi"}).json()
    assert search["counts"]["all"] == 1
    assert search["items"][0]["name"] == "Lakshmi Devi"

    owes = client.get(BASE, params={"filter": "owes"}).json()
    assert len(owes["items"]) == 1
    assert owes["items"][0]["name"] == "Ramesh Babu"


def test_flutter_form_payload_is_saved(client, repo):
    response = client.post(
        BASE,
        json=FLUTTER_PAYLOAD,
        headers={**FLUTTER_HEADERS, "Idempotency-Key": "flutter-form-1"},
    )
    assert response.status_code == 201
    body = response.json()
    assert body["name"] == "Ramesh Babu"
    assert body["mobile_masked"] == "98\u2022\u2022\u2022 \u2022\u2022210"
    assert body["outstanding_balance"] == 0.0

    stored = asyncio.run(repo.find_customer_by_mobile("s1", "9876543210"))
    assert stored is not None
    assert stored["store_id"] == "s1"
    assert stored["mobile"] == "9876543210"
    assert stored["opening_udhaar_balance"] == 0.0

    listing = client.get(BASE).json()
    assert listing["counts"]["all"] == 1
    assert listing["items"][0]["name"] == "Ramesh Babu"


def test_same_idempotency_key_does_not_create_second_record(client, repo):
    headers = {**FLUTTER_HEADERS, "Idempotency-Key": "flutter-form-dup"}
    first = client.post(BASE, json=FLUTTER_PAYLOAD, headers=headers)
    second = client.post(BASE, json=FLUTTER_PAYLOAD, headers=headers)
    assert first.status_code == 201
    assert second.status_code == 201
    assert first.json()["id"] == second.json()["id"]
    assert len(asyncio.run(repo.list_customers("s1"))) == 1


def test_opening_balance_failure_does_not_persist_customer(client, repo):
    class FailingUdhaar:
        async def create_opening_balance(self, **kwargs):
            raise ApiError(
                503,
                "Udhaar module is not available; cannot record an opening balance",
                "UDHAAR_UNAVAILABLE",
            )

        async def get_outstanding_balance(self, store_id, customer_id):
            return 0.0

    app.dependency_overrides[get_udhaar_service] = lambda: FailingUdhaar()
    response = client.post(
        BASE,
        json={**FLUTTER_PAYLOAD, "opening_udhaar_balance": 250.0},
        headers={**FLUTTER_HEADERS, "Idempotency-Key": "flutter-form-udhaar"},
    )
    assert response.status_code == 503
    assert response.json()["code"] == "UDHAAR_UNAVAILABLE"
    assert asyncio.run(repo.list_customers("s1")) == []
