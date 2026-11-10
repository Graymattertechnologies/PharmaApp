from app.main import app
from app.modules.udhaar_credit_payments.reminder_storage import get_udhaar_reminder_storage


class FakeReminderStorage:
    def __init__(self):
        self.rows = {}

    async def get_by_key(self, store_id, key):
        return self.rows.get((store_id, key))

    async def create(self, store_id, customer_id, amount, sent_at, key):
        existing = self.rows.get((store_id, key))
        if existing is not None:
            return existing
        row = {
            "id": f"reminder-{len(self.rows) + 1}",
            "customer_id": customer_id,
            "amount_at_send": round(amount, 2),
            "sent_at": sent_at,
        }
        self.rows[(store_id, key)] = row
        return row

    async def latest_by_customer(self, store_id):
        latest = {}
        for (row_store, _), row in self.rows.items():
            if row_store != store_id:
                continue
            previous = latest.get(row["customer_id"])
            if previous is None or row["sent_at"] > previous["sent_at"]:
                latest[row["customer_id"]] = {
                    "customer_id": row["customer_id"], "sent_at": row["sent_at"]
                }
        return list(latest.values())


def _create_customer(client, *, key, mobile="9876543210", consent=True):
    response = client.post(
        "/api/v1/stores/s1/customers",
        headers={"Idempotency-Key": key},
        json={
            "name": "Reminder Test Customer",
            "mobile": mobile,
            "whatsapp_consent": consent,
            "opening_udhaar_balance": 0,
        },
    )
    assert response.status_code == 201
    return response.json()["id"]


def _headers(key):
    return {"Idempotency-Key": key, "X-Store-Role": "owner", "X-Store-Id": "s1"}


def test_reminder_records_current_balance_and_status_is_latest(client, udhaar, monkeypatch):
    storage = FakeReminderStorage()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_reminder_storage, lambda: storage)
    customer_id = _create_customer(client, key="reminder-customer-current")
    udhaar.balances[("s1", customer_id)] = 1234.5
    base = "/api/v1/stores/s1/udhaar"

    first = client.post(f"{base}/{customer_id}/reminder", headers=_headers("reminder-first"))
    assert first.status_code == 201
    assert first.json()["amount_at_send"] == 1234.5

    # A partial collection changes only the existing ledger balance; a later
    # reminder records the reduced live amount, not the first amount.
    udhaar.balances[("s1", customer_id)] = 234.5
    second = client.post(f"{base}/{customer_id}/reminder", headers=_headers("reminder-second"))
    assert second.status_code == 201
    assert second.json()["amount_at_send"] == 234.5

    status = client.get(f"{base}/reminders/status")
    assert status.status_code == 200
    assert status.json()["items"] == [{
        "customer_id": customer_id,
        "sent_at": second.json()["sent_at"],
    }]


def test_reminder_rechecks_balance_and_is_idempotent(client, udhaar, monkeypatch):
    storage = FakeReminderStorage()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_reminder_storage, lambda: storage)
    customer_id = _create_customer(client, key="reminder-customer-settled")
    udhaar.balances[("s1", customer_id)] = 700
    base = f"/api/v1/stores/s1/udhaar/{customer_id}/reminder"

    recorded = client.post(base, headers=_headers("reminder-confirm-once"))
    assert recorded.status_code == 201
    udhaar.balances[("s1", customer_id)] = 0

    # Replaying a confirmation returns the original log without duplicating it.
    replay = client.post(base, headers=_headers("reminder-confirm-once"))
    assert replay.status_code == 201
    assert replay.json()["id"] == recorded.json()["id"]
    assert len(storage.rows) == 1

    # A new confirmation after full collection is rejected and writes nothing.
    collected = client.post(base, headers=_headers("reminder-after-full-payment"))
    assert collected.status_code == 409
    assert collected.json()["code"] == "UDHAAR_ALREADY_COLLECTED"
    assert len(storage.rows) == 1


def test_reminder_rejects_opted_out_or_invalid_phone(client, udhaar, repo, monkeypatch):
    storage = FakeReminderStorage()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_reminder_storage, lambda: storage)
    opted_out_id = _create_customer(
        client, key="reminder-customer-opted-out", consent=False
    )
    invalid_phone_id = _create_customer(
        client, key="reminder-customer-invalid-phone", mobile="9876543211"
    )
    repo._customers[invalid_phone_id]["mobile"] = "12345"
    udhaar.balances[("s1", opted_out_id)] = 200
    udhaar.balances[("s1", invalid_phone_id)] = 200
    base = "/api/v1/stores/s1/udhaar"

    opted_out = client.post(
        f"{base}/{opted_out_id}/reminder", headers=_headers("reminder-opted-out")
    )
    invalid = client.post(
        f"{base}/{invalid_phone_id}/reminder", headers=_headers("reminder-invalid-phone")
    )
    assert opted_out.status_code == 409
    assert opted_out.json()["code"] == "REMINDER_OPTED_OUT"
    assert invalid.status_code == 409
    assert invalid.json()["code"] == "REMINDER_INVALID_PHONE"
    assert storage.rows == {}
