"""Add customer special orders, their items and notification log.

Revision ID: 20261111_0004
Revises: 20261023_0003
"""

from alembic import op
import sqlalchemy as sa


revision = "20261111_0004"
down_revision = "20261023_0003"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "special_orders",
        sa.Column("id", sa.String(length=64), primary_key=True),
        sa.Column("store_id", sa.String(length=128), nullable=False),
        sa.Column("customer_id", sa.String(length=64), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("po_ref", sa.String(length=64)),
        sa.Column("note", sa.String(length=500)),
        sa.Column("created_by", sa.String(length=128), nullable=False),
        sa.Column("idempotency_key", sa.String(length=256), nullable=False),
        sa.Column("request_hash", sa.String(length=64), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("store_id", "id", name="uq_special_orders_store_id_id"),
        sa.UniqueConstraint("store_id", "idempotency_key", name="uq_special_orders_store_key"),
        sa.ForeignKeyConstraint(
            ["customer_id"],
            ["customers.id"],
            name="fk_special_order_customer",
            ondelete="RESTRICT",
        ),
        sa.CheckConstraint(
            "status IN ('ordered', 'eta_shared', 'ready', 'collected', 'cancelled')",
            name="ck_special_orders_status",
        ),
    )
    op.create_index(
        "ix_special_orders_store_status_created", "special_orders", ["store_id", "status", "created_at"]
    )
    op.create_index(
        "ix_special_orders_store_customer_created", "special_orders", ["store_id", "customer_id", "created_at"]
    )

    op.create_table(
        "special_order_items",
        sa.Column("id", sa.String(length=64), primary_key=True),
        sa.Column("store_id", sa.String(length=128), nullable=False),
        sa.Column("order_id", sa.String(length=64), nullable=False),
        sa.Column("position", sa.Integer(), nullable=False),
        sa.Column("medicine_id", sa.String(length=64)),
        sa.Column("medicine_name", sa.String(length=120), nullable=False),
        sa.Column("quantity", sa.Integer(), nullable=False),
        sa.Column("unit", sa.String(length=24), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("eta_days", sa.Integer()),
        sa.Column("expected_date", sa.Date()),
        sa.Column("delay_note", sa.String(length=240)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["store_id", "order_id"],
            ["special_orders.store_id", "special_orders.id"],
            name="fk_special_order_item_order",
            ondelete="CASCADE",
        ),
        sa.CheckConstraint("quantity > 0", name="ck_special_order_items_positive_quantity"),
        sa.CheckConstraint(
            "eta_days IS NULL OR (eta_days >= 0 AND eta_days <= 365)",
            name="ck_special_order_items_eta_days",
        ),
        sa.CheckConstraint(
            "status IN ('ordered', 'arrived', 'verified', 'delayed')",
            name="ck_special_order_items_status",
        ),
    )
    op.create_index("ix_special_order_items_store_order", "special_order_items", ["store_id", "order_id"])

    op.create_table(
        "special_order_messages",
        sa.Column("id", sa.String(length=64), primary_key=True),
        sa.Column("store_id", sa.String(length=128), nullable=False),
        sa.Column("order_id", sa.String(length=64), nullable=False),
        sa.Column("customer_id", sa.String(length=64), nullable=False),
        sa.Column("kind", sa.String(length=24), nullable=False),
        sa.Column("language", sa.String(length=2), nullable=False),
        sa.Column("message", sa.Text(), nullable=False),
        sa.Column("channel", sa.String(length=32), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("sent_by", sa.String(length=128), nullable=False),
        sa.Column("sent_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("idempotency_key", sa.String(length=256), nullable=False),
        sa.ForeignKeyConstraint(
            ["store_id", "order_id"],
            ["special_orders.store_id", "special_orders.id"],
            name="fk_special_order_message_order",
            ondelete="CASCADE",
        ),
        sa.UniqueConstraint("store_id", "idempotency_key", name="uq_special_order_messages_store_key"),
        sa.CheckConstraint(
            "kind IN ('order_placed', 'eta_update', 'ready_to_collect')",
            name="ck_special_order_messages_kind",
        ),
        sa.CheckConstraint("language IN ('te', 'en')", name="ck_special_order_messages_language"),
    )
    op.create_index(
        "ix_special_order_messages_store_order_sent",
        "special_order_messages",
        ["store_id", "order_id", "sent_at"],
    )


def downgrade() -> None:
    op.drop_index("ix_special_order_messages_store_order_sent", table_name="special_order_messages")
    op.drop_table("special_order_messages")
    op.drop_index("ix_special_order_items_store_order", table_name="special_order_items")
    op.drop_table("special_order_items")
    op.drop_index("ix_special_orders_store_customer_created", table_name="special_orders")
    op.drop_index("ix_special_orders_store_status_created", table_name="special_orders")
    op.drop_table("special_orders")
