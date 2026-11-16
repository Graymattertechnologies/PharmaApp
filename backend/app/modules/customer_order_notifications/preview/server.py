"""Module preview: runs ONLY the Customer Order Notification module, with sample data.

From pharmacy-app's backend folder:

    python -m app.modules.customer_order_notifications.preview.server

Then open http://127.0.0.1:8010/docs and start the Flutter preview
(frontend/lib/modules/customer_order_notifications/preview/main.dart).

What it serves, under /api and /api/v1 like app/main.py:
  * this module's router, unchanged
  * the app's own customers router (customers_refills_prescriptions): customer list,
    customer detail and medicine list, which the module's screens call

What it does NOT do:
  * start the rest of the app
  * use DATABASE_URL or the team's PostgreSQL - data goes to a SQLite file in the system
    temp folder (3 sample customers are added on first start), so nothing is written
    into the repo either
  * deliver anything - the udhaar balance and WhatsApp delivery services are replaced by
    harmless fakes (the module itself sends via WhatsApp click-to-chat from the app)

Development header auth (X-Store-Role / X-User-Id) is used, as when the app runs locally.

Optional environment variables:
  CUSTOMER_ORDERS_PREVIEW_PORT   default 8010
  CUSTOMER_ORDERS_PREVIEW_RESET  1 = start again with fresh sample data
  CUSTOMER_ORDERS_PREVIEW_DB     another SQLAlchemy async URL for the preview data
"""

from __future__ import annotations

import os
import tempfile
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from pathlib import Path

os.environ.setdefault("APP_ENV", "development")  # development header auth, this process only

from fastapi import FastAPI  # noqa: E402
from fastapi.middleware.cors import CORSMiddleware  # noqa: E402
from sqlalchemy import event, func, select  # noqa: E402
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine  # noqa: E402

from app.db.models import (  # noqa: E402
    Base,
    Customer,
    IdempotencyKey,
    Prescription,
    Refill,
    ReminderEvent,
    ReminderLog,
)
from app.modules.catalogue_search_units.service import SeedCatalogueService  # noqa: E402
from app.modules.customer_order_notifications.models import (  # noqa: E402
    SpecialOrder,
    SpecialOrderItem,
    SpecialOrderMessage,
)
from app.modules.customer_order_notifications.router import router as module_router  # noqa: E402
from app.modules.customers_refills_prescriptions import dependencies as customer_deps  # noqa: E402
from app.modules.customers_refills_prescriptions.interfaces import (  # noqa: E402
    DeliveryResult,
    LedgerEntry,
    StoreProfile,
)
from app.modules.customers_refills_prescriptions.router import router as customers_router  # noqa: E402

STORE_ID = "s1"
STORE_NAME = "Sri Sai Medicals"
DEFAULT_DB_FILE = Path(tempfile.gettempdir()) / "customer_orders_preview.sqlite"
TABLES = [
    Customer.__table__,
    Refill.__table__,
    ReminderEvent.__table__,
    ReminderLog.__table__,
    Prescription.__table__,
    IdempotencyKey.__table__,
    SpecialOrder.__table__,
    SpecialOrderItem.__table__,
    SpecialOrderMessage.__table__,
]

SAMPLE_CUSTOMERS = [
    # id, name, mobile, WhatsApp consent, message language
    ("preview-lakshmi", "Lakshmi", "9876543210", True, "te"),
    ("preview-ravi", "Ravi Kumar", "9123456780", True, "en"),
    ("preview-sita", "Sita", "9988776655", False, "te"),  # no consent -> messages are blocked
]


class _NoUdhaar:
    """Fake udhaar ledger: the preview has no credit balances."""

    async def get_outstanding_balance(self, store_id, customer_id):
        return 0.0

    async def create_opening_balance(self, *, store_id, customer_id, amount, actor_id, idempotency_key):
        return LedgerEntry(entry_id="preview", amount=amount, balance=amount)


class _NoDelivery:
    """Fake WhatsApp delivery: nothing is delivered from the preview."""

    async def deliver(self, **_):
        return DeliveryResult(message_id="preview", status="sent")


