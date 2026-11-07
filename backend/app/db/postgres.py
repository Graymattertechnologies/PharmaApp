"""SQLAlchemy 2.x async database primitives for the optional PostgreSQL backend."""

from collections.abc import AsyncIterator

from fastapi import HTTPException, Request
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine


def normalize_database_url(database_url: str) -> str:
    url = database_url.strip()
    if url.startswith("postgresql://"):
        return "postgresql+psycopg://" + url.removeprefix("postgresql://")
    if url.startswith("postgres://"):
        return "postgresql+psycopg://" + url.removeprefix("postgres://")
    return url


def create_engine_and_sessionmaker(database_url: str):
    if not database_url.strip():
        raise RuntimeError("DATABASE_URL must be set when DATABASE_BACKEND=postgresql")
    # Permit a standard PostgreSQL URL while selecting psycopg's async driver.
    url = normalize_database_url(database_url)
    engine = create_async_engine(url, pool_pre_ping=True)
    return engine, async_sessionmaker(engine, expire_on_commit=False)


async def get_db_session(request: Request) -> AsyncIterator[AsyncSession | None]:
    if getattr(request.app.state, "database_backend", "mongodb") != "postgresql":
        yield None
        return
    factory: async_sessionmaker[AsyncSession] | None = getattr(
        request.app.state, "sql_sessionmaker", None
    )
    if factory is None:
        # Keep dependency injection usable in standalone/unit-test deployments.
        # Persistence dependencies return a stable 503 when they actually need
        # a database session.
        yield None
        return
    async with factory() as session:
        async with session.begin():
            yield session
