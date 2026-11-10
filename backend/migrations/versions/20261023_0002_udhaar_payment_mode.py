"""Add payment mode to Udhaar transactions.

Revision ID: 20261023_0002
Revises: 20261022_0001
"""

from alembic import op
import sqlalchemy as sa

revision = "20261023_0002"
down_revision = "20261022_0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "udhaar_transactions",
        sa.Column("payment_mode", sa.String(length=16), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("udhaar_transactions", "payment_mode")
