from __future__ import annotations

from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, Field

# Every app language in Settings can be a customer's reminder language.
Language = Literal["en", "hi", "ta", "te", "ml", "kn"]


class CustomerCreate(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    honorific: bool = True
    mobile: str | None = None
    whatsapp_same: bool = True
    reminder_language: Language = "te"
    whatsapp_consent: bool = False
    delivers_to_home: bool = False
    address: str | None = Field(default=None, max_length=240)
    house_no: str | None = Field(default=None, max_length=80)
    street_area: str | None = Field(default=None, max_length=160)
    village_town: str | None = Field(default=None, max_length=120)
    city: str | None = Field(default=None, max_length=100)
    pin_code: str | None = Field(default=None, max_length=12)
    landmark: str | None = Field(default=None, max_length=120)
    notes: str | None = Field(default=None, max_length=500)
    opening_udhaar_balance: float = Field(default=0.0, ge=0)


class CustomerUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    honorific: bool | None = None
    mobile: str | None = None
    whatsapp_same: bool | None = None
    reminder_language: Language | None = None
    whatsapp_consent: bool | None = None
    delivers_to_home: bool | None = None
    address: str | None = Field(default=None, max_length=240)
    house_no: str | None = Field(default=None, max_length=80)
    street_area: str | None = Field(default=None, max_length=160)
    village_town: str | None = Field(default=None, max_length=120)
    city: str | None = Field(default=None, max_length=100)
    pin_code: str | None = Field(default=None, max_length=12)
    landmark: str | None = Field(default=None, max_length=120)
    notes: str | None = Field(default=None, max_length=500)


class CustomerOut(BaseModel):
    id: str
    name: str
    honorific: bool
    mobile_masked: str | None
    mobile: str | None = None
    whatsapp_same: bool
    reminder_language: Language
    whatsapp_consent: bool
    delivers_to_home: bool
    address: str | None
    house_no: str | None = None
    street_area: str | None = None
    village_town: str | None = None
    city: str | None = None
    pin_code: str | None = None
    landmark: str | None
    notes: str | None
    opening_udhaar_balance: float
    outstanding_balance: float
    archived: bool = False
    created_at: datetime
    updated_at: datetime


class CustomerListItem(BaseModel):
    id: str
    name: str
    honorific: bool
    mobile_masked: str | None
    reminder_language: Language
    whatsapp_consent: bool
    outstanding_balance: float
    address: str | None = None
    house_no: str | None = None
    street_area: str | None = None
    village_town: str | None = None
    city: str | None = None
    pin_code: str | None = None
    next_due_date: date | None
    refill_status: str
    medicines: list[str]


class CustomerListOut(BaseModel):
    items: list[CustomerListItem]
    counts: dict[str, int]


class RefillCreate(BaseModel):
    medicine_id: str = Field(min_length=1)
    quantity: float = Field(gt=0)
    unit: str | None = Field(default=None, max_length=24)
    repeat_days: Literal[15, 30, 60]
    first_due_date: date
    remind_offset: int = 0


class RefillUpdate(BaseModel):
    medicine_id: str | None = Field(default=None, min_length=1)
    quantity: float | None = Field(default=None, gt=0)
    unit: str | None = Field(default=None, max_length=24)
    repeat_days: Literal[15, 30, 60] | None = None
    first_due_date: date | None = None
    remind_offset: int | None = None


class RefillOut(BaseModel):
    id: str
    customer_id: str
    customer_name: str
    medicine_id: str
    medicine_name: str
    quantity: float
    unit: str
    repeat_days: int
    first_due_date: date
    next_due_date: date
    remind_offset: int
    status: str
    reminder_send_count: int
    reminder_last_sent_at: datetime | None
    reminder_next_send_at: datetime | None
    delivery_count: int
    created_at: datetime
    updated_at: datetime


class RefillDueItem(RefillOut):
    customer_honorific: bool
    due_status: str


class ReminderEventOut(BaseModel):
    id: str
    refill_id: str
    sent_at: datetime
    channel: str
    language: Language
    message_id: str | None
    status: str


class ManualReminderLogCreate(BaseModel):
    refill_ids: list[str] = Field(min_length=1)
    language: Language


class ManualReminderLogOut(BaseModel):
    id: str
    customer_id: str
    refill_ids: list[str]
    language: Language
    sent_at: datetime
    idempotency_key: str


class PrescriptionCreate(BaseModel):
    notes: str | None = Field(default=None, max_length=500)


class PrescriptionOut(BaseModel):
    id: str
    customer_id: str
    notes: str | None
    photo_ref: str | None
    photo_upload_enabled: bool
    status: str
    created_at: datetime
    updated_at: datetime


class ActionAck(BaseModel):
    status: str
    detail: str | None = None
    refill: RefillOut | None = None
    reminder: ReminderEventOut | None = None
