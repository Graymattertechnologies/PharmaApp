"""End-to-End Verification of Module 4 Purchase Invoice & Multi-Medicine Extraction and Live PostgreSQL Saving."""

import asyncio
import os
import sys
from datetime import date

# Ensure backend root is on sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

if sys.platform == "win32":
    asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())

import psycopg_pool
from app.modules.purchase_invoice_scanning.db import (
    insert_purchase_invoice,
    get_purchase_invoice,
)
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser


async def main():
    print("=" * 70)
    print("MODULE 4: INVOICE & MEDICINE LEVEL EXTRACTION & PG PERSISTENCE VERIFICATION")
    print("=" * 70)

    # 1. OCR Text with multiple medicine items, actual invoice number, PO number, GSTIN, batch numbers
    raw_invoice_ocr = """
    SRI BALAJI PHARMACEUTICAL DISTRIBUTORS
    Plot No 44, Phase 2, Industrial Estate, Hyderabad - 500037
    GSTIN: 36AABCS1234F1Z5
    DL No: TG-HYD-2021-9988
    TAX INVOICE / BILL OF SUPPLY

    Invoice No: SB-2026-9045
    Invoice Date: 2026-10-24
    P.O. Number: PO-88310

    ----------------------------------------------------------------------------------------------------
    S.No  Medicine Name                Batch No   Exp Date   Qty   Purchase Rate    MRP      Line Total
    ----------------------------------------------------------------------------------------------------
    1     Paracetamol 650mg Tabs       BT-PAR01   2027-11    50    2.40             3.50     120.00
    2     Amoxicillin 500mg Caps       BT-AMX02   2028-03    30    8.50            12.00     255.00
    3     Cetirizine 10mg Tablets      BT-CET03   2027-08    100   1.20             2.00     120.00
    4     Azithromycin 500mg Tabs      BT-AZI04   2028-01    20   18.00            25.00     360.00
    ----------------------------------------------------------------------------------------------------
    Sub Total: 855.00
    Total GST (12%): 102.60
    Round Off: 0.40
    Grand Total: 958.00
    ----------------------------------------------------------------------------------------------------
    """

    # 2. OCR Extraction
    parsed = fallback_rule_based_parser(raw_invoice_ocr)

    print("\n[STEP 1: INVOICE-LEVEL EXTRACTION RESULT]")
    print(f"  * Extracted Invoice Number : {parsed.get('invoice_number')}")
    print(f"  * Extracted Invoice Date   : {parsed.get('invoice_date')}")
    print(f"  * Extracted Grand Total    : Rs. {parsed.get('total_amount')}")
    print(f"  * Extracted Supplier GSTIN : {parsed.get('supplier_gstin')}")
    print(f"  * Extracted PO Number      : {parsed.get('purchase_order_number')}")

    # Verify no confusion between invoice number, PO, GSTIN
    assert parsed.get("invoice_number") == "SB-2026-9045", f"Wrong invoice number: {parsed.get('invoice_number')}"
    assert parsed.get("invoice_number") != parsed.get("supplier_gstin")
    assert parsed.get("invoice_number") != parsed.get("purchase_order_number")
    assert parsed.get("invoice_date") == "2026-10-24"
    assert parsed.get("total_amount") == 958.00

    print("\n[STEP 2: MEDICINE-LEVEL EXTRACTION RESULT (7 BUSINESS FIELDS)]")
    items = parsed.get("items", [])
    print(f"  Total Medicine Items Found: {len(items)}")
    assert len(items) == 4, f"Expected 4 medicine items, found {len(items)}"

    for idx, item in enumerate(items, start=1):
        print(f"\n  --- Medicine Item {idx} ---")
        print(f"    1. Medicine Name  : {item.get('product_name')}")
        print(f"    2. Quantity       : {item.get('received_quantity')}")
        print(f"    3. Expiry Date    : {item.get('expiry_date')}")
        print(f"    4. Batch Number   : {item.get('batch_number')}")
        print(f"    5. Purchase Rate  : Rs. {item.get('purchase_rate')}")
        print(f"    6. MRP            : Rs. {item.get('mrp')}")
        print(f"    7. Line Total     : Rs. {item.get('line_total')}")

        # Assert all 7 fields are present and valid
        assert item.get("product_name"), f"Missing product_name on item {idx}"
        assert item.get("received_quantity") > 0, f"Invalid quantity on item {idx}"
        assert item.get("expiry_date"), f"Missing expiry on item {idx}"
        assert item.get("batch_number"), f"Missing batch on item {idx}"
        assert item.get("purchase_rate") > 0, f"Invalid rate on item {idx}"
        assert item.get("mrp") > 0, f"Invalid mrp on item {idx}"
        assert item.get("line_total") > 0, f"Invalid line total on item {idx}"

    # 3. PostgreSQL Persistence Verification
    db_url = "postgresql://postgres:sravani@localhost:5432/pharmacy_db"
    pool = psycopg_pool.AsyncConnectionPool(conninfo=db_url, min_size=1, max_size=3, open=False)
    await pool.open()

    store_id = "STORE-VERIF-01"
    system_invoice_id = f"PINV-2026-V{os.urandom(3).hex().upper()}"
    unique_inv_num = f"{parsed['invoice_number']}-{os.urandom(2).hex().upper()}"

    header = {
        "id": system_invoice_id,
        "store_id": store_id,
        "supplier_name": parsed["supplier_name"],
        "invoice_number": unique_inv_num,
        "invoice_date": parsed["invoice_date"],
        "subtotal": parsed["subtotal"],
        "tax_amount": parsed["total_tax"],
        "grand_total": parsed["total_amount"],
        "payment_status": "CONFIRMED",
        "idempotency_key": f"idem-{system_invoice_id}",
    }

    pg_items = []
    for it in items:
        pg_items.append({
            "medicine_name": it["product_name"],
            "raw_medicine_name": it["product_name"],
            "product_name": it["product_name"],
            "batch_number": it["batch_number"],
            "expiry_date": it["expiry_date"],
            "quantity": it["received_quantity"],
            "received_quantity": it["received_quantity"],
            "free_quantity": 0,
            "base_unit": it["base_unit"],
            "mrp": it["mrp"],
            "purchase_rate": it["purchase_rate"],
            "tax_percent": it["tax_percentage"],
            "line_total": it["line_total"],
        })

    saved_id = await insert_purchase_invoice(pool, header, pg_items)
    print(f"\n[STEP 3: SAVED TO POSTGRESQL]")
    print(f"  * Unique System Invoice ID generated : {saved_id}")
    assert saved_id == system_invoice_id

    # 4. Retrieval and Database Record Verification
    retrieved = await get_purchase_invoice(pool, store_id, saved_id)
    print("\n[STEP 4: RETRIEVED POSTGRESQL RECORDS]")
    print("  Header (`purchase_invoices`):")
    print(f"    - ID (System ID)        : {retrieved['id']}")
    print(f"    - Invoice Number        : {retrieved['invoice_number']}")
    print(f"    - Invoice Date          : {retrieved['invoice_date']}")
    print(f"    - Grand Total           : Rs. {retrieved['grand_total']}")
    print(f"    - Payment Status        : {retrieved['payment_status']}")
    print(f"    - Created At            : {retrieved['created_at']}")
    print(f"    - Updated At            : {retrieved.get('updated_at')}")

    assert retrieved.get("updated_at") is not None, "Missing updated_at on purchase_invoices"

    print(f"\n  Items (`purchase_invoice_items`) [{len(retrieved['items'])} items]:")
    for idx, r_item in enumerate(retrieved["items"], start=1):
        print(f"    Item {idx}:")
        print(f"      - ID (PITEM ID)       : {r_item['id']}")
        print(f"      - Purchase Inv FK     : {r_item.get('purchase_invoice_id')}")
        print(f"      - 1. Medicine Name    : {r_item['medicine_name']}")
        print(f"      - 2. Quantity         : {r_item['quantity']}")
        print(f"      - 3. Expiry Date      : {r_item['expiry_date']}")
        print(f"      - 4. Batch Number     : {r_item['batch_number']}")
        print(f"      - 5. Purchase Rate    : Rs. {r_item['purchase_rate']}")
        print(f"      - 6. MRP              : Rs. {r_item['mrp']}")
        print(f"      - 7. Line Total       : Rs. {r_item['line_total']}")

        assert r_item["purchase_invoice_id"] == system_invoice_id
        assert r_item["medicine_name"]
        assert float(r_item["quantity"]) > 0
        assert r_item["batch_number"]
        assert r_item["expiry_date"]
        assert float(r_item["purchase_rate"]) > 0
        assert float(r_item["mrp"]) > 0
        assert float(r_item["line_total"]) > 0

    assert retrieved["id"] == system_invoice_id
    assert retrieved["invoice_number"] == unique_inv_num
    assert str(retrieved["invoice_date"]) == "2026-10-24"
    assert float(retrieved["grand_total"]) == 958.00
    assert len(retrieved["items"]) == 4

    await pool.close()
    print("\n" + "=" * 70)
    print("ALL VERIFICATIONS COMPLETED SUCCESSFULLY WITH 100% ACCURACY!")
    print("=" * 70)


if __name__ == "__main__":
    asyncio.run(main())
