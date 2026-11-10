from datetime import date, datetime, timezone
from decimal import Decimal
from uuid import uuid4

from app.main import app
from app.modules.customers_refills_prescriptions.dependencies import get_udhaar_service
from app.modules.customers_refills_prescriptions.interfaces import LedgerEntry


class FakeUdhaarLedger:
    def __init__(self):
        self.accounts = {}

    async def _apply(self, *, store_id, customer_id, amount, transaction_type, transaction_date, note, actor_id, idempotency_key, payment_mode=None):
        key = (store_id, customer_id)
        account = self.accounts.setdefault(key, {"store_id": store_id, "customer_id": customer_id, "balance_paise": 0, "transactions": []})
        amount_paise = int(Decimal(str(amount)) * 100)
        previous = next((row for row in account["transactions"] if row["idempotency_key"] == idempotency_key), None)
        if previous:
            if (previous["amount_paise"] != amount_paise
                    or previous["transaction_type"] != transaction_type
                    or previous["date"] != transaction_date.isoformat()
                    or previous["note"] != note
                    or previous.get("payment_mode") != payment_mode):
                from app.modules.customers_refills_prescriptions.dependencies import ApiError
                raise ApiError(409, "Idempotency key reused with a different request", "IDEMPOTENCY_KEY_REUSED")
            return LedgerEntry(previous["id"], amount_paise / 100, account["balance_paise"] / 100)
        if transaction_type == "PAYMENT" and account["balance_paise"] < amount_paise:
            from app.modules.customers_refills_prescriptions.dependencies import ApiError
            raise ApiError(409, "Payment cannot exceed the outstanding balance", "PAYMENT_EXCEEDS_BALANCE")
        account["balance_paise"] += amount_paise if transaction_type == "CREDIT" else -amount_paise
        entry = {
            "id": uuid4().hex,
            "amount_paise": amount_paise,
            "transaction_type": transaction_type,
            "date": transaction_date.isoformat(),
            "note": note,
            "created_at": datetime.now(timezone.utc),
            "idempotency_key": idempotency_key,
            "payment_mode": payment_mode,
        }
        account["transactions"].append(entry)
        return LedgerEntry(entry["id"], amount_paise / 100, account["balance_paise"] / 100)

    async def create_opening_balance(self, *, store_id, customer_id, amount, actor_id, idempotency_key):
        return await self._apply(store_id=store_id, customer_id=customer_id, amount=amount, transaction_type="CREDIT", transaction_date=date.today(), note="Opening balance", actor_id=actor_id, idempotency_key=idempotency_key)

    async def create_credit(self, **kwargs):
        return await self._apply(**kwargs, transaction_type="CREDIT")

    async def record_payment(self, **kwargs):
        return await self._apply(**kwargs, transaction_type="PAYMENT")

    async def get_outstanding_balance(self, store_id, customer_id):
        account = self.accounts.get((store_id, customer_id))
        return 0 if account is None else account["balance_paise"] / 100

    async def list_accounts(self, store_id, *, outstanding_only=True):
        return [
            account for (store, _), account in self.accounts.items()
            if store == store_id and (not outstanding_only or account["balance_paise"] > 0)
        ]

    async def get_account(self, store_id, customer_id):
        return self.accounts.get((store_id, customer_id))


def _create_customer(client, *, name="Test Customer", mobile="9876543210", key="udhaar-customer"):
    response = client.post(
        "/api/v1/stores/s1/customers",
        headers={"Idempotency-Key": key},
        json={"name": name, "mobile": mobile, "opening_udhaar_balance": 0},
    )
    assert response.status_code == 201
    return response.json()["id"]


