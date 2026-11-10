"""Migration script to clean purchase_invoices and purchase_invoice_items tables.

Aligns schema strictly with user requirements:
1. purchase_invoices:
   - id (PK)
   - invoice_number
   - invoice_date
   - grand_total
   - created_at
   - updated_at
   (and store_id, supplier_id, po_id, payment_status, idempotency_key, ocr_image_url)
   Removes: subtotal, tax_amount

2. purchase_invoice_items:
   Technical fields:
   - id (PK)
   - purchase_invoice_id (FK to purchase_invoices.id ON DELETE CASCADE)
   The 7 medicine fields:
   - medicine_name
   - quantity
   - expiry_date
   - batch_number
   - purchase_rate
   - mrp
   - line_total
   Removes: free_quantity, base_unit, tax_percent, received_quantity, product_id, invoice_id
"""

import psycopg

DB_URL = "postgresql://postgres:sravani@localhost:5432/pharmacy_db"

def run_migration():
    print("Connecting to PostgreSQL...")
    conn = psycopg.connect(DB_URL)
    with conn.cursor() as cur:
        # Step 1: Ensure all data in purchase_invoice_items is backfilled
        print("Backfilling purchase_invoice_items...")
        cur.execute("""
            UPDATE purchase_invoice_items
            SET purchase_invoice_id = invoice_id
            WHERE purchase_invoice_id IS NULL AND invoice_id IS NOT NULL;
        """)
        cur.execute("""
            UPDATE purchase_invoice_items
            SET quantity = received_quantity
            WHERE quantity IS NULL AND received_quantity IS NOT NULL;
        """)
        cur.execute("""
            UPDATE purchase_invoice_items
            SET medicine_name = 'Medicine Item'
            WHERE medicine_name IS NULL;
        """)

        # Step 2: Ensure NOT NULL constraints on new primary fields
        cur.execute("""
            ALTER TABLE purchase_invoice_items 
            ALTER COLUMN purchase_invoice_id SET NOT NULL,
            ALTER COLUMN medicine_name SET NOT NULL,
            ALTER COLUMN quantity SET NOT NULL;
        """)

        # Step 3: Ensure FK fk_pii_purchase_invoice_id exists
        cur.execute("""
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
        """)

        # Step 4: Drop old foreign keys if present
        print("Dropping old foreign keys...")
        cur.execute("""
            ALTER TABLE purchase_invoice_items 
            DROP CONSTRAINT IF EXISTS purchase_invoice_items_invoice_id_fkey,
            DROP CONSTRAINT IF EXISTS purchase_invoice_items_product_id_fkey;
        """)

        # Step 5: Drop unwanted columns from purchase_invoice_items
        print("Dropping unwanted columns from purchase_invoice_items...")
        for col in ["free_quantity", "base_unit", "tax_percent", "received_quantity", "product_id", "invoice_id"]:
            cur.execute(f"ALTER TABLE purchase_invoice_items DROP COLUMN IF EXISTS {col} CASCADE;")

        # Step 6: Drop unwanted columns from purchase_invoices (subtotal, tax_amount)
        print("Dropping subtotal and tax_amount from purchase_invoices...")
        for col in ["subtotal", "tax_amount"]:
            cur.execute(f"ALTER TABLE purchase_invoices DROP COLUMN IF EXISTS {col} CASCADE;")

        conn.commit()

        # Step 7: Inspect resulting schema
        print("\n=== UPDATED purchase_invoices COLUMNS ===")
        cur.execute("""
            SELECT column_name, data_type, is_nullable
            FROM information_schema.columns
            WHERE table_name = 'purchase_invoices'
            ORDER BY ordinal_position;
        """)
        for r in cur.fetchall():
            print(f"  {r[0]}: {r[1]} (nullable: {r[2]})")

        print("\n=== UPDATED purchase_invoice_items COLUMNS ===")
        cur.execute("""
            SELECT column_name, data_type, is_nullable
            FROM information_schema.columns
            WHERE table_name = 'purchase_invoice_items'
            ORDER BY ordinal_position;
        """)
        for r in cur.fetchall():
            print(f"  {r[0]}: {r[1]} (nullable: {r[2]})")

    conn.close()
    print("\nMigration completed successfully!")

if __name__ == "__main__":
    run_migration()
