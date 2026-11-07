import os

os.environ["MONGODB_URL"] = ""
os.environ["MONGODB_DATABASE"] = "pharmacy_app_test"
os.environ.setdefault("APP_ENV", "dev")

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.modules.customers_refills_prescriptions.dependencies import (
    get_catalogue_service,
    get_notification_service,
    get_repository,
    get_store_profile,
    get_udhaar_service,
)
from app.modules.customers_refills_prescriptions.interfaces import (
    DeliveryResult,
    LedgerEntry,
    MedicineInfo,
    StoreProfile,
)
from app.modules.customers_refills_prescriptions.repository import InMemoryRepository


class FakeUdhaar:
    def __init__(self) -> None:
        self.balances: dict[tuple[str, str], float] = {}
        self.opening_calls: list[dict] = []

    async def create_opening_balance(self, *, store_id, customer_id, amount, actor_id, idempotency_key):
        self.balances[(store_id, customer_id)] = self.balances.get((store_id, customer_id), 0.0) + amount
        self.opening_calls.append(
            {"store_id": store_id, "customer_id": customer_id, "amount": amount, "key": idempotency_key}
        )
        return LedgerEntry(entry_id="ledger-1", amount=amount, balance=self.balances[(store_id, customer_id)])

    async def get_outstanding_balance(self, store_id, customer_id):
        return self.balances.get((store_id, customer_id), 0.0)


class FakeCatalogue:
    def __init__(self, medicines: list[MedicineInfo]) -> None:
        self._medicines = {m.medicine_id: m for m in medicines}

    async def get_medicine(self, store_id, medicine_id):
        return self._medicines.get(medicine_id)

    async def search_medicines(self, store_id, query, limit=20):
        return list(self._medicines.values())


class FakeNotifications:
    def __init__(self) -> None:
        self.sent: list[dict] = []

    async def deliver(self, *, store_id, template_id, recipient_mobile, language, payload, idempotency_key):
        self.sent.append(
            {
                "store_id": store_id,
                "template_id": template_id,
                "mobile": recipient_mobile,
                "language": language,
                "payload": payload,
                "key": idempotency_key,
            }
        )
        return DeliveryResult(message_id="wamid-test-1", status="sent")


@pytest.fixture()
def repo() -> InMemoryRepository:
    return InMemoryRepository()


@pytest.fixture()
def udhaar() -> FakeUdhaar:
    return FakeUdhaar()


@pytest.fixture()
def catalogue() -> FakeCatalogue:
    return FakeCatalogue(
        [
            MedicineInfo("m-telma", "Telma 40", "strip", "tablet"),
            MedicineInfo("m-metformin", "Metformin 500", "strip", "tablet"),
        ]
    )


@pytest.fixture()
def notifications() -> FakeNotifications:
    return FakeNotifications()


@pytest.fixture()
def client(repo, udhaar, catalogue, notifications):
    app.dependency_overrides[get_repository] = lambda: repo
    app.dependency_overrides[get_udhaar_service] = lambda: udhaar
    app.dependency_overrides[get_catalogue_service] = lambda: catalogue
    app.dependency_overrides[get_notification_service] = lambda: notifications
    app.dependency_overrides[get_store_profile] = lambda: StoreProfile(
        store_id="s1", name="Sri Sai Medicals"
    )
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()