def test_credit_payment_and_fully_paid_history(client, monkeypatch):
    ledger = FakeUdhaarLedger()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_service, lambda: ledger)
    customer_id = _create_customer(client)
    base = f"/api/v1/stores/s1/udhaar"

    created = client.post(
        base,
        headers={"Idempotency-Key": "credit-1000"},
        json={"customer_id": customer_id, "amount": "1000.00", "date": "2025-08-12", "note": "Medicines purchased"},
    )
    assert created.status_code == 201
    assert created.json()["outstanding_balance"] == 1000
    assert client.get(base).json()["items"][0]["outstanding_balance"] == 1000

    first = client.post(
        f"{base}/{customer_id}/payments",
        headers={"Idempotency-Key": "payment-300"},
        json={"amount": 300, "date": "2025-08-13", "payment_mode": "cash", "note": "Counter"},
    )
    assert first.status_code == 201
    assert first.json()["outstanding_balance"] == 700
    assert first.json()["transaction"]["payment_mode"] == "cash"
    repeated = client.post(
        f"{base}/{customer_id}/payments",
        headers={"Idempotency-Key": "payment-300"},
        json={"amount": 300, "date": "2025-08-13", "payment_mode": "cash", "note": "Counter"},
    )
    assert repeated.status_code == 201
    assert repeated.json()["transaction"]["id"] == first.json()["transaction"]["id"]
    assert repeated.json()["outstanding_balance"] == 700

    paid = client.post(
        f"{base}/{customer_id}/payments",
        headers={"Idempotency-Key": "payment-700"},
        json={"amount": 700, "date": "2025-08-14", "payment_mode": "upi"},
    )
    assert paid.status_code == 201
    assert paid.json()["outstanding_balance"] == 0
    assert client.get(base).json()["items"] == []

    history = client.get(f"{base}/{customer_id}").json()
    assert history["outstanding_balance"] == 0
    assert [row["transaction_type"] for row in history["transactions"]] == ["CREDIT", "PAYMENT", "PAYMENT"]
    assert [row["payment_mode"] for row in history["transactions"]] == [None, "cash", "upi"]
    collections = client.get(f"{base}/payments")
    assert collections.status_code == 200
    assert len(collections.json()) == 2
    assert {row["customer_name"] for row in collections.json()} == {"Test Customer"}
    assert {row["payment_mode"] for row in collections.json()} == {"cash", "upi"}
    assert {row["payment_kind"] for row in collections.json()} == {"PART_PAYMENT", "FULL_PAYMENT"}
    assert all(row["transaction_type"] == "PAYMENT" for row in collections.json())
    assert all(row["amount"] in (300, 700) for row in collections.json())


def test_payment_cannot_exceed_balance(client, monkeypatch):
    ledger = FakeUdhaarLedger()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_service, lambda: ledger)
    customer_id = _create_customer(client)
    base = "/api/v1/stores/s1/udhaar"
    client.post(base, headers={"Idempotency-Key": "credit"}, json={"customer_id": customer_id, "amount": 100})
    response = client.post(
        f"{base}/{customer_id}/payments",
        headers={"Idempotency-Key": "too-much"},
        json={"amount": 101, "payment_mode": "cash"},
    )
    assert response.status_code == 409
    assert response.json()["code"] == "PAYMENT_EXCEEDS_BALANCE"


def test_payment_modes_and_partial_then_full_settlement(client, monkeypatch):
    ledger = FakeUdhaarLedger()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_service, lambda: ledger)
    customer_id = _create_customer(client)
    base = "/api/v1/stores/s1/udhaar"
    client.post(base, headers={"Idempotency-Key": "modes-credit"}, json={"customer_id": customer_id, "amount": 1500})

    for index, mode in enumerate(("cash", "upi", "other")):
        response = client.post(
            f"{base}/{customer_id}/payments",
            headers={"Idempotency-Key": f"mode-{mode}"},
            json={"amount": 100, "payment_mode": mode},
        )
        assert response.status_code == 201
        assert response.json()["transaction"]["payment_mode"] == mode
        assert response.json()["outstanding_balance"] == 1400 - index * 100
    assert client.get(base).json()["customer_count"] == 1

    paid = client.post(
        f"{base}/{customer_id}/payments",
        headers={"Idempotency-Key": "settle-account"},
        json={"amount": 1200, "payment_mode": "cash"},
    )
    assert paid.status_code == 201
    assert paid.json()["outstanding_balance"] == 0
    assert client.get(base).json()["items"] == []
    ledger_history = client.get(f"{base}/{customer_id}").json()
    assert len(ledger_history["transactions"]) == 5
    assert ledger_history["outstanding_balance"] == 0
    assert len(client.get(f"{base}/payments").json()) == 4


