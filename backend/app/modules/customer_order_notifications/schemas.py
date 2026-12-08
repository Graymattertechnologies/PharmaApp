from __future__ import annotations

from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, Field, field_validator

MessageKind = Literal["order_placed", "eta_update", "ready_to_collect"]
Language = Literal["te", "en"]
OrderStatus = Literal["ordered", "eta_shared", "ready", "collected", "cancelled"]
ItemStatus = Literal["ordered", "arrived", "verified", "delayed", "collected", "cancelled"]
# Statuses the pharmacist can set on a medicine; "collected" is set only by the collect action.
EditableItemStatus = Literal["ordered", "arrived", "verified", "delayed", "cancelled"]


def _strip_or_none(value: str | None) -> str | None:
    if value is None:
        return None
    value = value.strip()
    return value or None


class SpecialOrderItemIn(BaseModel):
    medicine_id: str | None = Field(default=None, max_length=64)
    medicine_name: str = Field(min_length=1, max_length=120)
    quantity: int = Field(gt=0, le=10000)
    unit: str = Field(default="strip", min_length=1, max_length=24)

    @field_validator("medicine_name", "unit")
    @classmethod
    def _required_text(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("must not be blank")
        return value

    @field_validator("medicine_id")
    @classmethod
    def _optional_id(cls, value: str | None) -> str | None:
        return _strip_or_none(value)


class SpecialOrderCreate(BaseModel):
    customer_id: str = Field(min_length=1, max_length=64)
    po_ref: str | None = Field(default=None, max_length=64)
    note: str | None = Field(default=None, max_length=500)
    items: list[SpecialOrderItemIn] = Field(min_length=1, max_length=50)

    @field_validator("po_ref", "note")
    @classmethod
    def _optional_text(cls, value: str | None) -> str | None:
        return _strip_or_none(value)


class SpecialOrderUpdate(BaseModel):
    po_ref: str | None = Field(default=None, max_length=64)
    note: str | None = Field(default=None, max_length=500)
    status: Literal["collected", "cancelled"] | None = None

    @field_validator("po_ref", "note")
    @classmethod
    def _optional_text(cls, value: str | None) -> str | None:
        return _strip_or_none(value)


class SpecialOrderItemUpdate(BaseModel):
    status: EditableItemStatus | None = None
    eta_days: int | None = Field(default=None, ge=0, le=365)
    delay_note: str | None = Field(default=None, max_length=240)

    @field_validator("delay_note")
    @classmethod
    def _optional_text(cls, value: str | None) -> str | None:
        return _strip_or_none(value)


class SpecialOrderCollect(BaseModel):
    """Medicines handed to the customer. Omit ``item_ids`` to hand over every verified medicine."""

    item_ids: list[str] | None = Field(default=None, min_length=1, max_length=50)


class SpecialOrderItemOut(BaseModel):
    id: str
    medicine_id: str | None
    medicine_name: str
    quantity: int
    unit: str
    status: ItemStatus
    eta_days: int | None
    expected_date: date | None
    delay_note: str | None


class SpecialOrderOut(BaseModel):
    id: str
    store_id: str
    customer_id: str
    status: OrderStatus
    po_ref: str | None
    note: str | None
    created_by: str
    created_at: datetime
    updated_at: datetime
    items: list[SpecialOrderItemOut]
    last_message_kind: MessageKind | None = None
    last_message_at: datetime | None = None


class SpecialOrderListOut(BaseModel):
    items: list[SpecialOrderOut]


class MessagePreviewOut(BaseModel):
    kind: MessageKind
    language: Language
    text: str
    recipient_mobile: str | None
    can_send: bool
    blocked_reason: str | None = None


class MessageCreate(BaseModel):
    kind: MessageKind
    language: Language
    text: str = Field(min_length=1, max_length=1000)

    @field_validator("text")
    @classmethod
    def _required_text(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("must not be blank")
        return value


class SpecialOrderMessageOut(BaseModel):
    id: str
    order_id: str
    customer_id: str
    kind: MessageKind
    language: Language
    message: str
    channel: str
    status: str
    sent_by: str
    sent_at: datetime


class SpecialOrderMessageListOut(BaseModel):
    items: list[SpecialOrderMessageOut]
