"""Tables for customer special orders and the notifications sent about them.

Defined on the shared ``app.db.models.Base`` so they live in the same metadata
(and Alembic ``backend/migrations`` target) as the Group 3 customer tables.
"""

from __future__ import annotations

from datetime import date, datetime

from sqlalchemy import (
    CheckConstraint,
    Date,
    DateTime,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.db.models import Base

ORDER_STATUSES = ("ordered", "eta_shared", "ready", "collected", "cancelled")
ITEM_STATUSES = ("ordered", "arrived", "verified", "delayed", "collected", "cancelled")
MESSAGE_KINDS = ("order_placed", "eta_update", "ready_to_collect")


def _in(column: str, values: tuple[str, ...]) -> str:
    quoted = ", ".join(f"'{value}'" for value in values)
    return f"{column} IN ({quoted})"


class SpecialOrder(Base):
    __tablename__ = "special_orders"
    __table_args__ = (
        UniqueConstraint("store_id", "id", name="uq_special_orders_store_id_id"),
        UniqueConstraint("store_id", "idempotency_key", name="uq_special_orders_store_key"),
        # customers.id is the primary key in both customers layouts in the repo (schema.sql
        # and app/db/models.py), so this FK always creates. Store scoping is enforced in
        # the API (every query filters by store_id; the customer is looked up per store).
        ForeignKeyConstraint(
            ["customer_id"], ["crm_customers.id"],
            name="fk_special_order_customer", ondelete="RESTRICT",
        ),
        CheckConstraint(_in("status", ORDER_STATUSES), name="ck_special_orders_status"),
        Index("ix_special_orders_store_status_created", "store_id", "status", "created_at"),
        Index("ix_special_orders_store_customer_created", "store_id", "customer_id", "created_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    status: Mapped[str] = mapped_column(String(16), nullable=False, default="ordered")
    po_ref: Mapped[str | None] = mapped_column(String(64))
    note: Mapped[str | None] = mapped_column(String(500))
    created_by: Mapped[str] = mapped_column(String(128), nullable=False)
    idempotency_key: Mapped[str] = mapped_column(String(256), nullable=False)
    request_hash: Mapped[str] = mapped_column(String(64), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class SpecialOrderItem(Base):
    __tablename__ = "special_order_items"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "order_id"], ["special_orders.store_id", "special_orders.id"],
            name="fk_special_order_item_order", ondelete="CASCADE",
        ),
        CheckConstraint("quantity > 0", name="ck_special_order_items_positive_quantity"),
        CheckConstraint(
            "eta_days IS NULL OR (eta_days >= 0 AND eta_days <= 365)",
            name="ck_special_order_items_eta_days",
        ),
        CheckConstraint(_in("status", ITEM_STATUSES), name="ck_special_order_items_status"),
        Index("ix_special_order_items_store_order", "store_id", "order_id"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    order_id: Mapped[str] = mapped_column(String(64), nullable=False)
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    medicine_id: Mapped[str | None] = mapped_column(String(64))
    medicine_name: Mapped[str] = mapped_column(String(120), nullable=False)
    quantity: Mapped[int] = mapped_column(Integer, nullable=False)
    unit: Mapped[str] = mapped_column(String(24), nullable=False)
    status: Mapped[str] = mapped_column(String(16), nullable=False, default="ordered")
    eta_days: Mapped[int | None] = mapped_column(Integer)
    expected_date: Mapped[date | None] = mapped_column(Date)
    delay_note: Mapped[str | None] = mapped_column(String(240))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class SpecialOrderMessage(Base):
    __tablename__ = "special_order_messages"
    __table_args__ = (
        ForeignKeyConstraint(
            ["store_id", "order_id"], ["special_orders.store_id", "special_orders.id"],
            name="fk_special_order_message_order", ondelete="CASCADE",
        ),
        UniqueConstraint("store_id", "idempotency_key", name="uq_special_order_messages_store_key"),
        CheckConstraint(_in("kind", MESSAGE_KINDS), name="ck_special_order_messages_kind"),
        CheckConstraint(_in("language", ("te", "en")), name="ck_special_order_messages_language"),
        Index("ix_special_order_messages_store_order_sent", "store_id", "order_id", "sent_at"),
    )

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[str] = mapped_column(String(128), nullable=False)
    order_id: Mapped[str] = mapped_column(String(64), nullable=False)
    customer_id: Mapped[str] = mapped_column(String(64), nullable=False)
    kind: Mapped[str] = mapped_column(String(24), nullable=False)
    language: Mapped[str] = mapped_column(String(2), nullable=False)
    message: Mapped[str] = mapped_column(Text, nullable=False)
    channel: Mapped[str] = mapped_column(String(32), nullable=False, default="whatsapp_click_to_chat")
    status: Mapped[str] = mapped_column(String(16), nullable=False, default="sent_manual")
    sent_by: Mapped[str] = mapped_column(String(128), nullable=False)
    sent_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    idempotency_key: Mapped[str] = mapped_column(String(256), nullable=False)
