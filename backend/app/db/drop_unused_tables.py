"""Drop unused tables: products, purchase_orders, stores, suppliers.

Steps:
1. Drop foreign key constraints on purchase_invoices referencing stores, suppliers, purchase_orders.
2. Add supplier_name column to purchase_invoices if missing (to store supplier name directly without a joined table).
3. Drop tables: products, purchase_orders, stores, suppliers CASCADE.
4. Verify remaining tables in public schema.
"""

import psycopg

DB_URL = "postgresql://postgres:sravani@localhost:5432/pharmacy_db"

def drop_tables():
    print("Connecting to PostgreSQL...")
    conn = psycopg.connect(DB_URL)
    with conn.cursor() as cur:
        # Step 1: Drop foreign key constraints from purchase_invoices
        print("Dropping foreign key constraints from purchase_invoices...")
        cur.execute("""
            ALTER TABLE purchase_invoices 
            DROP CONSTRAINT IF EXISTS purchase_invoices_store_id_fkey,
            DROP CONSTRAINT IF EXISTS purchase_invoices_supplier_id_fkey,
            DROP CONSTRAINT IF EXISTS purchase_invoices_po_id_fkey;
        """)

        # Step 2: Ensure supplier_name column exists directly on purchase_invoices
        print("Ensuring supplier_name column exists on purchase_invoices...")
        cur.execute("""
            ALTER TABLE purchase_invoices 
            ADD COLUMN IF NOT EXISTS supplier_name VARCHAR(255);
        """)

        # Step 3: Drop the tables
        for tbl in ["products", "purchase_orders", "stores", "suppliers"]:
            print(f"Dropping table {tbl} CASCADE...")
            cur.execute(f"DROP TABLE IF EXISTS {tbl} CASCADE;")

        conn.commit()

        # Step 4: Verify remaining tables
        print("\n=== Remaining Tables in PostgreSQL (public schema) ===")
        cur.execute("""
            SELECT table_name 
            FROM information_schema.tables 
            WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
            ORDER BY table_name;
        """)
        for r in cur.fetchall():
            print(f"  - {r[0]}")

    conn.close()
    print("\nTables products, purchase_orders, stores, and suppliers successfully removed!")

if __name__ == "__main__":
    drop_tables()
