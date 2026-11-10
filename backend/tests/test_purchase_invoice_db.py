"""Unit tests for Module 4 PostgreSQL Data Access Layer."""

import pytest
from datetime import date, datetime, timezone

from app.modules.purchase_invoice_scanning.db import (
    find_duplicate_invoice,
    check_idempotency_key,
    find_invoice_by_file_hash,
    insert_purchase_invoice,
    get_purchase_invoice,
    list_purchase_invoices,
)
from tests.mock_pg import MockPgPool


def test_no_mongodb_dependencies_in_module_4_db() -> None:
    """Verify that Module 4 db layer does not import or use pymongo."""
    import inspect
    import app.modules.purchase_invoice_scanning.db as db_mod

    source = inspect.getsource(db_mod)
    for line in source.splitlines():
        trimmed = line.strip()
        if trimmed.startswith(("import ", "from ")):
            assert "pymongo" not in trimmed, f"Unexpected pymongo import: {line}"
            assert "motor" not in trimmed, f"Unexpected motor import: {line}"


@pytest.mark.anyio
async def test_insert_and_get_purchase_invoice() -> None:
    """Verify inserting header and line items, then reading them back."""
    pool = MockPgPool()
    
    header = {
        "id": "PINV-2026-0001",
        "store_id": "store_test",
        "supplier_id": "SUPP-001",
        "po_id": "PO-100",
        "invoice_number": "INV-8822",
        "invoice_date": date(2026, 10, 15),
        "subtotal": 500.0,
        "tax_amount": 60.0,
        "grand_total": 560.0,
        "ocr_image_url": "store_test/PINV-2026-0001/bill.pdf",
        "payment_status": "UNPAID",
        "idempotency_key": "hash_abc_123",
    }
    items = [
        {
            "id": "ITEM-1",
            "product_id": "PROD-A",
            "batch_number": "BATCH-01",
            "expiry_date": date(2027, 5, 1),
            "received_quantity": 10.0,
            "free_quantity": 1.0,
            "base_unit": "box",
            "mrp": 60.0,
            "purchase_rate": 50.0,
            "tax_percent": 12.0,
            "line_total": 560.0,
        }
    ]

    inv_id = await insert_purchase_invoice(pool, header, items)
    assert inv_id == "PINV-2026-0001"

    fetched = await get_purchase_invoice(pool, store_id="store_test", invoice_id="PINV-2026-0001")
    assert fetched is not None
    assert fetched["id"] == "PINV-2026-0001"
    assert fetched["supplier_id"] == "SUPP-001"
    assert fetched["invoice_number"] == "INV-8822"
    assert fetched["grand_total"] == 560.0
    assert fetched["payment_status"] == "UNPAID"
    assert len(fetched["items"]) == 1
    assert fetched["items"][0]["batch_number"] == "BATCH-01"


@pytest.mark.anyio
async def test_find_duplicate_invoice() -> None:
    """Verify duplicate check by store, supplier, and invoice number."""
    pool = MockPgPool()
    
    header = {
        "id": "PINV-2026-0002",
        "store_id": "store_test",
        "supplier_id": "SUPP-002",
        "invoice_number": "INV-9900",
        "invoice_date": date(2026, 10, 16),
        "idempotency_key": "key_uniq_1",
    }
    await insert_purchase_invoice(pool, header)

    # Found duplicate
    dup = await find_duplicate_invoice(
        pool,
        store_id="store_test",
        supplier_id="SUPP-002",
        invoice_number="INV-9900",
    )
    assert dup is not None
    assert dup["id"] == "PINV-2026-0002"

    # Exclude ID
    dup_excluded = await find_duplicate_invoice(
        pool,
        store_id="store_test",
        supplier_id="SUPP-002",
        invoice_number="INV-9900",
        exclude_id="PINV-2026-0002",
    )
    assert dup_excluded is None

    # Different supplier
    dup_other = await find_duplicate_invoice(
        pool,
        store_id="store_test",
        supplier_id="SUPP-999",
        invoice_number="INV-9900",
    )
    assert dup_other is None


@pytest.mark.anyio
async def test_check_idempotency_and_file_hash() -> None:
    """Verify idempotency key and file hash duplicate detection."""
    pool = MockPgPool()
    
    header = {
        "id": "PINV-2026-0003",
        "store_id": "store_test",
        "supplier_id": "SUPP-003",
        "invoice_number": "INV-100",
        "idempotency_key": "sha256_mock_hash",
    }
    await insert_purchase_invoice(pool, header)

    match = await check_idempotency_key(pool, "store_test", "sha256_mock_hash")
    assert match is not None
    assert match["id"] == "PINV-2026-0003"

    file_match = await find_invoice_by_file_hash(pool, "store_test", "sha256_mock_hash")
    assert file_match is not None
    assert file_match["id"] == "PINV-2026-0003"


@pytest.mark.anyio
async def test_list_purchase_invoices() -> None:
    """Verify paginated listing of invoices for a store."""
    pool = MockPgPool()
    
    for i in range(3):
        header = {
            "id": f"PINV-2026-00{i}",
            "store_id": "store_test",
            "supplier_id": f"SUPP-{i}",
            "invoice_number": f"INV-{i}",
            "idempotency_key": f"key_{i}",
        }
        await insert_purchase_invoice(pool, header)

    items, total = await list_purchase_invoices(pool, store_id="store_test", page=1, page_size=10)
    assert total == 3
    assert len(items) == 3
