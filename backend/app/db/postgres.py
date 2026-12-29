"""PostgreSQL persistence adapter, asyncpg pool, and SQLAlchemy 2.x session management."""

from __future__ import annotations

from collections.abc import AsyncIterator
import copy
from dataclasses import dataclass
from datetime import date, datetime
import json
import re
from typing import Any, Iterable
from urllib.parse import urlparse
import uuid

import asyncpg
from fastapi import Request
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.core.config import get_settings

settings = get_settings()

# Module-level pool so both the app lifespan and service helpers see one instance.
_pool: asyncpg.Pool | None = None


def _json_default(value: Any) -> str:
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    return str(value)


def _get_field(document: dict[str, Any], field: str) -> Any:
    value: Any = document
    for part in field.split("."):
        if not isinstance(value, dict):
            return None
        value = value.get(part)
    return value


def _matches(document: dict[str, Any], query: dict[str, Any]) -> bool:
    for field, expected in query.items():
        if field == "$or":
            if not any(_matches(document, item) for item in expected):
                return False
            continue
        if field == "$and":
            if not all(_matches(document, item) for item in expected):
                return False
            continue
        actual = _get_field(document, field)
        if isinstance(expected, dict):
            for operator, operand in expected.items():
                if operator == "$options":
                    continue
                if operator == "$regex":
                    flags = re.IGNORECASE if expected.get("$options") == "i" else 0
                    if re.search(str(operand), str(actual or ""), flags) is None:
                        return False
                elif operator == "$gt" and not (actual is not None and actual > operand):
                    return False
                elif operator == "$gte" and not (actual is not None and actual >= operand):
                    return False
                elif operator == "$lt" and not (actual is not None and actual < operand):
                    return False
                elif operator == "$lte" and not (actual is not None and actual <= operand):
                    return False
                elif operator == "$ne" and actual == operand:
                    return False
                elif operator == "$in" and actual not in operand:
                    return False
                elif operator == "$nin" and actual in operand:
                    return False
        elif actual != expected:
            return False
    return True


def _apply_update(document: dict[str, Any], update: dict[str, Any], inserting: bool = False) -> dict[str, Any]:
    result = copy.deepcopy(document)
    for field, value in update.get("$set", {}).items():
        result[field] = value
    for field, value in update.get("$inc", {}).items():
        result[field] = (result.get(field) or 0) + value
    if inserting:
        for field, value in update.get("$setOnInsert", {}).items():
            result[field] = value
    if not any(key.startswith("$") for key in update):
        result.update(update)
    return result


@dataclass
class PostgresResult:
    value: Any = None
    upserted_id: Any = None


class PostgresCursor:
    def __init__(self, collection: "PostgresCollection", query: dict[str, Any] | None = None):
        self.collection = collection
        self.query = query
        self._rows: list[dict[str, Any]] | None = None
        self._sort_field: str | None = None
        self._sort_direction = 1
        self._skip = 0
        self._limit: int | None = None

    async def _ensure(self) -> None:
        if self._rows is None:
            documents = await self.collection._all()
            self._rows = [d for d in documents if not self.query or _matches(d, self.query)]
        if self._sort_field is not None:
            field = self._sort_field
            self._rows.sort(
                key=lambda row: (_get_field(row, field) is None, str(_get_field(row, field) or "")),
                reverse=self._sort_direction < 0,
            )
        if self._skip:
            self._rows = self._rows[self._skip :]
        if self._limit is not None:
            self._rows = self._rows[: self._limit]

    def skip(self, count: int) -> "PostgresCursor":
        self._skip = count
        return self

    def sort(self, field: str | list[tuple[str, int]], direction: int = 1) -> "PostgresCursor":
        if isinstance(field, list):
            if field:
                self._sort_field, self._sort_direction = field[0]
        else:
            self._sort_field = field
            self._sort_direction = direction
        return self

    def limit(self, count: int) -> "PostgresCursor":
        self._limit = count
        return self

    async def to_list(self, length: int | None = None) -> list[dict[str, Any]]:
        await self._ensure()
        rows = self._rows if length is None else self._rows[:length]
        return copy.deepcopy(rows)

    def __aiter__(self) -> AsyncIterator[dict[str, Any]]:
        async def _iterate() -> AsyncIterator[dict[str, Any]]:
            for row in await self.to_list():
                yield row

        return _iterate()


