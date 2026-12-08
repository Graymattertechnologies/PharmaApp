"""One stock list: widen ledger shop ids to 64 chars and add per-shop medicine details.

Revision ID: 20261203_0006
Revises: 20261112_0005
"""

from alembic import op

revision = "20261203_0006"
down_revision = "20261112_0005"
branch_labels = None
depends_on = None

_TABLES = (
    "batches",
    "stock_transactions",
    "stock_balances",
    "inventory_thresholds",
    "audit_sessions",
    "audit_count_items",
)


def upgrade() -> None:
    for table in _TABLES:
        op.execute(
            f"DO $$ BEGIN IF to_regclass('{table}') IS NOT NULL THEN "
            f"ALTER TABLE {table} ALTER COLUMN store_id TYPE VARCHAR(64); END IF; END $$;"
        )
    op.execute(
        "DO $$ BEGIN IF to_regclass('stock_transactions') IS NOT NULL THEN "
        "ALTER TABLE stock_transactions ALTER COLUMN created_by TYPE VARCHAR(64); END IF; END $$;"
    )
    op.execute(
        """
        CREATE TABLE IF NOT EXISTS stock_products (
          store_id VARCHAR(64) NOT NULL,
          product_id VARCHAR(32) NOT NULL,
          name VARCHAR(160) NOT NULL,
          barcode VARCHAR(80),
          base_unit VARCHAR(32) NOT NULL DEFAULT 'TABLET',
          selling_price NUMERIC(10, 2) NOT NULL DEFAULT 0,
          archived BOOLEAN NOT NULL DEFAULT FALSE,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          PRIMARY KEY (store_id, product_id)
        )
        """
    )
    op.execute("CREATE INDEX IF NOT EXISTS idx_stock_products_name ON stock_products (store_id, lower(name))")


def downgrade() -> None:
    op.execute("DROP TABLE IF EXISTS stock_products")
