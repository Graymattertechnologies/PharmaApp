"""Complete, idempotent migration for Module 4 (Purchase Invoice Scanning & Inward).

Works on fresh database or migrates existing schema safely.
Preserves all existing tables, columns, and rows without dropping anything.
Supports all 40+ header fields and 28+ item fields.
"""

import os
import sys

# Ensure backend root is on sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

from app.core.config import get_settings
from app.db.postgres import normalize_pg_url
import psycopg


MIGRATION_SQL = """
-- 1. Ensure purchase_invoices table exists
CREATE TABLE IF NOT EXISTS purchase_invoices (
    id VARCHAR(64) PRIMARY KEY,
    store_id VARCHAR(64) NOT NULL,
    supplier_id VARCHAR(64),
    supplier_name VARCHAR(255),
    supplier_gstin VARCHAR(32),
    po_id VARCHAR(64),
    invoice_number VARCHAR(64),
    invoice_date DATE,
    status VARCHAR(32) NOT NULL DEFAULT 'UPLOADED',
    file_path TEXT,
    file_name VARCHAR(255),
    file_size_bytes BIGINT,
    content_type VARCHAR(64),
    file_hash VARCHAR(128),
    subtotal NUMERIC(12, 2) DEFAULT 0.0,
    total_discount NUMERIC(12, 2) DEFAULT 0.0,
    total_tax NUMERIC(12, 2) DEFAULT 0.0,
    round_off NUMERIC(5, 2) DEFAULT 0.0,
    total_amount NUMERIC(12, 2) DEFAULT 0.0,
    grand_total NUMERIC(12, 2) DEFAULT 0.0,
    notes TEXT,
    raw_ocr_payload JSONB,
    raw_ocr_text TEXT,
    raw_ocr_text_truncated BOOLEAN NOT NULL DEFAULT FALSE,
    ocr_field_metadata JSONB,
    ocr_review_required_fields JSONB,
    ocr_confidence_overall NUMERIC(5, 4),
    error_message TEXT,
    ocr_processing_token VARCHAR(128),
    ocr_cleanup_error TEXT,
    ocr_error_code VARCHAR(64),
    ocr_retryable BOOLEAN,
    processing_started_at TIMESTAMPTZ,
    processing_attempts INT NOT NULL DEFAULT 0,
    payment_status VARCHAR(32) NOT NULL DEFAULT 'UNPAID',
    idempotency_key VARCHAR(128) NOT NULL,
    created_by VARCHAR(64),
    confirmed_by VARCHAR(64),
    confirmed_at TIMESTAMPTZ,
    stock_posted_at TIMESTAMPTZ,
    ocr_image_url TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Add any missing columns to purchase_invoices (safe & idempotent)
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS supplier_name VARCHAR(255);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS supplier_gstin VARCHAR(32);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS status VARCHAR(32) DEFAULT 'UPLOADED';
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS file_path TEXT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS file_name VARCHAR(255);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS file_size_bytes BIGINT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS content_type VARCHAR(64);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS file_hash VARCHAR(128);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS subtotal NUMERIC(12, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS total_discount NUMERIC(12, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS total_tax NUMERIC(12, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS round_off NUMERIC(5, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS total_amount NUMERIC(12, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS grand_total NUMERIC(12, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS notes TEXT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS raw_ocr_payload JSONB;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS raw_ocr_text TEXT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS raw_ocr_text_truncated BOOLEAN DEFAULT FALSE;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_field_metadata JSONB;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_review_required_fields JSONB;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_confidence_overall NUMERIC(5, 4);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS error_message TEXT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_processing_token VARCHAR(128);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_cleanup_error TEXT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_error_code VARCHAR(64);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_retryable BOOLEAN;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS processing_started_at TIMESTAMPTZ;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS processing_attempts INT DEFAULT 0;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS payment_status VARCHAR(32) DEFAULT 'UNPAID';
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS idempotency_key VARCHAR(128);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS created_by VARCHAR(64);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS confirmed_by VARCHAR(64);
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS confirmed_at TIMESTAMPTZ;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS stock_posted_at TIMESTAMPTZ;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS ocr_image_url TEXT;
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE purchase_invoices ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

-- 3. Ensure purchase_invoice_items table exists
CREATE TABLE IF NOT EXISTS purchase_invoice_items (
    id VARCHAR(64) PRIMARY KEY,
    purchase_invoice_id VARCHAR(64) NOT NULL,
    line_id VARCHAR(64),
    raw_medicine_name VARCHAR(255),
    medicine_name VARCHAR(255),
    product_id VARCHAR(64),
    product_name VARCHAR(255),
    hsn_code VARCHAR(32),
    batch_number VARCHAR(64),
    expiry_date VARCHAR(32),
    quantity NUMERIC(12, 3) DEFAULT 0.0,
    received_quantity NUMERIC(12, 3),
    free_quantity NUMERIC(12, 3) DEFAULT 0.0,
    unit VARCHAR(32) DEFAULT 'strip',
    pack_size NUMERIC(10, 2) DEFAULT 1.0,
    base_quantity NUMERIC(12, 3) DEFAULT 0.0,
    unit_cost_price NUMERIC(10, 2),
    purchase_rate NUMERIC(10, 2),
    mrp NUMERIC(10, 2),
    discount_percent NUMERIC(5, 2) DEFAULT 0.0,
    discount_amount NUMERIC(10, 2) DEFAULT 0.0,
    tax_rate NUMERIC(5, 2) DEFAULT 0.0,
    tax_amount NUMERIC(10, 2) DEFAULT 0.0,
    line_total NUMERIC(12, 2) NOT NULL DEFAULT 0.0,
    is_matched BOOLEAN DEFAULT FALSE,
    is_user_modified BOOLEAN DEFAULT FALSE,
    ocr_confidence NUMERIC(5, 4),
    ocr_field_metadata JSONB,
    CONSTRAINT fk_pii_purchase_invoice_id
        FOREIGN KEY (purchase_invoice_id)
        REFERENCES purchase_invoices(id)
        ON DELETE CASCADE
);

-- 4. Add any missing columns to purchase_invoice_items
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS line_id VARCHAR(64);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS raw_medicine_name VARCHAR(255);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS medicine_name VARCHAR(255);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS product_id VARCHAR(64);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS product_name VARCHAR(255);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS hsn_code VARCHAR(32);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS batch_number VARCHAR(64);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS expiry_date VARCHAR(32);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS quantity NUMERIC(12, 3) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS received_quantity NUMERIC(12, 3);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS free_quantity NUMERIC(12, 3) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS unit VARCHAR(32) DEFAULT 'strip';
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS pack_size NUMERIC(10, 2) DEFAULT 1.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS base_quantity NUMERIC(12, 3) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS unit_cost_price NUMERIC(10, 2);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS purchase_rate NUMERIC(10, 2);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS mrp NUMERIC(10, 2);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS discount_percent NUMERIC(5, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS discount_amount NUMERIC(10, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS tax_rate NUMERIC(5, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS tax_amount NUMERIC(10, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS line_total NUMERIC(12, 2) DEFAULT 0.0;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS is_matched BOOLEAN DEFAULT FALSE;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS is_user_modified BOOLEAN DEFAULT FALSE;
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS ocr_confidence NUMERIC(5, 4);
ALTER TABLE purchase_invoice_items ADD COLUMN IF NOT EXISTS ocr_field_metadata JSONB;

-- 5. Relax any legacy NOT NULL constraints that would force fake values
DO $$
BEGIN
    ALTER TABLE purchase_invoice_items ALTER COLUMN batch_number DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $$
BEGIN
    ALTER TABLE purchase_invoice_items ALTER COLUMN mrp DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $$
BEGIN
    ALTER TABLE purchase_invoice_items ALTER COLUMN purchase_rate DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $$
BEGIN
    -- If expiry_date is DATE, convert to VARCHAR(32) to preserve YYYY-MM without inventing false days
    ALTER TABLE purchase_invoice_items ALTER COLUMN expiry_date TYPE VARCHAR(32) USING expiry_date::VARCHAR;
    ALTER TABLE purchase_invoice_items ALTER COLUMN expiry_date DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- 6. Constraints and Indexes
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.table_constraints
        WHERE constraint_name = 'fk_pii_purchase_invoice_id' AND table_name = 'purchase_invoice_items'
    ) THEN
        ALTER TABLE purchase_invoice_items
        ADD CONSTRAINT fk_pii_purchase_invoice_id
        FOREIGN KEY (purchase_invoice_id) REFERENCES purchase_invoices(id) ON DELETE CASCADE;
    END IF;
END $$;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relname = 'uq_store_supplier_invoice' AND n.nspname = current_schema()
    ) AND NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'uq_store_supplier_invoice'
    ) THEN
        ALTER TABLE purchase_invoices
        ADD CONSTRAINT uq_store_supplier_invoice
        UNIQUE (store_id, supplier_id, invoice_number);
    END IF;
END $$;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relname = 'uq_store_pinv_idempotency' AND n.nspname = current_schema()
    ) AND NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'uq_store_pinv_idempotency'
    ) THEN
        ALTER TABLE purchase_invoices
        ADD CONSTRAINT uq_store_pinv_idempotency
        UNIQUE (store_id, idempotency_key);
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_pii_purchase_invoice_id ON purchase_invoice_items(purchase_invoice_id);
CREATE INDEX IF NOT EXISTS idx_pi_store_created ON purchase_invoices(store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_pi_status ON purchase_invoices(store_id, status);

-- 7. Trigger for automatic updated_at
CREATE OR REPLACE FUNCTION update_purchase_invoices_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_purchase_invoices_updated_at ON purchase_invoices;
CREATE TRIGGER trg_purchase_invoices_updated_at
    BEFORE UPDATE ON purchase_invoices
    FOR EACH ROW
    EXECUTE FUNCTION update_purchase_invoices_updated_at();
"""