class PostgresCollection:
    def __init__(self, database: "PostgresDatabase", name: str):
        self.database = database
        self.name = name

    async def _all(self) -> list[dict[str, Any]]:
        rows = await self.database.pool.fetch(
            "SELECT payload FROM app_documents WHERE collection = $1",
            self.name,
        )
        documents: list[dict[str, Any]] = []
        for row in rows:
            payload = row["payload"]
            if isinstance(payload, str):
                payload = json.loads(payload)
            if not isinstance(payload, dict):
                raise TypeError(f"Invalid JSONB document in collection {self.name}")
            documents.append(dict(payload))
        return documents

    @staticmethod
    def _document_id(document: dict[str, Any]) -> str:
        return str(document.get("_id") or document.get("id") or uuid.uuid4())

    async def find_one(self, query: dict[str, Any]) -> dict[str, Any] | None:
        for document in await self._all():
            if _matches(document, query):
                return copy.deepcopy(document)
        return None

    def find(self, query: dict[str, Any] | None = None) -> PostgresCursor:
        return PostgresCursor(self, query)

    async def insert_one(self, document: dict[str, Any]) -> PostgresResult:
        payload = copy.deepcopy(document)
        document_id = self._document_id(payload)
        payload.setdefault("_id", document_id)
        try:
            await self.database.pool.execute(
                "INSERT INTO app_documents(collection, document_id, payload) VALUES ($1, $2, $3::jsonb)",
                self.name,
                document_id,
                json.dumps(payload, default=_json_default),
            )
        except asyncpg.UniqueViolationError as exc:
            raise ValueError(f"Duplicate document in {self.name}: {document_id}") from exc
        return PostgresResult(document_id)

    async def insert_many(self, documents: Iterable[dict[str, Any]]) -> None:
        for document in documents:
            await self.insert_one(document)

    async def update_one(self, query: dict[str, Any], update: dict[str, Any], upsert: bool = False) -> PostgresResult:
        existing = await self.find_one(query)
        if existing is None:
            if not upsert:
                return PostgresResult()
            base = {k: v for k, v in query.items() if not k.startswith("$") and not isinstance(v, dict)}
            res = await self.insert_one(_apply_update(base, update, inserting=True))
            return PostgresResult(value=res.value, upserted_id=res.value)
        updated = _apply_update(existing, update)
        document_id = self._document_id(existing)
        await self.database.pool.execute(
            "UPDATE app_documents SET payload = $1::jsonb, updated_at = now() WHERE collection = $2 AND document_id = $3",
            json.dumps(updated, default=_json_default), self.name, document_id,
        )
        return PostgresResult(document_id)

    async def find_one_and_update(self, query: dict[str, Any], update: dict[str, Any], **kwargs: Any) -> dict[str, Any] | None:
        existing = await self.find_one(query)
        if existing is None and kwargs.get("upsert"):
            base = {k: v for k, v in query.items() if not k.startswith("$") and not isinstance(v, dict)}
            existing = _apply_update(base, update, inserting=True)
            await self.insert_one(existing)
            return existing
        if existing is None:
            return None
        updated = _apply_update(existing, update)
        await self.update_one(query, {"$set": updated})
        return updated

    async def count_documents(self, query: dict[str, Any] | None = None) -> int:
        documents = await self._all()
        return sum(1 for d in documents if not query or _matches(d, query))

    async def delete_one(self, query: dict[str, Any]) -> PostgresResult:
        existing = await self.find_one(query)
        if existing is None:
            return PostgresResult()
        document_id = self._document_id(existing)
        await self.database.pool.execute(
            "DELETE FROM app_documents WHERE collection = $1 AND document_id = $2",
            self.name,
            document_id,
        )
        return PostgresResult(document_id)

    async def find_one_and_delete(self, query: dict[str, Any]) -> dict[str, Any] | None:
        existing = await self.find_one(query)
        if existing is None:
            return None
        await self.delete_one(query)
        return existing

    async def create_index(self, *args: Any, **kwargs: Any) -> str:
        return "ok"

    async def distinct(self, field: str, query: dict[str, Any] | None = None) -> list[Any]:
        documents = await self._all()
        values = {_get_field(d, field) for d in documents if not query or _matches(d, query)}
        return list(values)


class PostgresDatabase:
    def __init__(self, pool: asyncpg.Pool):
        self.pool = pool

    def __getitem__(self, name: str) -> PostgresCollection:
        return PostgresCollection(self, name)

    def __getattr__(self, name: str) -> PostgresCollection:
        if name.startswith("__"):
            raise AttributeError(name)
        return self[name]

    async def ping(self) -> None:
        await self.pool.fetchval("SELECT 1")

    async def close(self) -> None:
        await self.pool.close()


async def create_postgres_database(dsn: str) -> PostgresDatabase:
    pool = await asyncpg.create_pool(dsn=dsn, min_size=1, max_size=10, command_timeout=30)
    await pool.execute(
        """CREATE TABLE IF NOT EXISTS app_documents (
            collection TEXT NOT NULL,
            document_id TEXT NOT NULL,
            payload JSONB NOT NULL,
            created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
            updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
            PRIMARY KEY (collection, document_id)
        )"""
    )
    await pool.execute("CREATE INDEX IF NOT EXISTS app_documents_collection_idx ON app_documents(collection)")
    await pool.execute("CREATE INDEX IF NOT EXISTS app_documents_payload_gin_idx ON app_documents USING GIN(payload)")
    return PostgresDatabase(pool)


