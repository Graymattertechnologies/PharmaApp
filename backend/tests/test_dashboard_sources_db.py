"""Today's data sources run against the real PostgreSQL schema.

The API tests use fake pools, so a query that PostgreSQL itself rejects (for
example comparing a UUID column with a text column) only shows up here. Skipped
when the local database is not reachable.
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

import asyncpg
import pytest

from app.core.config import get_settings
from app.modules.today_dashboard_reports.sources import make_default_sources

IST = timezone(timedelta(hours=5, minutes=30))
# Read before the shared test setup blanks DATABASE_URL for isolated tests.
_DB_URL = get_settings().asyncpg_url


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.mark.anyio
async def test_every_source_query_runs_on_the_real_schema():
    if not _DB_URL.strip():
        pytest.skip("DATABASE_URL is not configured")
    try:
        conn = await asyncpg.connect(_DB_URL, timeout=3)
    except Exception as exc:  # pragma: no cover - depends on the machine
        pytest.skip(f"PostgreSQL not reachable: {exc}")
    try:
        # A shop id that has no rows: every query must still be valid SQL.
        store_id = "00000000-0000-0000-0000-000000000000"
        for source in make_default_sources(conn):
            assert await source.fetch(store_id, datetime.now(IST)) == [], source.name
    finally:
        await conn.close()