def run_migration():
    settings = get_settings()
    conn_url = normalize_pg_url(settings.database_url)
    if not conn_url:
        print("ERROR: DATABASE_URL is not set in backend/.env")
        sys.exit(1)

    print(f"Connecting to PostgreSQL ({conn_url.split('@')[-1]})...")
    with psycopg.connect(conn_url) as conn:
        with conn.cursor() as cur:
            print("Applying complete Module 4 schema migration...")
            cur.execute(MIGRATION_SQL)
            conn.commit()

            print("\n=== Verification: purchase_invoices Columns ===")
            cur.execute("""
                SELECT column_name, data_type, is_nullable
                FROM information_schema.columns
                WHERE table_name = 'purchase_invoices'
                ORDER BY ordinal_position;
            """)
            pi_cols = cur.fetchall()
            for r in pi_cols:
                print(f"  {r[0]}: {r[1]} (nullable: {r[2]})")
            print(f"Total purchase_invoices columns: {len(pi_cols)}")

            print("\n=== Verification: purchase_invoice_items Columns ===")
            cur.execute("""
                SELECT column_name, data_type, is_nullable
                FROM information_schema.columns
                WHERE table_name = 'purchase_invoice_items'
                ORDER BY ordinal_position;
            """)
            pii_cols = cur.fetchall()
            for r in pii_cols:
                print(f"  {r[0]}: {r[1]} (nullable: {r[2]})")
            print(f"Total purchase_invoice_items columns: {len(pii_cols)}")

    print("\nModule 4 complete migration executed successfully!")


if __name__ == "__main__":
    run_migration()
