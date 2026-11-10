"""Script to truncate all tables in pharmacy_db and clean up uploaded files.

Clears:
- purchase_invoice_items
- purchase_invoices
- purchase_orders
- products
- suppliers
- stores
- backend/uploads/purchase_invoices/
"""

import os
import shutil
from pathlib import Path
import psycopg

DB_URL = "postgresql://postgres:sravani@localhost:5432/pharmacy_db"

def clear_all_tables():
    print("Connecting to PostgreSQL...")
    conn = psycopg.connect(DB_URL)
    with conn.cursor() as cur:
        tables = [
            "purchase_invoice_items",
            "purchase_invoices",
            "purchase_orders",
            "products",
            "suppliers",
            "stores",
        ]
        print(f"Truncating tables: {', '.join(tables)} CASCADE...")
        cur.execute(f"TRUNCATE TABLE {', '.join(tables)} CASCADE;")
        conn.commit()

        print("\n=== Verification: Row Counts After Truncate ===")
        for t in tables:
            cur.execute(f"SELECT COUNT(*) FROM {t};")
            print(f"  {t}: {cur.fetchone()[0]}")

    conn.close()

    # Clean uploaded invoice files
    uploads_dir = Path(__file__).resolve().parent.parent.parent / "uploads" / "purchase_invoices"
    if uploads_dir.exists():
        print(f"\nCleaning uploaded invoice files in {uploads_dir}...")
        for item in uploads_dir.iterdir():
            if item.is_dir():
                shutil.rmtree(item, ignore_errors=True)
            elif item.name != ".gitignore":
                try:
                    item.unlink()
                except Exception:
                    pass
        print("Uploads directory cleaned.")

    print("\nAll tables and stored data successfully cleared!")

if __name__ == "__main__":
    clear_all_tables()
