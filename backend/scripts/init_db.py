import asyncio
from urllib.parse import urlsplit

import asyncpg

from app.core.config import BACKEND_DIR, get_settings
from app.core.database import Base as InventoryOrmBase, get_async_engine
from app.db.models import Base as AppOrmBase
from app.modules.inventory_batches_stock_ledger.models import (  # noqa: F401
    AuditCountItemTable,
    AuditSessionTable,
    BatchTable,
    InventoryThresholdTable,
    StockBalanceTable,
    StockTransactionTable,
)
import app.modules.customer_order_notifications.models  # noqa: F401  (registers its tables on AppOrmBase)


async def initialize_database() -> None:
    settings = get_settings()
    if not settings.asyncpg_url.strip():
        raise RuntimeError("Set DATABASE_URL in backend/.env before initializing PostgreSQL.")

    schema = (BACKEND_DIR / "schema.sql").read_text(encoding="utf-8")
    connection = await asyncpg.connect(settings.asyncpg_url, command_timeout=30)
    try:
        await connection.execute(schema)
        await connection.fetchval("SELECT 1")
    finally:
        await connection.close()

    engine = get_async_engine(settings.sqlalchemy_database_url)
    try:
        async with engine.begin() as conn:
            await conn.run_sync(AppOrmBase.metadata.create_all)
            await conn.run_sync(InventoryOrmBase.metadata.create_all)
    finally:
        await engine.dispose()

    database = urlsplit(settings.asyncpg_url).path.lstrip("/")
    print(f"PostgreSQL schema initialized for {database}.")


if __name__ == "__main__":
    asyncio.run(initialize_database())
