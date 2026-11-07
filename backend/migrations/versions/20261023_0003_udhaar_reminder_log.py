"""Add an isolated log for manual Udhaar payment reminders.

Revision ID: 20261023_0003
Revises: 20261023_0002
"""

from alembic import op
import sqlalchemy as sa


revision = "20261023_0003"
down_revision = "20261023_0002"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "udhaar_reminder_log",
        sa.Column("id", sa.String(length=64), primary_key=True),
        sa.Column("store_id", sa.String(length=128), nullable=False),
        sa.Column("customer_id", sa.String(length=64), nullable=False),
        sa.Column("amount_at_send", sa.Numeric(12, 2), nullable=False),
        sa.Column("sent_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("idempotency_key", sa.String(length=256), nullable=False),
        sa.CheckConstraint("amount_at_send > 0", name="ck_udhaar_reminder_positive_amount"),
        sa.UniqueConstraint("store_id", "idempotency_key", name="uq_udhaar_reminder_store_key"),
        sa.ForeignKeyConstraint(
            ["store_id", "customer_id"],
            ["customers.store_id", "customers.id"],
            name="fk_udhaar_reminder_customer",
            ondelete="RESTRICT",
        ),
    )
    op.create_index(
        "ix_udhaar_reminder_store_customer_sent",
        "udhaar_reminder_log",
        ["store_id", "customer_id", "sent_at"],
    )


def downgrade() -> None:
    op.drop_index("ix_udhaar_reminder_store_customer_sent", table_name="udhaar_reminder_log")
    op.drop_table("udhaar_reminder_log")
