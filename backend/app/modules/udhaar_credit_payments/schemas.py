from __future__ import annotations

from datetime import date as Date
from datetime import datetime
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field


class UdhaarCreate(BaseModel):
    customer_id: str = Field(min_length=1, max_length=128)
    amount: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    date: Date = Field(default_factory=Date.today)
    note: str | None = Field(default=None, max_length=500)


class PaymentCreate(BaseModel):
    amount: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    payment_mode: Literal["cash", "upi", "other"]
    date: Date = Field(default_factory=Date.today)
    note: str | None = Field(default=None, max_length=500)


class UdhaarTransactionOut(BaseModel):
    id: str
    customer_id: str
    amount: float
    transaction_type: Literal["CREDIT", "PAYMENT"]
    date: Date
    note: str | None
    payment_mode: Literal["cash", "upi", "other"] | None = None
    created_at: datetime


class UdhaarCustomerOut(BaseModel):
    customer_id: str
    customer_name: str
    honorific: bool
    mobile: str | None
    address: str | None = None
    house_no: str | None = None
    street_area: str | None = None
    village_town: str | None = None
    city: str | None = None
    pin_code: str | None = None
    reminder_language: Literal["en", "hi", "ta", "te", "ml", "kn"]
    whatsapp_consent: bool
    archived: bool
    outstanding_balance: float
    original_udhaar_total: float = 0.0
    total_paid: float = 0.0
    remaining_balance: float = 0.0
    pending_since: Date | None
    pending_days: int
    created_at: datetime


class UdhaarListOut(BaseModel):
    items: list[UdhaarCustomerOut]
    total_outstanding: float
    customer_count: int
    overdue_count: int
    overdue_after_days: int


class UdhaarLedgerOut(BaseModel):
    customer: UdhaarCustomerOut | None
    outstanding_balance: float
    original_udhaar_total: float = 0.0
    total_paid: float = 0.0
    remaining_balance: float = 0.0
    transactions: list[UdhaarTransactionOut]


class UdhaarMutationOut(BaseModel):
    transaction: UdhaarTransactionOut
    outstanding_balance: float
