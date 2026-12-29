"""The Windows database adapter behaves like psycopg's own async pool.

It is used on Windows only, so a gap here breaks the app there and nowhere
else. No database is needed: a stand-in records what the adapter asks for.
"""

from __future__ import annotations

import asyncio
from typing import Any

import pytest

from app.db.postgres import _AsyncPoolConnectionContext


class FakeCursor:
    rowcount = 1

    def execute(self, sql: str, params: Any = None) -> "FakeCursor":
        return self

    def fetchone(self) -> tuple[str]:
        return ("row",)

    def fetchall(self) -> list[tuple[str]]:
        return [("row",)]

    def close(self) -> None:
        pass


class FakeConnection:
    def __init__(self) -> None:
        self.calls: list[str] = []

    def execute(self, sql: str, params: Any = None) -> FakeCursor:
        return FakeCursor()

    def cursor(self) -> FakeCursor:
        return FakeCursor()

    def commit(self) -> None:
        self.calls.append("commit")

    def rollback(self) -> None:
        self.calls.append("rollback")


class FakePool:
    def __init__(self) -> None:
        self.conn = FakeConnection()

    def getconn(self) -> FakeConnection:
        return self.conn

    def putconn(self, conn: FakeConnection) -> None:
        conn.calls.append("returned")


def test_rows_from_execute_can_be_awaited():
    async def run() -> None:
        async with _AsyncPoolConnectionContext(FakePool()) as conn:
            saved = await conn.execute("SELECT 1")
            assert saved.rowcount == 1
            assert await saved.fetchone() == ("row",)
            assert await saved.fetchall() == [("row",)]
            async with conn.cursor() as cur:
                assert await (await cur.execute("SELECT 1")).fetchone() == ("row",)

    asyncio.run(run())


def test_work_is_kept_when_the_block_ends_well():
    pool = FakePool()

    async def run() -> None:
        async with _AsyncPoolConnectionContext(pool) as conn:
            await conn.execute("INSERT")

    asyncio.run(run())
    assert pool.conn.calls == ["commit", "returned"]


def test_work_is_undone_when_the_block_fails():
    pool = FakePool()

    async def run() -> None:
        async with _AsyncPoolConnectionContext(pool) as conn:
            await conn.execute("INSERT")
            raise ValueError("stop")

    with pytest.raises(ValueError):
        asyncio.run(run())
    assert pool.conn.calls == ["rollback", "returned"]
