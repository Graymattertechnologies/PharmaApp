from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

from app.modules.customers_refills_prescriptions import domain

BASE = "/api/v1/stores/s1"


def _today() -> date:
    return datetime.now(timezone.utc).date()


def _make_customer(client, key="cust-1", mobile="9876543210") -> str:
    response = client.post(
        f"{BASE}/customers",
        json={"name": "Ramesh Babu", "mobile": mobile, "whatsapp_consent": True},
        headers={"Idempotency-Key": key},
    )
    assert response.status_code == 201
    return response.json()["id"]


def _make_refill(client, customer_id, first_due, repeat_days=30, key="refill-1", medicine="m-telma"):
    return client.post(
        f"{BASE}/customers/{customer_id}/refills",
        json={
            "medicine_id": medicine,
            "quantity": 1,
            "repeat_days": repeat_days,
            "first_due_date": first_due.isoformat(),
            "remind_offset": 3,
        },
        headers={"Idempotency-Key": key},
    )


def test_next_due_math_across_month_end():
    assert domain.advance_due(date(2026, 1, 31), 30) == date(2026, 3, 2)
    assert domain.add_months_clamped(date(2026, 1, 31), 1) == date(2026, 2, 28)
    assert domain.add_months_clamped(date(2024, 2, 29), 12) == date(2025, 2, 28)


def test_create_refill_snapshots_medicine(client):
    customer_id = _make_customer(client)
    response = _make_refill(client, customer_id, _today())
    assert response.status_code == 201
    body = response.json()
    assert body["medicine_name"] == "Telma 40"
    assert body["unit"] == "strip"
    assert body["next_due_date"] == body["first_due_date"]
    assert body["status"] == "active"
    assert body["reminder_send_count"] == 0


def test_get_refill_returns_store_scoped_refill_even_after_delivery(client):
    customer_id = _make_customer(client)
    refill = _make_refill(client, customer_id, _today()).json()
    delivered = client.post(
        f"{BASE}/refills/{refill['id']}/delivered", headers={"Idempotency-Key": "lookup-delivered"}
    )
    assert delivered.status_code == 200
    fetched = client.get(f"{BASE}/refills/{refill['id']}")
    assert fetched.status_code == 200
    assert fetched.json()["id"] == refill["id"]
    assert fetched.json()["status"] == "delivered"
    missing = client.get(f"{BASE}/refills/unknown-refill")
    assert missing.status_code == 404


def test_unknown_medicine_returns_404(client):
    customer_id = _make_customer(client)
    response = _make_refill(client, customer_id, _today(), medicine="missing")
    assert response.status_code == 404
    assert response.json()["code"] == "MEDICINE_NOT_FOUND"


def test_delivered_advances_due_and_is_idempotent(client):
    customer_id = _make_customer(client)
    first_due = _today()
    refill = _make_refill(client, customer_id, first_due, repeat_days=30).json()

    first = client.post(
        f"{BASE}/refills/{refill['id']}/delivered", headers={"Idempotency-Key": "d-1"}
    )
    assert first.status_code == 200
    advanced = first.json()
    assert advanced["status"] == "delivered"
    assert advanced["delivery_count"] == 1
    next_due = _today() + timedelta(days=30)
    assert advanced["next_due_date"] == first_due.isoformat()

    repeat = client.post(
        f"{BASE}/refills/{refill['id']}/delivered", headers={"Idempotency-Key": "d-1"}
    )
    assert repeat.status_code == 200
    assert repeat.json()["next_due_date"] == advanced["next_due_date"]
    assert repeat.json()["delivery_count"] == 1
    cycles = client.get(f"{BASE}/customers/{customer_id}/refills").json()
    active = [item for item in cycles if item["status"] == "active"]
    assert len(active) == 1
    assert active[0]["next_due_date"] == next_due.isoformat()


def test_delivered_resets_reminder_schedule(client):
    customer_id = _make_customer(client)
    refill = _make_refill(client, customer_id, _today()).json()
    client.post(
        f"{BASE}/refills/{refill['id']}/reminders/send-now", headers={"Idempotency-Key": "s-1"}
    )
    delivered = client.post(
        f"{BASE}/refills/{refill['id']}/delivered", headers={"Idempotency-Key": "d-2"}
    ).json()
    assert delivered["status"] == "delivered"
    cycles = client.get(f"{BASE}/customers/{customer_id}/refills").json()
    active = [item for item in cycles if item["status"] == "active"]
    assert len(active) == 1
    assert active[0]["reminder_send_count"] == 0
    assert active[0]["reminder_last_sent_at"] is None


def test_due_buckets(client):
    customer_id = _make_customer(client)
    _make_refill(client, customer_id, _today(), key="today")
    _make_refill(client, customer_id, _today() - timedelta(days=5), key="late")
    _make_refill(client, customer_id, _today() + timedelta(days=3), key="week")

    due = client.get(f"{BASE}/refills/due", params={"bucket": "due"}).json()
    # The third refill is due for a reminder today because its offset is 3 days.
    assert len(due) == 3
    late = client.get(f"{BASE}/refills/due", params={"bucket": "late"}).json()
    assert len(late) == 1
    assert late[0]["due_status"] == "late"
    week = client.get(f"{BASE}/refills/due", params={"bucket": "this_week"}).json()
    assert len(week) == 1
    assert week[0]["due_status"] == "this_week"


def test_delivered_bucket_lists_delivered(client):
    customer_id = _make_customer(client)
    refill = _make_refill(client, customer_id, _today()).json()
    client.post(f"{BASE}/refills/{refill['id']}/delivered", headers={"Idempotency-Key": "d-9"})
    delivered = client.get(f"{BASE}/refills/due", params={"bucket": "delivered"}).json()
    assert len(delivered) == 1
    assert delivered[0]["id"] == refill["id"]


def test_stop_refill_is_idempotent_and_excluded_from_due(client):
    customer_id = _make_customer(client)
    refill = _make_refill(client, customer_id, _today()).json()
    path = f"{BASE}/refills/{refill['id']}/stop"
    first = client.post(path, headers={"Idempotency-Key": "stop-1"})
    second = client.post(path, headers={"Idempotency-Key": "stop-1"})
    assert first.status_code == 200
    assert first.json()["status"] == "stopped"
    assert second.json() == first.json()
    due = client.get(f"{BASE}/refills/due", params={"bucket": "due"}).json()
    assert all(item["id"] != refill["id"] for item in due)


def test_invalid_remind_offset_returns_422(client):
    customer_id = _make_customer(client)
    response = client.post(
        f"{BASE}/customers/{customer_id}/refills",
        json={
            "medicine_id": "m-telma",
            "quantity": 1,
            "repeat_days": 30,
            "first_due_date": _today().isoformat(),
            "remind_offset": 7,
        },
        headers={"Idempotency-Key": "bad-offset"},
    )
    assert response.status_code == 422
    assert response.json()["code"] == "INVALID_REMIND_OFFSET"
