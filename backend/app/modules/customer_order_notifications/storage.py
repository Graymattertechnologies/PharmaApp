"""Persistence for special orders, their items and the notifications sent.

Follows ``udhaar_credit_payments/reminder_storage.py``: a storage class bound to
the request's ``AsyncSession`` (opened inside ``session.begin()`` by
``app.db.postgres.get_db_session``) plus a FastAPI dependency.

Idempotent inserts use a SAVEPOINT and re-read on ``IntegrityError`` instead of
the PostgreSQL-only ``ON CONFLICT`` so the same code runs on SQLite in tests.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any
from uuid import uuid4

from fastapi import Depends, Request
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.postgres import get_db_session
from app.modules.customer_order_notifications.models import (
    SpecialOrder,
    SpecialOrderItem,
    SpecialOrderMessage,
)
from app.modules.customers_refills_prescriptions.dependencies import ApiError


def _item_out(row: SpecialOrderItem) -> dict[str, Any]:
    return {
        "id": row.id,
        "medicine_id": row.medicine_id,
        "medicine_name": row.medicine_name,
        "quantity": row.quantity,
        "unit": row.unit,
        "status": row.status,
        "eta_days": row.eta_days,
        "expected_date": row.expected_date,
        "delay_note": row.delay_note,
    }


def _message_out(row: SpecialOrderMessage) -> dict[str, Any]:
    return {
        "id": row.id,
        "order_id": row.order_id,
        "customer_id": row.customer_id,
        "kind": row.kind,
        "language": row.language,
        "message": row.message,
        "channel": row.channel,
        "status": row.status,
        "sent_by": row.sent_by,
        "sent_at": row.sent_at,
    }


class PostgresSpecialOrderStorage:
    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    # ---- orders -------------------------------------------------------

    async def _order_out(self, row: SpecialOrder) -> dict[str, Any]:
        items = (await self._session.scalars(
            select(SpecialOrderItem)
            .where(SpecialOrderItem.store_id == row.store_id, SpecialOrderItem.order_id == row.id)
            .order_by(SpecialOrderItem.position)
        )).all()
        last = await self._session.scalar(
            select(SpecialOrderMessage)
            .where(SpecialOrderMessage.store_id == row.store_id, SpecialOrderMessage.order_id == row.id)
            .order_by(SpecialOrderMessage.sent_at.desc())
            .limit(1)
        )
        return {
            "id": row.id,
            "store_id": row.store_id,
            "customer_id": row.customer_id,
            "status": row.status,
            "po_ref": row.po_ref,
            "note": row.note,
            "created_by": row.created_by,
            "created_at": row.created_at,
            "updated_at": row.updated_at,
            "request_hash": row.request_hash,
            "items": [_item_out(item) for item in items],
            "last_message_kind": last.kind if last is not None else None,
            "last_message_at": last.sent_at if last is not None else None,
        }

    async def _order_row(self, store_id: str, order_id: str, *, lock: bool = False) -> SpecialOrder | None:
        statement = select(SpecialOrder).where(SpecialOrder.store_id == store_id, SpecialOrder.id == order_id)
        if lock:
            statement = statement.with_for_update()
        return await self._session.scalar(statement)

    async def get_order_by_key(self, store_id: str, key: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(SpecialOrder).where(
            SpecialOrder.store_id == store_id, SpecialOrder.idempotency_key == key,
        ))
        return await self._order_out(row) if row is not None else None

    async def get_order(self, store_id: str, order_id: str) -> dict[str, Any] | None:
        row = await self._order_row(store_id, order_id)
        return await self._order_out(row) if row is not None else None

    async def list_orders(
        self, store_id: str, *, status: str | None = None, customer_id: str | None = None,
    ) -> list[dict[str, Any]]:
        statement = select(SpecialOrder).where(SpecialOrder.store_id == store_id)
        if status:
            statement = statement.where(SpecialOrder.status == status)
        if customer_id:
            statement = statement.where(SpecialOrder.customer_id == customer_id)
        rows = (await self._session.scalars(statement.order_by(SpecialOrder.created_at.desc()))).all()
        return [await self._order_out(row) for row in rows]

    async def create_order(
        self,
        *,
        store_id: str,
        customer_id: str,
        po_ref: str | None,
        note: str | None,
        items: list[dict[str, Any]],
        actor_id: str,
        key: str,
        request_hash: str,
        now: datetime,
    ) -> dict[str, Any]:
        order_id = uuid4().hex
        try:
            async with self._session.begin_nested():
                self._session.add(SpecialOrder(
                    id=order_id, store_id=store_id, customer_id=customer_id, status="ordered",
                    po_ref=po_ref, note=note, created_by=actor_id, idempotency_key=key,
                    request_hash=request_hash, created_at=now, updated_at=now,
                ))
                await self._session.flush()
                for position, item in enumerate(items):
                    self._session.add(SpecialOrderItem(
                        id=uuid4().hex, store_id=store_id, order_id=order_id, position=position,
                        medicine_id=item.get("medicine_id"), medicine_name=item["medicine_name"],
                        quantity=item["quantity"], unit=item["unit"], status="ordered",
                        created_at=now, updated_at=now,
                    ))
                await self._session.flush()
        except IntegrityError:
            existing = await self.get_order_by_key(store_id, key)
            if existing is None or existing["request_hash"] != request_hash:
                raise ApiError(409, "Idempotency key reused for another order", "IDEMPOTENCY_KEY_REUSED")
            return existing
        created = await self.get_order(store_id, order_id)
        assert created is not None
        return created

    async def update_order(
        self, store_id: str, order_id: str, changes: dict[str, Any], now: datetime,
    ) -> dict[str, Any] | None:
        row = await self._order_row(store_id, order_id, lock=True)
        if row is None:
            return None
        for field, value in changes.items():
            setattr(row, field, value)
        row.updated_at = now
        await self._session.flush()
        return await self._order_out(row)

    async def update_item(
        self, store_id: str, order_id: str, item_id: str, changes: dict[str, Any], now: datetime,
    ) -> dict[str, Any] | None:
        row = await self._session.scalar(select(SpecialOrderItem).where(
            SpecialOrderItem.store_id == store_id,
            SpecialOrderItem.order_id == order_id,
            SpecialOrderItem.id == item_id,
        ))
        if row is None:
            return None
        for field, value in changes.items():
            setattr(row, field, value)
        row.updated_at = now
        order = await self._order_row(store_id, order_id)
        if order is not None:
            order.updated_at = now
        await self._session.flush()
        return _item_out(row)

    # ---- messages -----------------------------------------------------

    async def get_message_by_key(self, store_id: str, key: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(SpecialOrderMessage).where(
            SpecialOrderMessage.store_id == store_id, SpecialOrderMessage.idempotency_key == key,
        ))
        return _message_out(row) if row is not None else None

    async def record_message(
        self,
        *,
        store_id: str,
        order_id: str,
        customer_id: str,
        kind: str,
        language: str,
        text: str,
        actor_id: str,
        key: str,
        now: datetime,
        new_status: str | None,
    ) -> dict[str, Any]:
        """Store the sent text and (optionally) advance the order status atomically."""
        message_id = uuid4().hex
        try:
            async with self._session.begin_nested():
                self._session.add(SpecialOrderMessage(
                    id=message_id, store_id=store_id, order_id=order_id, customer_id=customer_id,
                    kind=kind, language=language, message=text, channel="whatsapp_click_to_chat",
                    status="sent_manual", sent_by=actor_id, sent_at=now, idempotency_key=key,
                ))
                await self._session.flush()
        except IntegrityError:
            existing = await self.get_message_by_key(store_id, key)
            if (
                existing is None
                or existing["order_id"] != order_id
                or existing["kind"] != kind
                or existing["message"] != text
            ):
                raise ApiError(409, "Idempotency key reused for another message", "IDEMPOTENCY_KEY_REUSED")
            return existing
        if new_status is not None:
            order = await self._order_row(store_id, order_id, lock=True)
            if order is not None:
                order.status = new_status
                order.updated_at = now
                await self._session.flush()
        row = await self._session.scalar(select(SpecialOrderMessage).where(SpecialOrderMessage.id == message_id))
        assert row is not None
        return _message_out(row)

    async def list_messages(self, store_id: str, order_id: str) -> list[dict[str, Any]]:
        rows = (await self._session.scalars(
            select(SpecialOrderMessage)
            .where(SpecialOrderMessage.store_id == store_id, SpecialOrderMessage.order_id == order_id)
            .order_by(SpecialOrderMessage.sent_at.desc())
        )).all()
        return [_message_out(row) for row in rows]


async def get_special_order_storage(
    request: Request,
    session: AsyncSession | None = Depends(get_db_session),
) -> PostgresSpecialOrderStorage:
    if getattr(request.app.state, "database_backend", "postgresql") != "postgresql" or session is None:
        raise ApiError(503, "PostgreSQL is not configured", "DATABASE_NOT_CONFIGURED")
    return PostgresSpecialOrderStorage(session)
