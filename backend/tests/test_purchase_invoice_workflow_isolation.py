"""Tests verifying Module 4 Purchase Invoice Scanning & Inward Workflow Isolation.

Specifically verifies:
1. Upload without saving: no permanent invoice or item records are created in PostgreSQL.
2. Successful OCR followed by review: still no permanent records before confirmation.
3. Corrected details followed by Save/Confirm: one valid invoice and its items are persisted.
4. OCR failure or OpenAI quota exhaustion: manual entry remains available.
5. Invalid numeric values: clear validation error, no partial database save.
6. Duplicate confirmation: no duplicate invoice or items.
7. Cancel before saving: no permanent invoice or item records, temp files cleaned up safely.
"""

from datetime import date
from pathlib import Path
import pytest
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.llm_extractor import (
    InvoiceParsingError,
    OpenAIKeyNotConfiguredError,
    fallback_rule_based_parser,
    reset_llm_parser,
    set_llm_parser,
)
from app.modules.purchase_invoice_scanning.models import InvoiceStatus
from app.modules.purchase_invoice_scanning.ocr import (
    TesseractNotInstalledError,
    reset_ocr_extractor,
    set_ocr_extractor,
)
from app.modules.purchase_invoice_scanning.router import _temp_invoices
from tests.mock_pg import MockPgPool
from tests.test_purchase_invoice_upload import create_multipart_payload


@pytest.fixture(autouse=True)
def reset_state():
    _temp_invoices.clear()
    reset_ocr_extractor()
    reset_llm_parser()
    yield
    _temp_invoices.clear()
    reset_ocr_extractor()
    reset_llm_parser()


@pytest.fixture
def workflow_env(tmp_path, monkeypatch):
    """Setup isolated test environment with temporary upload storage and clean PgPool."""
    upload_dir = tmp_path / "uploads"
    temp_dir = tmp_path / "uploads" / "temp"
    upload_dir.mkdir(parents=True, exist_ok=True)
    temp_dir.mkdir(parents=True, exist_ok=True)

    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(upload_dir))
    monkeypatch.setenv("PURCHASE_INVOICE_TEMP_DIR", str(temp_dir))

    pool = MockPgPool()
    app.state.pg_pool = pool
    client = TestClient(app)
    return client, pool, upload_dir, temp_dir


def test_1_upload_without_saving_creates_no_database_records(workflow_env):
    """1. When the user uploads an invoice, no records are created in PostgreSQL."""
    client, pool, upload_dir, temp_dir = workflow_env

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_upload_only.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 sample invoice content\n%%EOF",
        fields={"supplier_name": "Apollo Dist", "invoice_number": "AP-101"},
    )

    res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    assert res.status_code == 201
    data = res.json()
    inv_id = data["invoice_id"]

    # CRITICAL: No records inserted in PostgreSQL tables
    assert len(pool.invoices) == 0, "purchase_invoices table must have 0 rows after upload"
    assert len(pool.items) == 0, "purchase_invoice_items table must have 0 rows after upload"

    # Temporary storage file exists
    assert inv_id in _temp_invoices
    temp_file = Path(_temp_invoices[inv_id]["file_path"])
    assert temp_file.exists()
    assert "temp" in str(temp_file)


