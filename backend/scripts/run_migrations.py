"""CLI runner to apply PostgreSQL database schema and document store initialization idempotently."""

import asyncio
import os
import sys

# Add project root to sys.path so app modules are resolvable
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from app.core.config import get_settings
from app.db.postgres import create_postgres_database


async def run_all_migrations() -> None:
    settings = get_settings()
    if not settings.asyncpg_url.strip():
        print("Error: DATABASE_URL is not set. Set DATABASE_URL to run migrations.")
        sys.exit(1)

    print("Initializing PostgreSQL document store and schema...")
    db = await create_postgres_database(settings.asyncpg_url)
    await db.close()
    print("All PostgreSQL migrations applied successfully.")


if __name__ == "__main__":
    asyncio.run(run_all_migrations())
