"""PostgreSQL implementation of the customer/refill repository contract."""

from __future__ import annotations

from datetime import date, datetime, timezone
from typing import Any

from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import Customer, IdempotencyKey, Prescription, Refill, ReminderEvent, ReminderLog
from app.modules.customers_refills_prescriptions.repository import Repository


def _datetime(value: Any) -> datetime | None:
    if value is None or isinstance(value, datetime):
        if isinstance(value, datetime) and value.tzinfo is None:
            return value.replace(tzinfo=timezone.utc)
        return value
    parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _date(value: Any) -> date | None:
    if value is None or isinstance(value, date) and not isinstance(value, datetime):
        return value
    if isinstance(value, datetime):
        return value.date()
    return date.fromisoformat(str(value))


def _out(row: Any) -> dict[str, Any]:
    result = {column.key: getattr(row, column.key) for column in row.__table__.columns}
    result["_id"] = result.pop("id")
    for key, value in result.items():
        if isinstance(value, (date, datetime)):
            result[key] = value.isoformat()
        elif value.__class__.__name__ == "Decimal":
            result[key] = float(value)
    return result


class PostgresRepository(Repository):
    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def insert_customer(self, doc: dict[str, Any]) -> dict[str, Any]:
        row = Customer(
            id=doc["_id"], store_id=doc["store_id"], name=doc["name"],
            honorific=doc["honorific"], mobile=doc.get("mobile"),
            whatsapp_same=doc["whatsapp_same"], reminder_language=doc["reminder_language"],
            whatsapp_consent=doc["whatsapp_consent"], delivers_to_home=doc["delivers_to_home"],
            address=doc.get("address"),
            house_no=doc.get("house_no"),
            street_area=doc.get("street_area"),
            village_town=doc.get("village_town"),
            city=doc.get("city"),
            pin_code=doc.get("pin_code"),
            landmark=doc.get("landmark"),
            notes=doc.get("notes"),
            opening_udhaar_balance=doc["opening_udhaar_balance"], archived=doc.get("archived", False),
            archived_at=_datetime(doc.get("archived_at")),
            created_at=_datetime(doc["created_at"]), updated_at=_datetime(doc["updated_at"]),
        )
        self._session.add(row)
        await self._session.flush()
        return _out(row)

    async def get_customer(self, store_id: str, customer_id: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(Customer).where(Customer.id == customer_id, Customer.store_id == store_id))
        return None if row is None else _out(row)

    async def find_customer_by_mobile(self, store_id: str, mobile: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(Customer).where(Customer.store_id == store_id, Customer.mobile == mobile))
        return None if row is None else _out(row)

    async def list_customers(self, store_id: str, search: str | None = None) -> list[dict[str, Any]]:
        statement = select(Customer).where(Customer.store_id == store_id, Customer.archived.is_(False))
        if search:
            # Match the former Mongo regex behavior: case-insensitive name, raw
            # digit/mobile regex. PostgreSQL's POSIX regex operators are used.
            statement = statement.where(
                Customer.name.op("~*")(search) | Customer.mobile.op("~")(search)
            )
        statement = statement.order_by(Customer.created_at.asc())
        return [_out(row) for row in (await self._session.scalars(statement)).all()]

    async def update_customer(self, store_id: str, customer_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        row = await self._session.scalar(select(Customer).where(Customer.id == customer_id, Customer.store_id == store_id).with_for_update())
        if row is None:
            return None
        allowed = {column.key for column in Customer.__table__.columns} - {"id", "store_id"}
        for key, value in updates.items():
            if key in allowed:
                setattr(row, key, _datetime(value) if key.endswith("_at") else value)
        await self._session.flush()
        return _out(row)

    async def insert_refill(self, doc: dict[str, Any]) -> dict[str, Any]:
        row = Refill(
            id=doc["_id"], store_id=doc["store_id"], customer_id=doc["customer_id"],
            medicine_id=doc["medicine_id"], medicine_name=doc["medicine_name"],
            quantity=doc["quantity"], unit=doc["unit"], repeat_days=doc["repeat_days"],
            first_due_date=_date(doc["first_due_date"]), next_due_date=_date(doc["next_due_date"]),
            remind_offset=doc["remind_offset"], status=doc["status"],
            reminder_send_count=doc.get("reminder_send_count", 0),
            reminder_last_sent_at=_datetime(doc.get("reminder_last_sent_at")),
            reminder_next_send_at=_datetime(doc.get("reminder_next_send_at")),
            delivery_count=doc.get("delivery_count", 0),
            created_at=_datetime(doc["created_at"]), updated_at=_datetime(doc["updated_at"]),
        )
        self._session.add(row)
        await self._session.flush()
        return _out(row)

    async def get_refill(self, store_id: str, refill_id: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(Refill).where(Refill.id == refill_id, Refill.store_id == store_id))
        return None if row is None else _out(row)

    async def list_refills(self, store_id: str, customer_id: str | None = None) -> list[dict[str, Any]]:
        statement = select(Refill).where(Refill.store_id == store_id)
        if customer_id is not None:
            statement = statement.where(Refill.customer_id == customer_id)
        statement = statement.order_by(Refill.next_due_date.asc())
        return [_out(row) for row in (await self._session.scalars(statement)).all()]

    async def update_refill(self, store_id: str, refill_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        row = await self._session.scalar(select(Refill).where(Refill.id == refill_id, Refill.store_id == store_id).with_for_update())
        if row is None:
            return None
        allowed = {column.key for column in Refill.__table__.columns} - {"id", "store_id", "customer_id"}
        for key, value in updates.items():
            if key not in allowed:
                continue
            if key in {"first_due_date", "next_due_date"}:
                value = _date(value)
            elif key.endswith("_at"):
                value = _datetime(value)
            setattr(row, key, value)
        await self._session.flush()
        return _out(row)

    async def insert_reminder_event(self, doc: dict[str, Any]) -> dict[str, Any]:
        row = ReminderEvent(
            id=doc["_id"], store_id=doc["store_id"], refill_id=doc["refill_id"],
            customer_id=doc["customer_id"], channel=doc["channel"], language=doc["language"],
            message=doc.get("message"), message_id=doc.get("message_id"), status=doc["status"],
            sent_at=_datetime(doc["sent_at"]), idempotency_key=doc.get("idempotency_key"),
            created_at=_datetime(doc["created_at"]), updated_at=_datetime(doc["updated_at"]),
        )
        self._session.add(row)
        await self._session.flush()
        return _out(row)

    async def insert_reminder_log(self, doc: dict[str, Any]) -> dict[str, Any]:
        row = ReminderLog(
            id=doc["_id"], store_id=doc["store_id"], customer_id=doc["customer_id"],
            refill_ids=doc["refill_ids"], language=doc["language"], sent_at=_datetime(doc["sent_at"]),
            idempotency_key=doc["idempotency_key"], created_at=_datetime(doc["created_at"]),
            updated_at=_datetime(doc["updated_at"]),
        )
        self._session.add(row)
        await self._session.flush()
        return _out(row)

    async def list_reminder_events(self, store_id: str, refill_id: str) -> list[dict[str, Any]]:
        statement = select(ReminderEvent).where(ReminderEvent.store_id == store_id, ReminderEvent.refill_id == refill_id).order_by(ReminderEvent.sent_at.asc())
        return [_out(row) for row in (await self._session.scalars(statement)).all()]

    async def insert_prescription(self, doc: dict[str, Any]) -> dict[str, Any]:
        row = Prescription(
            id=doc["_id"], store_id=doc["store_id"], customer_id=doc["customer_id"],
            notes=doc.get("notes"), photo_ref=doc.get("photo_ref"),
            photo_upload_enabled=doc.get("photo_upload_enabled", False), status=doc["status"],
            created_at=_datetime(doc["created_at"]), updated_at=_datetime(doc["updated_at"]),
        )
        self._session.add(row)
        await self._session.flush()
        return _out(row)

    async def save_prescription_photo(self, doc: dict[str, Any]) -> dict[str, Any]:
        statement = select(Prescription).where(
            Prescription.store_id == doc["store_id"],
            Prescription.customer_id == doc["customer_id"],
        ).order_by(Prescription.created_at.desc(), Prescription.id.desc()).limit(1)
        row = await self._session.scalar(statement)
        if row is None:
            row = Prescription(
                id=doc["_id"], store_id=doc["store_id"], customer_id=doc["customer_id"],
                notes=doc.get("notes"), photo_ref=doc["photo_ref"], photo_upload_enabled=True,
                status="uploaded", created_at=_datetime(doc["created_at"]),
                updated_at=_datetime(doc["updated_at"]),
            )
            self._session.add(row)
        else:
            row.photo_ref = doc["photo_ref"]
            row.photo_upload_enabled = True
            row.status = "uploaded"
            row.updated_at = _datetime(doc["updated_at"])
        await self._session.flush()
        return _out(row)

    async def list_prescriptions(self, store_id: str, customer_id: str) -> list[dict[str, Any]]:
        statement = select(Prescription).where(Prescription.store_id == store_id, Prescription.customer_id == customer_id).order_by(Prescription.created_at.asc())
        return [_out(row) for row in (await self._session.scalars(statement)).all()]

    async def delete_prescription(self, store_id: str, customer_id: str, prescription_id: str) -> dict[str, Any] | None:
        statement = select(Prescription).where(
            Prescription.id == prescription_id,
            Prescription.store_id == store_id,
            Prescription.customer_id == customer_id,
        )
        row = await self._session.scalar(statement)
        if row is None:
            return None
        deleted = _out(row)
        await self._session.delete(row)
        await self._session.flush()
        return deleted

    async def get_idempotent(self, store_id: str, scope: str, key: str) -> dict[str, Any] | None:
        row = await self._session.scalar(select(IdempotencyKey).where(
            IdempotencyKey.store_id == store_id, IdempotencyKey.scope == scope, IdempotencyKey.key == key
        ))
        return None if row is None else _out(row)

    async def save_idempotent(self, doc: dict[str, Any]) -> None:
        statement = insert(IdempotencyKey).values(
            id=doc["_id"], store_id=doc["store_id"], scope=doc["scope"], key=doc["key"],
            request_hash=doc["request_hash"], response=doc["response"],
            created_at=_datetime(doc["created_at"]), updated_at=_datetime(doc["updated_at"]),
        ).on_conflict_do_nothing(constraint="uq_idempotency_store_scope_key")
        await self._session.execute(statement)