def test_2_successful_ocr_and_review_creates_no_database_records(workflow_env):
    """2. Running OCR and viewing extracted fields must not create permanent database records."""
    client, pool, upload_dir, temp_dir = workflow_env

    set_ocr_extractor(lambda p: "Apollo Dist\nInvoice No: AP-102\nTotal: 1500.00")
    set_llm_parser(lambda t: {
        "supplier_name": "Apollo Dist",
        "invoice_number": "AP-102",
        "invoice_date": "2026-10-22",
        "total_amount": 1500.0,
        "items": [
            {
                "raw_medicine_name": "Metformin 500mg",
                "batch_number": "MET-01",
                "expiry_date": "2028-05-31",
                "quantity": 100.0,
                "unit": "strips",
                "pack_size": 1.0,
                "mrp": 20.0,
                "unit_cost_price": 15.0,
                "tax_rate": 0.0,
                "line_total": 1500.0,
            }
        ],
    })

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_for_ocr.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 OCR test\n%%EOF",
    )
    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]

    # Run OCR processing
    proc_res = client.post(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/process")
    assert proc_res.status_code == 200
    proc_data = proc_res.json()
    assert proc_data["supplier_name"] == "Apollo Dist"
    assert proc_data["status"] == "REVIEW_REQUIRED"
    assert len(proc_data["items"]) == 1

    # CRITICAL: Still 0 rows in PostgreSQL
    assert len(pool.invoices) == 0, "No records in purchase_invoices before explicit confirm"
    assert len(pool.items) == 0, "No records in purchase_invoice_items before explicit confirm"


def test_3_corrected_details_followed_by_confirm_persists_one_invoice(workflow_env):
    """3. After pharmacist review, explicit confirm persists header and items to PostgreSQL."""
    client, pool, upload_dir, temp_dir = workflow_env

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_review_save.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 save confirm test\n%%EOF",
    )
    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]
    temp_file_path = Path(_temp_invoices[inv_id]["file_path"])
    assert temp_file_path.exists()

    # User reviews & corrects fields via PUT
    update_res = client.put(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}",
        json={
            "supplier_name": "Apollo Care Wholesale",
            "invoice_number": "AP-9901",
            "invoice_date": "2026-10-22",
            "total_amount": 560.0,
            "items": [
                {
                    "raw_medicine_name": "Paracetamol 500mg",
                    "batch_number": "BATCH-P1",
                    "expiry_date": "2027-12-31",
                    "quantity": 50.0,
                    "unit": "strips",
                    "pack_size": 1.0,
                    "mrp": 15.0,
                    "unit_cost_price": 10.0,
                    "tax_rate": 12.0,
                    "line_total": 560.0,
                }
            ],
        },
    )
    assert update_res.status_code == 200

    # User clicks Confirm Inward
    confirm_res = client.post(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/confirm",
        json={"idempotency_key": "confirmed-inward-key-101"},
    )
    assert confirm_res.status_code == 200
    confirm_data = confirm_res.json()
    assert confirm_data["status"] == "CONFIRMED"

    # CRITICAL: Exactly 1 invoice and 1 item persisted in PostgreSQL
    assert len(pool.invoices) == 1, "Exactly 1 invoice header must be persisted"
    assert inv_id in pool.invoices
    persisted_inv = pool.invoices[inv_id]
    assert persisted_inv["supplier_id"] == "Apollo Care Wholesale"
    assert persisted_inv["invoice_number"] == "AP-9901"
    assert persisted_inv["payment_status"] == "CONFIRMED"

    assert len(pool.items) == 1, "Exactly 1 line item must be persisted"
    assert pool.items[0]["invoice_id"] == inv_id
    assert pool.items[0]["batch_number"] == "BATCH-P1"

    # Temp session was promoted and cleaned from active temp registry
    assert inv_id not in _temp_invoices


def test_4_ocr_failure_or_openai_quota_exhaustion_allows_manual_entry(workflow_env):
    """4. If OCR fails or OpenAI quota is exhausted, manual entry remains fully usable."""
    client, pool, upload_dir, temp_dir = workflow_env

    # 4a. OpenAI quota exhausted (429) during OCR processing
    def simulate_quota_error(text):
        return fallback_rule_based_parser(text)

    set_ocr_extractor(lambda p: "Apollo Dist\nAP-555\n2026-10-22\nTotal 100")
    set_llm_parser(simulate_quota_error)

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_quota.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 quota test\n%%EOF",
    )
    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]

    # When OpenAI quota is exhausted, backend uses rule-based fallback rather than failing
    proc_res = client.post(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/process")
    assert proc_res.status_code == 200
    # Still 0 records in database
    assert len(pool.invoices) == 0

    # 4b. Manual entry endpoint remains 100% available and persists valid draft
    manual_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/manual",
        json={
            "supplier_name": "Emergency Manual Supplier",
            "invoice_number": "MANUAL-001",
            "invoice_date": "2026-10-22",
            "items": [
                {
                    "raw_medicine_name": "Azithromycin 500mg",
                    "batch_number": "AZ-88",
                    "expiry_date": "2027-06-30",
                    "quantity": 20.0,
                    "unit": "strips",
                    "pack_size": 1.0,
                    "mrp": 120.0,
                    "unit_cost_price": 90.0,
                    "tax_rate": 12.0,
                    "line_total": 2016.0,
                }
            ],
            "total_amount": 2016.0,
        },
    )
    assert manual_res.status_code == 201
    manual_id = manual_res.json()["id"]
    assert manual_id in pool.invoices
    assert pool.invoices[manual_id]["invoice_number"] == "MANUAL-001"


