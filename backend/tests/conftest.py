import asyncio
import warnings

from app.core.config import get_settings
settings = get_settings()

import pytest
from fastapi.testclient import TestClient

try:
    from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
    from sqlalchemy.pool import StaticPool
    _has_sqlalchemy = True
except ImportError:
    _has_sqlalchemy = False

if _has_sqlalchemy:
    from app.core.database import Base
    import app.core.database as db_module
    from app.main import app, settings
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

# Filter upstream starlette testclient deprecation notice
warnings.filterwarnings("ignore", message=".*Using `httpx` with `starlette.testclient` is deprecated.*")


@pytest.fixture(autouse=True)
def _never_send_bills_to_gemini(monkeypatch):
    """backend/.env may hold a real key; tests must not send anything with it."""
    from app.modules.purchase_invoice_scanning import gemini_reader, ocr_providers

    monkeypatch.setattr(gemini_reader, "gemini_key", lambda: "")
    monkeypatch.setattr(ocr_providers, "gemini_key", lambda: "")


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


@pytest.fixture(autouse=True)
def isolate_unit_tests_database(monkeypatch: pytest.MonkeyPatch):
    """Isolate baseline unit tests by defaulting database_url to empty string."""
    original_db_url = settings.database_url
    original_db_url_upper = settings.DATABASE_URL
    original_pg_url = settings.postgres_url
    original_pg_dsn = settings.postgres_dsn
    monkeypatch.setattr(settings, "database_url", "")
    monkeypatch.setattr(settings, "DATABASE_URL", "")
    monkeypatch.setattr(settings, "postgres_url", "")
    monkeypatch.setattr(settings, "postgres_dsn", "")
    yield
    settings.database_url = original_db_url
    settings.DATABASE_URL = original_db_url_upper
    settings.postgres_url = original_pg_url
    settings.postgres_dsn = original_pg_dsn


@pytest.fixture(scope="module")
def live_client():
    """Shared relational SQLite in-memory test client with initialized tables."""
    test_db_url = "sqlite+aiosqlite:///:memory:"
    engine = create_async_engine(
        test_db_url,
        echo=False,
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    session_factory = async_sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)

    orig_engine = db_module._async_engine
    orig_factory = db_module._async_session_factory
    db_module._async_engine = engine
    db_module._async_session_factory = session_factory

    async def init_schema():
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)

    asyncio.run(init_schema())

    with TestClient(app) as test_client:
        test_client.app.state.db_engine = engine
        yield test_client

    async def cleanup():
        await engine.dispose()

    asyncio.run(cleanup())
    db_module._async_engine = orig_engine
    db_module._async_session_factory = orig_factory
    app.state.db_engine = None


@pytest.fixture(autouse=True)
def skip_shop_sign_in(request: pytest.FixtureRequest):
    """Module tests check their own logic without signing in.

    Tests marked ``real_sign_in`` keep the real check (see test_shop_access_postgres.py).
    """
    if request.node.get_closest_marker("real_sign_in"):
        yield
        return
    from app.common.shop_guard import require_shop_access

    app.dependency_overrides[require_shop_access] = lambda: None
    yield
    app.dependency_overrides.pop(require_shop_access, None)


def pytest_configure(config: pytest.Config) -> None:
    config.addinivalue_line("markers", "real_sign_in: run with the real sign-in and shop check")