def normalize_database_url(database_url: str) -> str:
    url = database_url.strip()
    if url.startswith("postgresql://"):
        return "postgresql+asyncpg://" + url.removeprefix("postgresql://")
    if url.startswith("postgres://"):
        return "postgresql+asyncpg://" + url.removeprefix("postgres://")
    if url.startswith("postgresql+psycopg://"):
        return "postgresql+asyncpg://" + url.removeprefix("postgresql+psycopg://")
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


# ============================================================================
# Module 4: psycopg v3 connection pool helper
# ============================================================================

import sys
from psycopg_pool import ConnectionPool, AsyncConnectionPool


def normalize_pg_url(url: str) -> str:
    """Normalize SQLAlchemy dialect URLs (e.g. postgresql+asyncpg://) to standard postgresql://."""
    if url.startswith("postgresql+"):
        url = "postgresql://" + url.split("://", 1)[1]
    if url and "connect_timeout=" not in url:
        sep = "&" if "?" in url else "?"
        url = f"{url}{sep}connect_timeout=3"
    return url


class _AsyncCursorWrapper:
    def __init__(self, cur):
        self._cur = cur

    @property
    def description(self):
        return self._cur.description

    @property
    def rowcount(self) -> int:
        return self._cur.rowcount

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        import asyncio
        await asyncio.to_thread(self._cur.close)

    async def execute(self, sql: str, params: Any = None):
        import asyncio
        await asyncio.to_thread(self._cur.execute, sql, params)
        return self

    async def fetchone(self):
        import asyncio
        return await asyncio.to_thread(self._cur.fetchone)

    async def fetchall(self):
        import asyncio
        return await asyncio.to_thread(self._cur.fetchall)


class _AsyncTransactionWrapper:
    def __init__(self, conn):
        self._conn = conn

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        import asyncio
        if exc_type:
            await asyncio.to_thread(self._conn.rollback)
        else:
            await asyncio.to_thread(self._conn.commit)


class _AsyncConnWrapper:
    def __init__(self, conn):
        self._conn = conn

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        pass

    def cursor(self):
        return _AsyncCursorWrapper(self._conn.cursor())

    def transaction(self):
        return _AsyncTransactionWrapper(self._conn)

    async def execute(self, sql: str, params: Any = None):
        import asyncio
        # Wrapped, so its rows can be awaited as with psycopg's async connection.
        return _AsyncCursorWrapper(await asyncio.to_thread(self._conn.execute, sql, params))


class _AsyncPoolConnectionContext:
    def __init__(self, pool):
        self._pool = pool
        self._conn = None

    async def __aenter__(self):
        import asyncio
        self._conn = await asyncio.to_thread(self._pool.getconn)
        return _AsyncConnWrapper(self._conn)

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        import asyncio
        if self._conn is None:
            return
        # Like psycopg's async pool: keep the work when the block ends well,
        # undo it when it fails.
        try:
            await asyncio.to_thread(self._conn.rollback if exc_type else self._conn.commit)
        finally:
            await asyncio.to_thread(self._pool.putconn, self._conn)


class ThreadSafePgPool:
    """Universal thread-pool backed async pool adapter.
    
    Guarantees full compatibility across Windows ProactorEventLoop and Unix event loops
    without psycopg selector event-loop restriction.
    """
    def __init__(self, conninfo: str, min_size: int = 2, max_size: int = 10):
        self._pool = ConnectionPool(conninfo, min_size=min_size, max_size=max_size, open=False)

    async def open(self, wait: bool = False):
        import asyncio
        await asyncio.to_thread(self._pool.open, wait)

    async def close(self):
        import asyncio
        await asyncio.to_thread(self._pool.close)

    def connection(self):
        return _AsyncPoolConnectionContext(self._pool)


async def create_pg_pool(conninfo: str) -> Any:
    """Create and open an async PostgreSQL connection pool."""
    clean_conninfo = normalize_pg_url(conninfo.strip())
    if sys.platform == "win32":
        pool = ThreadSafePgPool(clean_conninfo, min_size=2, max_size=10)
    else:
        pool = AsyncConnectionPool(clean_conninfo, min_size=2, max_size=10, open=False)
    await pool.open(wait=False)
    return pool


async def close_pg_pool(pool: Optional[Any]) -> None:
    """Gracefully close the pool if it is open."""
    if pool is not None:
        await pool.close()