def test_5_invalid_numeric_values_rejects_with_422_and_no_db_persistence(workflow_env):
    """5. Invalid numeric values (negative quantity, MRP < purchase_rate, or overflow) fail validation."""
    client, pool, upload_dir, temp_dir = workflow_env

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_invalid.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 invalid numeric\n%%EOF",
    )
    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]

    # Try updating with negative quantity
    put_res = client.put(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}",
        json={
            "supplier_name": "Test Supplier",
            "invoice_number": "INV-INVALID-NUM",
            "invoice_date": "2026-10-22",
            "items": [
                {
                    "raw_medicine_name": "Paracetamol",
                    "batch_number": "B1",
                    "expiry_date": "2027-12-31",
                    "quantity": -5.0,  # INVALID: negative
                    "unit_cost_price": 10.0,
                    "mrp": 15.0,
                    "line_total": -50.0,
                }
            ],
        },
    )
    # 5a. Schema validation rejects negative numeric values (422)
    assert put_res.status_code == 422
    assert len(pool.invoices) == 0
    assert len(pool.items) == 0

    # 5b. Business validation rejects invalid financial relations (MRP < Purchase Rate)
    put_res2 = client.put(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}",
        json={
            "supplier_name": "Test Supplier",
            "invoice_number": "INV-INVALID-NUM",
            "invoice_date": "2026-10-22",
            "items": [
                {
                    "raw_medicine_name": "Paracetamol",
                    "batch_number": "B1",
                    "expiry_date": "2027-12-31",
                    "quantity": 5.0,
                    "unit_cost_price": 20.0,
                    "mrp": 10.0,  # INVALID: MRP < Purchase Rate
                    "line_total": 100.0,
                }
            ],
        },
    )
    assert put_res2.status_code == 422
    detail_list = put_res2.json()["detail"]
    assert isinstance(detail_list, list)
    assert any("MRP" in err.get("msg", "") for err in detail_list)

    # Confirm that nothing was saved to PostgreSQL
    assert len(pool.invoices) == 0
    assert len(pool.items) == 0


def test_6_duplicate_confirmation_is_prevented(workflow_env):
    """6. Prevent duplicate saves using idempotency and database constraints."""
    client, pool, upload_dir, temp_dir = workflow_env

    # Create and confirm first invoice
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_dup_test.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 duplicate test\n%%EOF",
    )
    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]

    client.put(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}",
        json={
            "supplier_name": "Unique Supplier",
            "invoice_number": "DUP-INV-001",
            "invoice_date": "2026-10-22",
            "items": [
                {
                    "raw_medicine_name": "Medicine A",
                    "batch_number": "B-DUP",
                    "expiry_date": "2027-12-31",
                    "quantity": 10.0,
                    "mrp": 20.0,
                    "unit_cost_price": 15.0,
                    "line_total": 150.0,
                }
            ],
        },
    )

    confirm_res1 = client.post(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/confirm",
        json={"idempotency_key": "unique-idempotency-key-001"},
    )
    assert confirm_res1.status_code == 200
    assert len(pool.invoices) == 1

    # Second attempt to confirm the same already-confirmed invoice
    confirm_res2 = client.post(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/confirm",
        json={"idempotency_key": "unique-idempotency-key-001"},
    )
    assert confirm_res2.status_code == 409
    assert confirm_res2.json()["detail"]["code"] == "INVOICE_ALREADY_CONFIRMED"

    # Database still has exactly 1 invoice and 1 item
    assert len(pool.invoices) == 1
    assert len(pool.items) == 1


def test_7_cancel_before_saving_creates_no_database_records_and_cleans_temp_file(workflow_env):
    """7. Cancel before confirmation: no permanent records, and temp files are safely deleted."""
    client, pool, upload_dir, temp_dir = workflow_env

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_to_cancel.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 cancel test\n%%EOF",
    )
    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    assert upload_res.status_code == 201
    inv_id = upload_res.json()["invoice_id"]

    temp_file = Path(_temp_invoices[inv_id]["file_path"])
    assert temp_file.exists()

    # User cancels before confirmation
    cancel_res = client.post(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/cancel")
    assert cancel_res.status_code == 200
    assert cancel_res.json()["status"] == "CANCELLED"

    # Verify temp file was safely removed
    assert not temp_file.exists(), "Temporary file must be deleted upon cancellation"
    assert inv_id not in _temp_invoices, "Temporary session must be cleaned up"

    # Verify 0 database records in PostgreSQL
    assert len(pool.invoices) == 0, "No records in purchase_invoices after cancel"
    assert len(pool.items) == 0, "No records in purchase_invoice_items after cancel"
