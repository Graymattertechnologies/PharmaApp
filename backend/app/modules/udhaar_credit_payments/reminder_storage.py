"""Persistence for manual Udhaar WhatsApp reminder confirmations."""

from __future__ import annotations

from datetime import datetime
from typing import Any
from uuid import uuid4

from fastapi import Depends, Request
from pymongo.errors import DuplicateKeyError
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import UdhaarReminderLog
from app.db.postgres import get_db_session
from app.modules.customers_refills_prescriptions.dependencies import ApiError


class MongoUdhaarReminderStorage:
    def __init__(self, db: Any) -> None:
        self._logs = db["udhaar_reminder_log"]

    async def ensure_indexes(self) -> None:
        await self._logs.create_index(
            [("store_id", 1), ("idempotency_key", 1)],
            unique=True,
            name="udhaar_reminder_store_key_unique",
        )
        await self._logs.create_index(
            [("store_id", 1), ("customer_id", 1), ("sent_at", -1)],
            name="udhaar_reminder_store_customer_sent",
        )

    async def get_by_key(self, store_id: str, key: str) -> dict[str, Any] | None:
        row = await self._logs.find_one({"store_id": store_id, "idempotency_key": key})
        if row is None:
            return None
        return {
            "id": row["_id"],
            "customer_id": row["customer_id"],
            "amount_at_send": float(row["amount_at_send"]),
            "sent_at": row["sent_at"],
        }

    async def create(
        self, store_id: str, customer_id: str, amount: float, sent_at: datetime, key: str
    ) -> dict[str, Any]:
        row = {
            "_id": uuid4().hex,
            "store_id": store_id,
            "customer_id": customer_id,
            "amount_at_send": round(amount, 2),
            "sent_at": sent_at,
            "idempotency_key": key,
        }
        try:
            await self._logs.insert_one(row)
        except DuplicateKeyError:
            existing = await self.get_by_key(store_id, key)
            if existing is None or existing["customer_id"] != customer_id:
                raise ApiError(409, "Idempotency key reused for another reminder", "IDEMPOTENCY_KEY_REUSED")
            return existing
        return {"id": row["_id"], "customer_id": customer_id, "amount_at_send": row["amount_at_send"], "sent_at": sent_at}

    async def latest_by_customer(self, store_id: str) -> list[dict[str, Any]]:
        cursor = self._logs.aggregate([
            {"$match": {"store_id": store_id}},
            {"$sort": {"sent_at": -1}},
            {"$group": {"_id": "$customer_id", "sent_at": {"$first": "$sent_at"}}},
        ])
        return [
            {"customer_id": row["_id"], "sent_at": row["sent_at"]}
            async for row in cursor
        ]


class PostgresUdhaarReminderStorage:
    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    @staticmethod
    def _out(row: UdhaarReminderLog) -> dict[str, Any]:
        return {
            "id": row.id,
            "customer_id": row.customer_id,
            "amount_at_send": float(row.amount_at_send),
            "sent_at": row.sent_at,
        }

    async def get_by_key(self, store_id: str, key: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(UdhaarReminderLog).where(
            UdhaarReminderLog.store_id == store_id,
            UdhaarReminderLog.idempotency_key == key,
        ))
        return self._out(row) if row is not None else None

    async def create(
        self, store_id: str, customer_id: str, amount: float, sent_at: datetime, key: str
    ) -> dict[str, Any]:
        reminder_id = uuid4().hex
        statement = insert(UdhaarReminderLog).values(
            id=reminder_id,
            store_id=store_id,
            customer_id=customer_id,
            amount_at_send=round(amount, 2),
            sent_at=sent_at,
            idempotency_key=key,
        ).on_conflict_do_nothing(index_elements=["store_id", "idempotency_key"])
        inserted_id = await self._session.scalar(statement.returning(UdhaarReminderLog.id))
        if inserted_id is None:
            existing = await self.get_by_key(store_id, key)
            if existing is None or existing["customer_id"] != customer_id:
                raise ApiError(409, "Idempotency key reused for another reminder", "IDEMPOTENCY_KEY_REUSED")
            return existing
        return {
            "id": reminder_id,
            "customer_id": customer_id,
            "amount_at_send": round(amount, 2),
            "sent_at": sent_at,
        }

    async def latest_by_customer(self, store_id: str) -> list[dict[str, Any]]:
        rows = (await self._session.execute(
            select(UdhaarReminderLog.customer_id, func.max(UdhaarReminderLog.sent_at))
            .where(UdhaarReminderLog.store_id == store_id)
            .group_by(UdhaarReminderLog.customer_id)
        )).all()
        return [{"customer_id": customer_id, "sent_at": sent_at} for customer_id, sent_at in rows]


async def get_udhaar_reminder_storage(
    request: Request,
    session: AsyncSession | None = Depends(get_db_session),
) -> MongoUdhaarReminderStorage | PostgresUdhaarReminderStorage:
    if getattr(request.app.state, "database_backend", "mongodb") == "postgresql":
        if session is None:
            raise ApiError(503, "PostgreSQL is not configured", "DATABASE_NOT_CONFIGURED")
        return PostgresUdhaarReminderStorage(session)
    storage = getattr(request.app.state, "udhaar_reminder_storage", None)
    if storage is None:
        db = getattr(request.app.state, "db", None)
        if db is None:
            raise ApiError(503, "MongoDB is not configured", "DATABASE_NOT_CONFIGURED")
        storage = MongoUdhaarReminderStorage(db)
        request.app.state.udhaar_reminder_storage = storage
    return storage
