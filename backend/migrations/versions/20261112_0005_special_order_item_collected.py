"""Allow a single medicine on a special order to be marked collected or cancelled.

Revision ID: 20261112_0005
Revises: 20261111_0004
"""

from alembic import op


revision = "20261112_0005"
down_revision = "20261111_0004"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.drop_constraint("ck_special_order_items_status", "special_order_items", type_="check")
    op.create_check_constraint(
        "ck_special_order_items_status",
        "special_order_items",
        "status IN ('ordered', 'arrived', 'verified', 'delayed', 'collected', 'cancelled')",
    )


def downgrade() -> None:
    op.execute("UPDATE special_order_items SET status = 'verified' WHERE status = 'collected'")
    op.execute("UPDATE special_order_items SET status = 'ordered' WHERE status = 'cancelled'")
    op.drop_constraint("ck_special_order_items_status", "special_order_items", type_="check")
    op.create_check_constraint(
        "ck_special_order_items_status",
        "special_order_items",
        "status IN ('ordered', 'arrived', 'verified', 'delayed')",
    )
