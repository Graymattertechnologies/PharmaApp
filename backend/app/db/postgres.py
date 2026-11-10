"""PostgreSQL database connection, asyncpg pool, and SQLAlchemy 2.x session management."""

from collections.abc import AsyncIterator
import json
from typing import Any
from urllib.parse import urlparse

import asyncpg
from fastapi import Request
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.core.config import get_settings

settings = get_settings()

# Module-level pool so both the app lifespan and service helpers see one instance.
_pool: asyncpg.Pool | None = None


def normalize_database_url(database_url: str) -> str:
    url = database_url.strip()
    if url.startswith("postgresql://"):
        return "postgresql+psycopg://" + url.removeprefix("postgresql://")
    if url.startswith("postgres://"):
        return "postgresql+psycopg://" + url.removeprefix("postgres://")
    if url.startswith("postgresql+asyncpg://"):
        return "postgresql+psycopg://" + url.removeprefix("postgresql+asyncpg://")
    return url


def create_engine_and_sessionmaker(database_url: str):
    if not database_url.strip():
        raise RuntimeError("DATABASE_URL must be set when DATABASE_BACKEND=postgresql")
    url = normalize_database_url(database_url)
    engine = create_async_engine(url, pool_pre_ping=True)
    return engine, async_sessionmaker(engine, expire_on_commit=False)


async def get_db_session(request: Request) -> AsyncIterator[AsyncSession | None]:
    if getattr(request.app.state, "database_backend", "postgresql") != "postgresql":
        yield None
        return
    factory: async_sessionmaker[AsyncSession] | None = getattr(
        request.app.state, "sql_sessionmaker", None
    )
    if factory is None:
        yield None
        return
    async with factory() as session:
        async with session.begin():
            yield session


def database_name(dsn: str) -> str:
    """Extract dbname from the DSN for the /ready endpoint."""
    path = urlparse(dsn).path.lstrip("/")
    return path.partition("?")[0] or "postgres"


async def create_pool(dsn: str) -> asyncpg.Pool:
    """Create the connection pool. Created inside lifespan because it is async."""
    normalized = (
        "postgresql://" + dsn[len("postgresql+asyncpg://"):]
        if dsn.startswith("postgresql+asyncpg://")
        else (
            "postgresql://" + dsn[len("postgresql+psycopg://"):]
            if dsn.startswith("postgresql+psycopg://")
            else dsn
        )
    )
    return await asyncpg.create_pool(normalized, min_size=1, max_size=10)


async def _init_connection(conn: asyncpg.Connection) -> None:
    """Decode json/jsonb columns straight into Python objects."""
    await conn.set_type_codec(
        "jsonb",
        encoder=json.dumps,
        decoder=json.loads,
        schema="pg_catalog",
    )


async def create_postgres_pool() -> asyncpg.Pool:
    """Create a PostgreSQL connection pool and remember it for the process."""
    global _pool
    dsn = getattr(settings, "asyncpg_url", settings.DATABASE_URL)
    _pool = await asyncpg.create_pool(
        dsn,
        min_size=1,
        max_size=20,
        command_timeout=15,
        init=_init_connection,
    )
    return _pool


async def get_postgres_pool() -> asyncpg.Pool | None:
    """Get the existing PostgreSQL pool, or None if not initialized."""
    return _pool


async def close_postgres_pool() -> None:
    """Close the PostgreSQL connection pool."""
    global _pool
    if _pool is not None:
        await _pool.close()
        _pool = None


async def get_pg_connection(db: Any = None) -> asyncpg.Pool:
    """Resolve the PostgreSQL pool for a request or for a service helper."""
    if isinstance(db, asyncpg.Pool):
        return db

    state = getattr(getattr(db, "app", None), "state", None)
    request_pool = getattr(state, "pg_pool", None) if state is not None else None
    if request_pool is not None:
        return request_pool

    if _pool is None:
        raise RuntimeError(
            "PostgreSQL connection pool is not initialized. "
            "Set DATABASE_URL and start the app through app.main:app."
        )
    return _pool
