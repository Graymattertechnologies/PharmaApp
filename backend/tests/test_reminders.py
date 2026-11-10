from __future__ import annotations

from datetime import date, datetime, timedelta, timezone

BASE = "/api/v1/stores/s1"


def _make_customer(client, key="c1", mobile="9876543210", consent=True, language="te") -> str:
    response = client.post(
        f"{BASE}/customers",
        json={
            "name": "Ramesh Babu",
            "mobile": mobile,
            "whatsapp_consent": consent,
            "reminder_language": language,
        },
        headers={"Idempotency-Key": key},
    )
    assert response.status_code == 201
    return response.json()["id"]


def _make_refill(client, customer_id, key="r1") -> str:
    response = client.post(
        f"{BASE}/customers/{customer_id}/refills",
        json={
            "medicine_id": "m-telma",
            "quantity": 1,
            "repeat_days": 30,
            "first_due_date": date(2026, 11, 15).isoformat(),
            "remind_offset": 3,
        },
        headers={"Idempotency-Key": key},
    )
    assert response.status_code == 201
    return response.json()["id"]


def test_send_now_uses_telugu_template_and_store_name(client, notifications):
    customer_id = _make_customer(client, language="te")
    refill_id = _make_refill(client, customer_id)
    response = client.post(
        f"{BASE}/refills/{refill_id}/reminders/send-now", headers={"Idempotency-Key": "s-1"}
    )
    assert response.status_code == 200
    assert response.json()["status"] == "sent"
    assert len(notifications.sent) == 1
    sent = notifications.sent[0]
    assert sent["language"] == "te"
    assert sent["mobile"] == "9876543210"
    text = sent["payload"]["text"]
    assert "Telma 40" in text
    assert "Sri Sai Medicals" in text
    assert "\u0c17\u0c3e\u0c30\u0c41" in text


def test_send_now_uses_english_template(client, notifications):
    customer_id = _make_customer(client, key="c-en", language="en")
    refill_id = _make_refill(client, customer_id, key="r-en")
    client.post(
        f"{BASE}/refills/{refill_id}/reminders/send-now", headers={"Idempotency-Key": "s-en"}
    )
    text = notifications.sent[0]["payload"]["text"]
    assert text.startswith("Namaste Ramesh Babu garu")
    assert "Telma 40" in text


def test_send_now_requires_consent(client):
    customer_id = _make_customer(client, key="c-no", consent=False)
    refill_id = _make_refill(client, customer_id, key="r-no")
    response = client.post(
        f"{BASE}/refills/{refill_id}/reminders/send-now", headers={"Idempotency-Key": "s-no"}
    )
    assert response.status_code == 400
    assert response.json()["code"] == "REMINDER_NOT_ALLOWED"


def test_send_now_is_idempotent(client, notifications):
    customer_id = _make_customer(client)
    refill_id = _make_refill(client, customer_id)
    first = client.post(
        f"{BASE}/refills/{refill_id}/reminders/send-now", headers={"Idempotency-Key": "dup"}
    )
    second = client.post(
        f"{BASE}/refills/{refill_id}/reminders/send-now", headers={"Idempotency-Key": "dup"}
    )
    assert first.status_code == 200
    assert second.status_code == 200
    assert len(notifications.sent) == 1
    events = client.get(f"{BASE}/refills/{refill_id}/reminders").json()
    assert len(events) == 1


def test_call_action_logs_event_without_whatsapp(client, notifications):
    customer_id = _make_customer(client)
    refill_id = _make_refill(client, customer_id)
    response = client.post(f"{BASE}/refills/{refill_id}/reminders/call")
    assert response.status_code == 200
    assert notifications.sent == []
    events = client.get(f"{BASE}/refills/{refill_id}/reminders").json()
    assert len(events) == 1
    assert events[0]["channel"] == "call"


def test_manual_confirmation_records_without_sending_and_is_idempotent(client, notifications):
    customer_id = _make_customer(client, key="manual-c")
    refill_id = _make_refill(client, customer_id, key="manual-r")
    path = f"{BASE}/refills/{refill_id}/reminders/manual-sent?language=en"
    first = client.post(path, headers={"Idempotency-Key": f"{refill_id}-1"})
    second = client.post(path, headers={"Idempotency-Key": f"{refill_id}-1"})
    assert first.status_code == 200
    assert first.json()["reminder"]["status"] == "sent_manual"
    assert second.json() == first.json()
    assert notifications.sent == []
    events = client.get(f"{BASE}/refills/{refill_id}/reminders").json()
    assert len(events) == 1
    assert events[0]["status"] == "sent_manual"
    refills = client.get(f"{BASE}/customers/{customer_id}/refills").json()
    assert refills[0]["reminder_send_count"] == 1
    last = datetime.fromisoformat(refills[0]["reminder_last_sent_at"])
    next_time = datetime.fromisoformat(refills[0]["reminder_next_send_at"])
    ist = timezone(timedelta(hours=5, minutes=30))
    assert next_time.astimezone(ist).hour == 10
    assert next_time.astimezone(ist).minute == 0
    assert next_time.astimezone(ist).date() > last.astimezone(ist).date()


def test_customer_manual_confirmation_writes_one_idempotent_multi_refill_log(
    client, repo, notifications
):
    customer_id = _make_customer(client, key="bulk-manual-c")
    refill_one = _make_refill(client, customer_id, key="bulk-manual-r1")
    refill_two_response = client.post(
        f"{BASE}/customers/{customer_id}/refills",
        json={
            "medicine_id": "m-metformin",
            "quantity": 2,
            "unit": "strips",
            "repeat_days": 15,
            "first_due_date": date(2026, 10, 19).isoformat(),
            "remind_offset": 0,
        },
        headers={"Idempotency-Key": "bulk-manual-r2"},
    )
    assert refill_two_response.status_code == 201
    refill_two = refill_two_response.json()["id"]
    path = f"{BASE}/customers/{customer_id}/reminder-logs/manual-sent?reminder_time=10:00"
    payload = {"refill_ids": [refill_one, refill_two], "language": "en"}
    headers = {"Idempotency-Key": "bulk-run-customer-1"}

    first = client.post(path, json=payload, headers=headers)
    second = client.post(path, json=payload, headers=headers)

    assert first.status_code == 200
    assert second.json() == first.json()
    assert first.json()["refill_ids"] == [refill_one, refill_two]
    assert len(repo._reminder_logs) == 1
    assert len(notifications.sent) == 0
    all_refills = client.get(f"{BASE}/customers/{customer_id}/refills").json()
    assert {item["id"]: item["reminder_send_count"] for item in all_refills} == {
        refill_one: 1,
        refill_two: 1,
    }
