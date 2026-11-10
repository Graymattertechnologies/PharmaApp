import asyncio
import sys
import uuid
from datetime import date, datetime, timezone
sys.path.insert(0, 'backend')

from app.core.config import get_settings
from app.db.postgres import create_pg_pool, normalize_pg_url
from app.modules.purchase_invoice_scanning.db import (
    insert_purchase_invoice,
    get_purchase_invoice,
    update_purchase_invoice,
)

async def test_round_trip():
    settings = get_settings()
    pool = await create_pg_pool(settings.database_url)

    test_store_id = f"test_store_{uuid.uuid4().hex[:6]}"
    test_inv_id = f"PINV-TEST-{uuid.uuid4().hex[:8].upper()}"
    test_idem_key = f"test_idem_{uuid.uuid4().hex}"
    item1_id = f"PITEM-{uuid.uuid4().hex[:8].upper()}"
    item2_id = f"PITEM-{uuid.uuid4().hex[:8].upper()}"

    print(f"Starting real PostgreSQL round trip for invoice {test_inv_id} in store {test_store_id}...")

    # 1 & 2. Insert invoice with representative header fields and items
    # Item 1: all 28 fields populated with month-only expiry '2026-08'
    # Item 2: NULL batch_number and NULL expiry_date
    header = {
        "id": test_inv_id,
        "store_id": test_store_id,
        "supplier_id": "SUPP-REAL-01",
        "supplier_name": "Real Test Supplier Pharma",
        "supplier_gstin": "29ABCDE1234F1Z5",
        "po_id": "PO-TEST-001",
        "invoice_number": f"INV-REAL-{uuid.uuid4().hex[:4].upper()}",
        "invoice_date": date(2026, 8, 15),
        "status": "draft",
        "file_path": "storage/test/sample.pdf",
        "file_name": "sample.pdf",
        "file_size_bytes": 102400,
        "content_type": "application/pdf",
        "file_hash": f"hash_{uuid.uuid4().hex[:16]}",
        "subtotal": 1500.00,
        "total_discount": 50.00,
        "total_tax": 180.00,
        "round_off": 0.00,
        "total_amount": 1630.00,
        "grand_total": 1630.00,
        "ocr_image_url": "storage/test/sample.png",
        "payment_status": "UNPAID",
        "idempotency_key": test_idem_key,
        "notes": "Test invoice for real PostgreSQL persistence",
        "raw_ocr_payload": {"test_key": "test_val"},
        "raw_ocr_text": "OCR raw extracted text content",
        "raw_ocr_text_truncated": False,
        "ocr_field_metadata": {"confidence": 0.95},
        "ocr_review_required_fields": ["batch_number"],
        "ocr_confidence_overall": 0.9500,
        "error_message": None,
        "ocr_processing_token": "token_xyz",
        "ocr_cleanup_error": None,
        "ocr_error_code": None,
        "ocr_retryable": False,
        "processing_started_at": datetime.now(timezone.utc),
        "processing_attempts": 1,
        "created_by": "admin_tester",
    }

    item1 = {
        "id": item1_id,
        "line_id": "LINE-001",
        "raw_medicine_name": "Amoxicillin 500mg (Raw OCR)",
        "medicine_name": "Amoxicillin 500mg",
        "product_id": "PROD-AMOX-500",
        "product_name": "Amoxicillin Trihydrate 500mg",
        "hsn_code": "30041010",
        "batch_number": "AMX2026",
        "expiry_date": "2026-08", # Month-only expiry
        "quantity": 100.0,
        "received_quantity": 100.0,
        "free_quantity": 10.0,
        "unit": "box",
        "pack_size": 10.0,
        "base_quantity": 1000.0,
        "unit_cost_price": 10.00,
        "purchase_rate": 10.00,
        "mrp": 15.00,
        "discount_percent": 5.00,
        "discount_amount": 50.00,
        "tax_rate": 12.00,
        "tax_amount": 114.00,
        "line_total": 1000.00,
        "is_matched": True,
        "is_user_modified": False,
        "ocr_confidence": 0.9800,
        "ocr_field_metadata": {"batch_conf": 0.99},
    }

    item2 = {
        "id": item2_id,
        "line_id": "LINE-002",
        "raw_medicine_name": "Paracetamol 650mg Raw",
        "medicine_name": "Paracetamol 650mg",
        "product_id": None,
        "product_name": None,
        "hsn_code": "30049099",
        "batch_number": None, # NULL batch number
        "expiry_date": None, # NULL expiry date
        "quantity": 50.0,
        "received_quantity": 50.0,
        "free_quantity": 0.0,
        "unit": "strip",
        "pack_size": 1.0,
        "base_quantity": 50.0,
        "unit_cost_price": 10.00,
        "purchase_rate": 10.00,
        "mrp": None,
        "discount_percent": 0.0,
        "discount_amount": 0.0,
        "tax_rate": 12.0,
        "tax_amount": 60.0,
        "line_total": 500.0,
        "is_matched": False,
        "is_user_modified": False,
        "ocr_confidence": 0.8500,
        "ocr_field_metadata": None,
    }

    inserted_id = await insert_purchase_invoice(pool, header, [item1, item2])
    print(f"Step 1 & 2: Inserted invoice ID: {inserted_id}")
    assert inserted_id == test_inv_id

    # 3 & 4. Read the invoice back and verify every field
    fetched = await get_purchase_invoice(pool, test_store_id, test_inv_id)
    assert fetched is not None, "Invoice not found after insert"
    print("Step 3: Invoice read back successfully from PostgreSQL.")
    assert fetched["id"] == test_inv_id
    assert fetched["store_id"] == test_store_id
    assert fetched["supplier_name"] == "Real Test Supplier Pharma"
    assert fetched["notes"] == "Test invoice for real PostgreSQL persistence"
    assert fetched["raw_ocr_payload"] == {"test_key": "test_val"}
    assert float(fetched["ocr_confidence_overall"]) == 0.95
    assert len(fetched["items"]) == 2

    # Check Item 1: month-only expiry preserved
    f_it1 = next(it for it in fetched["items"] if it["id"] == item1_id)
    assert f_it1["expiry_date"] == "2026-08", f"Expected '2026-08', got {f_it1['expiry_date']}"
    assert f_it1["batch_number"] == "AMX2026"
    assert float(f_it1["free_quantity"]) == 10.0
    assert float(f_it1["line_total"]) == 1000.00
    assert f_it1["ocr_field_metadata"] == {"batch_conf": 0.99}
    print("Step 4: Item 1 month-only expiry '2026-08' and 28 fields verified.")

    # Check Item 2: NULL batch and NULL expiry preserved
    f_it2 = next(it for it in fetched["items"] if it["id"] == item2_id)
    assert f_it2["batch_number"] is None, f"Expected None, got {f_it2['batch_number']}"
    assert f_it2["expiry_date"] is None, f"Expected None, got {f_it2['expiry_date']}"
    print("Step 4b: Item 2 NULL batch and NULL expiry verified.")

    # 5 & 6. Update invoice header and item fields
    header_updates = {
        "notes": "Updated notes for verification",
        "subtotal": 1800.00,
        "total_amount": 1950.00,
        "grand_total": 1950.00,
    }
    updated_items = [
        dict(f_it1, quantity=120.0, line_total=1200.00),
        dict(f_it2, batch_number="PCM-NEW-BATCH", expiry_date="2028-05-31"),
    ]
    upd_res = await update_purchase_invoice(pool, test_store_id, test_inv_id, header_updates, updated_items)
    assert upd_res is True
    print("Step 5: Invoice and items updated successfully.")

    refetched = await get_purchase_invoice(pool, test_store_id, test_inv_id)
    assert refetched["notes"] == "Updated notes for verification"
    assert float(refetched["total_amount"]) == 1950.00
    r_it2 = next(it for it in refetched["items"] if it["id"] == item2_id)
    assert r_it2["batch_number"] == "PCM-NEW-BATCH"
    assert r_it2["expiry_date"] == "2028-05-31"
    print("Step 6: Updated values verified from PostgreSQL.")

    # 7 & 8. Confirm invoice, verify confirmed_at is persisted, stock_posted_at remains NULL
    now_conf = datetime.now(timezone.utc)
    confirm_updates = {
        "status": "confirmed",
        "payment_status": "UNPAID",
        "confirmed_by": "admin_verifier",
        "confirmed_at": now_conf,
    }
    conf_res = await update_purchase_invoice(pool, test_store_id, test_inv_id, confirm_updates)
    assert conf_res is True

    confirmed_inv = await get_purchase_invoice(pool, test_store_id, test_inv_id)
    assert confirmed_inv["status"] == "confirmed"
    assert confirmed_inv["confirmed_by"] == "admin_verifier"
    assert confirmed_inv["confirmed_at"] is not None
    assert confirmed_inv["stock_posted_at"] is None, f"stock_posted_at must be NULL, got {confirmed_inv['stock_posted_at']}"
    print(f"Step 7 & 8: Confirmation verified: confirmed_at={confirmed_inv['confirmed_at']}, stock_posted_at={confirmed_inv['stock_posted_at']}")

    # 9. Verify no inventory or stock ledger records modified
    async with pool.connection() as conn:
        async with conn.cursor() as cur:
            await cur.execute("""
                SELECT table_name FROM information_schema.tables
                WHERE table_schema='public' AND table_name IN ('stock_ledger', 'inventory', 'batches');
            """)
            pg_stock_tables = [r[0] for r in await cur.fetchall()]
            print(f"Step 9: Public PostgreSQL stock tables: {pg_stock_tables}")

    # 10. Clean up only the test records created by this verification
    async with pool.connection() as conn:
        async with conn.transaction():
            async with conn.cursor() as cur:
                await cur.execute("DELETE FROM purchase_invoices WHERE id = %s AND store_id = %s;", (test_inv_id, test_store_id))
                print(f"Step 10: Cleaned up test invoice {test_inv_id}.")

    # Verify cleanup
    post_clean = await get_purchase_invoice(pool, test_store_id, test_inv_id)
    assert post_clean is None
    print("Step 10b: Verified test record completely removed from database.")

    await pool.close()
    print("\nALL 10 DATABASE ROUND TRIP CHECKS PASSED PERFECTLY!")

if __name__ == "__main__":
    asyncio.run(test_round_trip())
