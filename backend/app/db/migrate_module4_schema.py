"""Database migration script for Module 4: Purchase Invoice Scanning & Inward.

Ensures schema alignment:
1. `purchase_invoices`:
   - id (Primary Key)
   - invoice_number
   - invoice_date
   - grand_total
   - created_at
   - updated_at (added if missing, populated from created_at)

2. `purchase_invoice_items`:
   - id (Primary Key)
   - purchase_invoice_id (Foreign Key to purchase_invoices.id)
   - medicine_name
   - quantity
   - expiry_date
   - batch_number
   - purchase_rate
   - mrp
   - line_total

3. Preserves existing data, foreign keys, and existing columns (invoice_id, product_id, received_quantity)
   for full backward compatibility across all modules.
"""

import asyncio
import os
import sys

# Ensure backend root is on sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

if sys.platform == "win32":
    asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())

import psycopg


async def migrate():
    db_url = "postgresql://postgres:sravani@localhost:5432/pharmacy_db"
    print("Connecting to PostgreSQL...")
    conn = await psycopg.AsyncConnection.connect(db_url)
    async with conn.transaction():
        async with conn.cursor() as cur:
            # 1. Update purchase_invoices: add updated_at
            print("Migrating purchase_invoices...")
            await cur.execute("""
                ALTER TABLE purchase_invoices 
                ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
            """)
            await cur.execute("""
                UPDATE purchase_invoices 
                SET updated_at = created_at 
                WHERE updated_at IS NULL;
            """)

            # 2. Update purchase_invoice_items: add medicine_name, quantity, purchase_invoice_id
            print("Migrating purchase_invoice_items...")
            await cur.execute("""
                ALTER TABLE purchase_invoice_items 
                ADD COLUMN IF NOT EXISTS medicine_name VARCHAR(255);
            """)
            await cur.execute("""
                ALTER TABLE purchase_invoice_items 
                ADD COLUMN IF NOT EXISTS quantity NUMERIC(12, 3);
            """)
            await cur.execute("""
                ALTER TABLE purchase_invoice_items 
                ADD COLUMN IF NOT EXISTS purchase_invoice_id VARCHAR(32);
            """)

            # Backfill existing data
            await cur.execute("""
                UPDATE purchase_invoice_items pii
                SET medicine_name = COALESCE(p.name, pii.product_id, 'Medicine Item'),
                    quantity = COALESCE(pii.quantity, pii.received_quantity, 0.0),
                    purchase_invoice_id = COALESCE(pii.purchase_invoice_id, pii.invoice_id)
                FROM products p
                WHERE pii.product_id = p.id;
            """)

            await cur.execute("""
                UPDATE purchase_invoice_items
                SET medicine_name = COALESCE(medicine_name, product_id, 'Medicine Item'),
                    quantity = COALESCE(quantity, received_quantity, 0.0),
                    purchase_invoice_id = COALESCE(purchase_invoice_id, invoice_id)
                WHERE medicine_name IS NULL OR quantity IS NULL OR purchase_invoice_id IS NULL;
            """)

            # Add foreign key constraint for purchase_invoice_id if not present
            await cur.execute("""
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

            # Create trigger to keep updated_at automatically updated on purchase_invoices
            await cur.execute("""
                CREATE OR REPLACE FUNCTION update_purchase_invoices_updated_at()
                RETURNS TRIGGER AS $$
                BEGIN
                    NEW.updated_at = NOW();
                    RETURN NEW;
                END;
                $$ LANGUAGE plpgsql;

                DO $$
                BEGIN
                    IF NOT EXISTS (
                        SELECT 1 FROM pg_trigger WHERE tgname = 'trg_purchase_invoices_updated_at'
                    ) THEN
                        CREATE TRIGGER trg_purchase_invoices_updated_at
                        BEFORE UPDATE ON purchase_invoices
                        FOR EACH ROW
                        EXECUTE FUNCTION update_purchase_invoices_updated_at();
                    END IF;
                END $$;
            """)

    print("Migration executed successfully!")
    await conn.close()


if __name__ == "__main__":
    asyncio.run(migrate())