def _database_url() -> str:
    url = os.environ.get("CUSTOMER_ORDERS_PREVIEW_DB", "").strip()
    if url:
        return url
    if os.environ.get("CUSTOMER_ORDERS_PREVIEW_RESET") == "1" and DEFAULT_DB_FILE.exists():
        DEFAULT_DB_FILE.unlink()
    return f"sqlite+aiosqlite:///{DEFAULT_DB_FILE.as_posix()}"


def _make_engine(url: str):
    engine = create_async_engine(url)
    if url.startswith("sqlite"):
        # SAVEPOINTs (used for idempotent inserts) and foreign keys on SQLite.
        @event.listens_for(engine.sync_engine, "connect")
        def _connect(dbapi_connection, _record):
            dbapi_connection.isolation_level = None
            cursor = dbapi_connection.cursor()
            cursor.execute("PRAGMA foreign_keys=ON")
            cursor.close()

        @event.listens_for(engine.sync_engine, "begin")
        def _begin(connection):
            connection.exec_driver_sql("BEGIN")
    return engine


async def _seed_customers(sessionmaker) -> None:
    async with sessionmaker() as session:
        async with session.begin():
            count = await session.scalar(
                select(func.count()).select_from(Customer).where(Customer.store_id == STORE_ID)
            )
            if count:
                return
            now = datetime.now(timezone.utc)
            for customer_id, name, mobile, consent, language in SAMPLE_CUSTOMERS:
                session.add(Customer(
                    id=customer_id, store_id=STORE_ID, name=name, honorific=True, mobile=mobile,
                    whatsapp_same=True, reminder_language=language, whatsapp_consent=consent,
                    delivers_to_home=False, opening_udhaar_balance=0, archived=False,
                    created_at=now, updated_at=now,
                ))


@asynccontextmanager
async def _lifespan(app: FastAPI):
    url = _database_url()
    engine = _make_engine(url)
    async with engine.begin() as connection:
        await connection.run_sync(lambda sync: Base.metadata.create_all(sync, tables=TABLES))
    # The same app.state names the app's dependencies read (app.db.postgres.get_db_session).
    app.state.sql_engine = engine
    app.state.sql_sessionmaker = async_sessionmaker(engine, expire_on_commit=False)
    app.state.database_backend = "postgresql"  # name of the SQL code path; it also works on SQLite
    app.state.catalogue_service = SeedCatalogueService()
    await _seed_customers(app.state.sql_sessionmaker)
    custom = bool(os.environ.get("CUSTOMER_ORDERS_PREVIEW_DB", "").strip())
    print(f"Preview data: {'CUSTOMER_ORDERS_PREVIEW_DB' if custom else DEFAULT_DB_FILE}")
    yield
    await engine.dispose()


def create_app() -> FastAPI:
    app = FastAPI(title="Customer Order Notifications - module preview", lifespan=_lifespan)
    app.add_exception_handler(customer_deps.ApiError, customer_deps.api_error_handler)
    app.add_middleware(
        CORSMiddleware,
        allow_origin_regex=r"https?://(localhost|127\.0\.0\.1)(:\d+)?",
        allow_methods=["*"],
        allow_headers=["*"],
    )
    for prefix in ("/api", "/api/v1"):
        app.include_router(module_router, prefix=prefix, tags=["Customer Order Notifications"])
        app.include_router(customers_router, prefix=prefix, tags=["Customers (sample data)"])

    app.dependency_overrides[customer_deps.get_store_profile] = lambda: StoreProfile(
        store_id=STORE_ID, name=STORE_NAME
    )
    for name, fake in (("get_udhaar_service", _NoUdhaar), ("get_notification_service", _NoDelivery)):
        dependency = getattr(customer_deps, name, None)
        if dependency is not None:
            app.dependency_overrides[dependency] = fake

    @app.get("/health", tags=["System"])
    async def health() -> dict[str, str]:
        return {"status": "ok", "module": "customer_order_notifications"}

    return app


app = create_app()


def main() -> None:
    import uvicorn

    port = int(os.environ.get("CUSTOMER_ORDERS_PREVIEW_PORT", "8010"))
    print(f"\nCustomer Order Notifications preview: http://127.0.0.1:{port}/docs\n")
    uvicorn.run(app, host="127.0.0.1", port=port, log_level="info")


if __name__ == "__main__":
    main()
