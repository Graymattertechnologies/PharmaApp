"""Relational schema for the currently persisted application modules."""

from __future__ import annotations

from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    BigInteger,
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    ForeignKeyConstraint,
    Index,
    Integer,
    JSON,
    Numeric,
    String,
    Text,
    UniqueConstraint,
    false,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class Base(DeclarativeBase):
    pass


JsonType = JSON().with_variant(JSONB, "postgresql")


class Customer(Base):
    __tablename__ = "crm_customers"  # "customers" is the billing table in schema.sql
    __table_args__ = (
        UniqueConstraint("store_id", "id", name="uq_customers_store_id_id"),
        Index(
            "uq_customers_store_mobile",
            "store_id",
            "mobile",
            unique=True,
            postgresql_where=text("mobile IS NOT NULL"),
        ),
        Index("ix_customers_store_created", "store_id", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    name: Mapped[str] = mapped_column(String(80), nullable=False)
    honorific: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    mobile: Mapped[str | None] = mapped_column(String(20))
    whatsapp_same: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    reminder_language: Mapped[str] = mapped_column(String(2), nullable=False, default="te")
    whatsapp_consent: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    delivers_to_home: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    address: Mapped[str | None] = mapped_column(String(240))
    house_no: Mapped[str | None] = mapped_column(String(80))
    street_area: Mapped[str | None] = mapped_column(String(160))
    village_town: Mapped[str | None] = mapped_column(String(120))
    city: Mapped[str | None] = mapped_column(String(100))
    pin_code: Mapped[str | None] = mapped_column(String(12))
    landmark: Mapped[str | None] = mapped_column(String(120))
    notes: Mapped[str | None] = mapped_column(String(500))
    opening_udhaar_balance: Mapped[float] = mapped_column(Numeric(12, 2), nullable=False, default=0)
    archived: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False, server_default=false())
    archived_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class Refill(Base):
    __tablename__ = "refills"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_refills_store_customer", ondelete="RESTRICT",
        ),
        UniqueConstraint("store_id", "id", name="uq_refills_store_id"),
        Index("ix_refills_store_next_due", "store_id", "next_due_date"),
        Index("ix_refills_store_customer", "store_id", "customer_id"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    medicine_id: Mapped[str] = mapped_column(String(128), nullable=False)
    medicine_name: Mapped[str] = mapped_column(String(240), nullable=False)
    quantity: Mapped[float] = mapped_column(Numeric(14, 4), nullable=False)
    unit: Mapped[str] = mapped_column(String(24), nullable=False)
    repeat_days: Mapped[int] = mapped_column(Integer, nullable=False)
    first_due_date: Mapped[date] = mapped_column(Date, nullable=False)
    next_due_date: Mapped[date] = mapped_column(Date, nullable=False)
    remind_offset: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    status: Mapped[str] = mapped_column(String(32), nullable=False)
    reminder_send_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    reminder_last_sent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    reminder_next_send_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    delivery_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class ReminderEvent(Base):
    __tablename__ = "reminder_events"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "refill_id"], ["refills.store_id", "refills.id"],
            name="fk_reminder_events_store_refill", ondelete="RESTRICT",
        ),
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_reminder_events_store_customer", ondelete="RESTRICT",
        ),
        UniqueConstraint("store_id", "id", name="uq_reminder_events_store_id"),
        Index("ix_reminder_events_store_refill", "store_id", "refill_id"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    refill_id: Mapped[str] = mapped_column(String(64), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    channel: Mapped[str] = mapped_column(String(32), nullable=False)
    language: Mapped[str] = mapped_column(String(2), nullable=False)
    message: Mapped[str | None] = mapped_column(Text)
    message_id: Mapped[str | None] = mapped_column(String(256))
    status: Mapped[str] = mapped_column(String(32), nullable=False)
    sent_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    idempotency_key: Mapped[str | None] = mapped_column(String(256))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class ReminderLog(Base):
    __tablename__ = "reminder_logs"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_reminder_logs_store_customer", ondelete="RESTRICT",
        ),
        UniqueConstraint("store_id", "idempotency_key", name="uq_reminder_logs_store_key"),
        Index("ix_reminder_logs_store_customer_sent", "store_id", "customer_id", "sent_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    refill_ids: Mapped[list[str]] = mapped_column(JsonType, nullable=False)
    language: Mapped[str] = mapped_column(String(2), nullable=False)
    sent_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    idempotency_key: Mapped[str] = mapped_column(String(256), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class Prescription(Base):
    __tablename__ = "crm_prescriptions"  # "prescriptions" is the app prescriptions table in schema.sql
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_prescriptions_store_customer", ondelete="RESTRICT",
        ),
        Index("ix_prescriptions_store_customer", "store_id", "customer_id"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    notes: Mapped[str | None] = mapped_column(String(500))
    photo_ref: Mapped[str | None] = mapped_column(String(512))
    photo_upload_enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    status: Mapped[str] = mapped_column(String(32), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class IdempotencyKey(Base):
    __tablename__ = "idempotency_keys"
    __table_args__ = (
        UniqueConstraint("store_id", "scope", "key", name="uq_idempotency_store_scope_key"),
        Index("ix_idempotency_store_created", "store_id", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    scope: Mapped[str] = mapped_column(String(128), nullable=False)
    key: Mapped[str] = mapped_column(String(256), nullable=False)
    request_hash: Mapped[str] = mapped_column(String(64), nullable=False)
    response: Mapped[dict] = mapped_column(JsonType, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class UdhaarAccount(Base):
    __tablename__ = "udhaar_accounts"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_udhaar_accounts_store_customer", ondelete="RESTRICT",
            deferrable=True, initially="DEFERRED",
        ),
        UniqueConstraint("store_id", "customer_id", name="uq_udhaar_accounts_store_customer"),
        UniqueConstraint("id", "store_id", "customer_id", name="uq_udhaar_accounts_composite_ref"),
        Index("ix_udhaar_accounts_store", "store_id"),
    )

    id: Mapped[str] = mapped_column(String(128), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    balance_paise: Mapped[int] = mapped_column(BigInteger, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class UdhaarTransaction(Base):
    __tablename__ = "udhaar_transactions"
    __table_args__ = (
        ForeignKeyConstraint(
            ["account_id", "store_id", "customer_id"],
            ["udhaar_accounts.id", "udhaar_accounts.store_id", "udhaar_accounts.customer_id"],
            name="fk_udhaar_transactions_account", ondelete="RESTRICT",
        ),
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_udhaar_transactions_store_customer", ondelete="RESTRICT",
            deferrable=True, initially="DEFERRED",
        ),
        CheckConstraint("amount_paise > 0", name="ck_udhaar_transaction_positive_amount"),
        CheckConstraint("transaction_type IN ('CREDIT', 'PAYMENT')", name="ck_udhaar_transaction_type"),
        UniqueConstraint("account_id", "idempotency_key", name="uq_udhaar_transactions_account_key"),
        Index("ix_udhaar_transactions_store_customer_date", "store_id", "customer_id", "transaction_date", "created_at"),
        Index("ix_udhaar_transactions_account_created", "account_id", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    account_id: Mapped[str] = mapped_column(String(128), nullable=False)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    transaction_type: Mapped[str] = mapped_column(String(16), nullable=False)
    amount_paise: Mapped[int] = mapped_column(BigInteger, nullable=False)
    transaction_date: Mapped[date] = mapped_column(Date, nullable=False)
    note: Mapped[str | None] = mapped_column(String(500))
    payment_mode: Mapped[str | None] = mapped_column(String(16), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    actor_id: Mapped[str] = mapped_column(String(128), nullable=False)
    idempotency_key: Mapped[str] = mapped_column(String(256), nullable=False)


class UdhaarReminderLog(Base):
    __tablename__ = "udhaar_reminder_log"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "customer_id"], ["crm_customers.store_id", "crm_customers.id"],
            name="fk_udhaar_reminder_customer", ondelete="RESTRICT",
        ),
        CheckConstraint("amount_at_send > 0", name="ck_udhaar_reminder_positive_amount"),
        UniqueConstraint("store_id", "idempotency_key", name="uq_udhaar_reminder_store_key"),
        Index("ix_udhaar_reminder_store_customer_sent", "store_id", "customer_id", "sent_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    amount_at_send: Mapped[Decimal] = mapped_column(Numeric(12, 2), nullable=False)
    sent_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    idempotency_key: Mapped[str] = mapped_column(String(256), nullable=False)