def test_payment_is_applied_to_the_selected_customer_account(client, monkeypatch):
    ledger = FakeUdhaarLedger()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_service, lambda: ledger)
    selected_customer_id = _create_customer(
        client, name="Ramesh Kumar", mobile="9876543210", key="customer-ramesh"
    )
    other_customer_id = _create_customer(
        client, name="Suresh Kumar", mobile="9876543211", key="customer-suresh"
    )
    base = "/api/v1/stores/s1/udhaar"
    for customer_id, amount, key in (
        (selected_customer_id, 1500, "credit-ramesh"),
        (other_customer_id, 900, "credit-suresh"),
    ):
        response = client.post(
            base,
            headers={"Idempotency-Key": key},
            json={"customer_id": customer_id, "amount": amount},
        )
        assert response.status_code == 201

    paid = client.post(
        f"{base}/{selected_customer_id}/payments",
        headers={"Idempotency-Key": "ramesh-part-payment"},
        json={"amount": 500, "payment_mode": "upi"},
    )
    assert paid.status_code == 201
    assert paid.json()["transaction"]["customer_id"] == selected_customer_id
    assert paid.json()["outstanding_balance"] == 1000
    balances = {row["customer_id"]: row["outstanding_balance"] for row in client.get(base).json()["items"]}
    assert balances == {selected_customer_id: 1000, other_customer_id: 900}
    history = client.get(f"{base}/payments").json()
    assert [(row["customer_name"], row["amount"], row["payment_mode"], row["payment_kind"])
            for row in history if row["customer_id"] == selected_customer_id] == [
                ("Ramesh Kumar", 500, "upi", "PART_PAYMENT")
            ]


def test_collection_history_preserves_null_mode_for_migrated_payment(client, monkeypatch):
    ledger = FakeUdhaarLedger()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_service, lambda: ledger)
    customer_id = _create_customer(client, name="Legacy Customer", key="customer-legacy")
    ledger.accounts[("s1", customer_id)] = {
        "store_id": "s1",
        "customer_id": customer_id,
        "balance_paise": 70000,
        "transactions": [
            {
                "id": "legacy-credit",
                "amount_paise": 100000,
                "transaction_type": "CREDIT",
                "date": "2026-10-20",
                "note": "Purchase",
                "created_at": datetime(2026, 10, 20, tzinfo=timezone.utc),
            },
            {
                "id": "legacy-payment",
                "amount_paise": 30000,
                "transaction_type": "PAYMENT",
                "date": "2026-10-21",
                "note": None,
                "created_at": datetime(2026, 10, 21, tzinfo=timezone.utc),
                "payment_mode": None,
            },
        ],
    }

    response = client.get("/api/v1/stores/s1/udhaar/payments")
    assert response.status_code == 200
    assert response.json() == [{
        "id": "legacy-payment",
        "customer_id": customer_id,
        "amount": 300,
        "transaction_type": "PAYMENT",
        "date": "2026-10-21",
        "note": None,
        "payment_mode": None,
        "created_at": "2026-10-21T00:00:00Z",
        "customer_name": "Legacy Customer",
        "payment_kind": "PART_PAYMENT",
    }]


def test_payment_request_rejects_invalid_amount_and_mode(client, monkeypatch):
    ledger = FakeUdhaarLedger()
    monkeypatch.setitem(app.dependency_overrides, get_udhaar_service, lambda: ledger)
    customer_id = _create_customer(client)
    endpoint = f"/api/v1/stores/s1/udhaar/{customer_id}/payments"
    invalid_amount = client.post(endpoint, headers={"Idempotency-Key": "bad-amount"}, json={"amount": 0, "payment_mode": "cash"})
    invalid_mode = client.post(endpoint, headers={"Idempotency-Key": "bad-mode"}, json={"amount": 1, "payment_mode": "bitcoin"})
    assert invalid_amount.status_code == 422
    assert invalid_mode.status_code == 422
