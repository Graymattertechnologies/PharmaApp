"""Add PostgreSQL persistence tables for customers and Udhaar.

Revision ID: 20261022_0001
Revises:
"""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "20261022_0001"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "customers",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("name", sa.String(80), nullable=False),
        sa.Column("honorific", sa.Boolean(), nullable=False),
        sa.Column("mobile", sa.String(20)),
        sa.Column("whatsapp_same", sa.Boolean(), nullable=False),
        sa.Column("reminder_language", sa.String(2), nullable=False),
        sa.Column("whatsapp_consent", sa.Boolean(), nullable=False),
        sa.Column("delivers_to_home", sa.Boolean(), nullable=False),
        sa.Column("address", sa.String(240)),
        sa.Column("landmark", sa.String(120)),
        sa.Column("notes", sa.String(500)),
        sa.Column("opening_udhaar_balance", sa.Numeric(12, 2), nullable=False),
        sa.Column("archived", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("archived_at", sa.DateTime(timezone=True)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("store_id", "id", name="uq_customers_store_id_id"),
    )
    op.create_index("uq_customers_store_mobile", "customers", ["store_id", "mobile"], unique=True, postgresql_where=sa.text("mobile IS NOT NULL"))
    op.create_index("ix_customers_store_created", "customers", ["store_id", "created_at"])

    op.create_table(
        "refills",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("customer_id", sa.String(64), nullable=False),
        sa.Column("medicine_id", sa.String(128), nullable=False),
        sa.Column("medicine_name", sa.String(240), nullable=False),
        sa.Column("quantity", sa.Numeric(14, 4), nullable=False),
        sa.Column("unit", sa.String(24), nullable=False),
        sa.Column("repeat_days", sa.Integer(), nullable=False),
        sa.Column("first_due_date", sa.Date(), nullable=False),
        sa.Column("next_due_date", sa.Date(), nullable=False),
        sa.Column("remind_offset", sa.Integer(), nullable=False),
        sa.Column("status", sa.String(32), nullable=False),
        sa.Column("reminder_send_count", sa.Integer(), nullable=False),
        sa.Column("reminder_last_sent_at", sa.DateTime(timezone=True)),
        sa.Column("reminder_next_send_at", sa.DateTime(timezone=True)),
        sa.Column("delivery_count", sa.Integer(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("store_id", "id", name="uq_refills_store_id"),
        sa.ForeignKeyConstraint(["store_id", "customer_id"], ["customers.store_id", "customers.id"], name="fk_refills_store_customer", ondelete="RESTRICT"),
    )
    op.create_index("ix_refills_store_next_due", "refills", ["store_id", "next_due_date"])
    op.create_index("ix_refills_store_customer", "refills", ["store_id", "customer_id"])

    op.create_table(
        "reminder_events",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("refill_id", sa.String(64), nullable=False),
        sa.Column("customer_id", sa.String(64), nullable=False),
        sa.Column("channel", sa.String(32), nullable=False),
        sa.Column("language", sa.String(2), nullable=False),
        sa.Column("message", sa.Text()),
        sa.Column("message_id", sa.String(256)),
        sa.Column("status", sa.String(32), nullable=False),
        sa.Column("sent_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("idempotency_key", sa.String(256)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("store_id", "id", name="uq_reminder_events_store_id"),
        sa.ForeignKeyConstraint(["store_id", "refill_id"], ["refills.store_id", "refills.id"], name="fk_reminder_events_store_refill", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["store_id", "customer_id"], ["customers.store_id", "customers.id"], name="fk_reminder_events_store_customer", ondelete="RESTRICT"),
    )
    op.create_index("ix_reminder_events_store_refill", "reminder_events", ["store_id", "refill_id"])

    op.create_table(
        "reminder_logs",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("customer_id", sa.String(64), nullable=False),
        sa.Column("refill_ids", postgresql.JSONB(), nullable=False),
        sa.Column("language", sa.String(2), nullable=False),
        sa.Column("sent_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("idempotency_key", sa.String(256), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["store_id", "customer_id"], ["customers.store_id", "customers.id"], name="fk_reminder_logs_store_customer", ondelete="RESTRICT"),
        sa.UniqueConstraint("store_id", "idempotency_key", name="uq_reminder_logs_store_key"),
    )
    op.create_index("ix_reminder_logs_store_customer_sent", "reminder_logs", ["store_id", "customer_id", "sent_at"])

    op.create_table(
        "prescriptions",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("customer_id", sa.String(64), nullable=False),
        sa.Column("notes", sa.String(500)),
        sa.Column("photo_ref", sa.String(512)),
        sa.Column("photo_upload_enabled", sa.Boolean(), nullable=False),
        sa.Column("status", sa.String(32), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["store_id", "customer_id"], ["customers.store_id", "customers.id"], name="fk_prescriptions_store_customer", ondelete="RESTRICT"),
    )
    op.create_index("ix_prescriptions_store_customer", "prescriptions", ["store_id", "customer_id"])

    op.create_table(
        "idempotency_keys",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("scope", sa.String(128), nullable=False),
        sa.Column("key", sa.String(256), nullable=False),
        sa.Column("request_hash", sa.String(64), nullable=False),
        sa.Column("response", postgresql.JSONB(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.UniqueConstraint("store_id", "scope", "key", name="uq_idempotency_store_scope_key"),
    )
    op.create_index("ix_idempotency_store_created", "idempotency_keys", ["store_id", "created_at"])

    op.create_table(
        "udhaar_accounts",
        sa.Column("id", sa.String(128), primary_key=True),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("customer_id", sa.String(64), nullable=False),
        sa.Column("balance_paise", sa.BigInteger(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["store_id", "customer_id"], ["customers.store_id", "customers.id"], name="fk_udhaar_accounts_store_customer", ondelete="RESTRICT", deferrable=True, initially="DEFERRED"),
        sa.UniqueConstraint("store_id", "customer_id", name="uq_udhaar_accounts_store_customer"),
        sa.UniqueConstraint("id", "store_id", "customer_id", name="uq_udhaar_accounts_composite_ref"),
    )
    op.create_index("ix_udhaar_accounts_store", "udhaar_accounts", ["store_id"])

    op.create_table(
        "udhaar_transactions",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("account_id", sa.String(128), nullable=False),
        sa.Column("store_id", sa.String(128), nullable=False),
        sa.Column("customer_id", sa.String(64), nullable=False),
        sa.Column("transaction_type", sa.String(16), nullable=False),
        sa.Column("amount_paise", sa.BigInteger(), nullable=False),
        sa.Column("transaction_date", sa.Date(), nullable=False),
        sa.Column("note", sa.String(500)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("actor_id", sa.String(128), nullable=False),
        sa.Column("idempotency_key", sa.String(256), nullable=False),
        sa.ForeignKeyConstraint(["account_id", "store_id", "customer_id"], ["udhaar_accounts.id", "udhaar_accounts.store_id", "udhaar_accounts.customer_id"], name="fk_udhaar_transactions_account", ondelete="RESTRICT"),
        sa.ForeignKeyConstraint(["store_id", "customer_id"], ["customers.store_id", "customers.id"], name="fk_udhaar_transactions_store_customer", ondelete="RESTRICT", deferrable=True, initially="DEFERRED"),
        sa.CheckConstraint("amount_paise > 0", name="ck_udhaar_transaction_positive_amount"),
        sa.CheckConstraint("transaction_type IN ('CREDIT', 'PAYMENT')", name="ck_udhaar_transaction_type"),
        sa.UniqueConstraint("account_id", "idempotency_key", name="uq_udhaar_transactions_account_key"),
    )
    op.create_index("ix_udhaar_transactions_store_customer_date", "udhaar_transactions", ["store_id", "customer_id", "transaction_date", "created_at"])
    op.create_index("ix_udhaar_transactions_account_created", "udhaar_transactions", ["account_id", "created_at"])


def downgrade() -> None:
    op.drop_index("ix_udhaar_transactions_account_created", table_name="udhaar_transactions")
    op.drop_index("ix_udhaar_transactions_store_customer_date", table_name="udhaar_transactions")
    op.drop_table("udhaar_transactions")
    op.drop_index("ix_udhaar_accounts_store", table_name="udhaar_accounts")
    op.drop_table("udhaar_accounts")
    op.drop_index("ix_idempotency_store_created", table_name="idempotency_keys")
    op.drop_table("idempotency_keys")
    op.drop_index("ix_prescriptions_store_customer", table_name="prescriptions")
    op.drop_table("prescriptions")
    op.drop_index("ix_reminder_logs_store_customer_sent", table_name="reminder_logs")
    op.drop_table("reminder_logs")
    op.drop_index("ix_reminder_events_store_refill", table_name="reminder_events")
    op.drop_table("reminder_events")
    op.drop_index("ix_refills_store_customer", table_name="refills")
    op.drop_index("ix_refills_store_next_due", table_name="refills")
    op.drop_table("refills")
    op.drop_index("ix_customers_store_created", table_name="customers")
    op.drop_index("uq_customers_store_mobile", table_name="customers")
    op.drop_table("customers")
