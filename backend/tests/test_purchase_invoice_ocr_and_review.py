"""Tests for Module 4 OCR extraction, OpenAI parsing, Review & Edit, and Validation."""

import json
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock
import pytest
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.llm_extractor import (
    OpenAIKeyNotConfiguredError,
    parse_invoice_text_with_openai,
    reset_llm_parser,
    set_llm_parser,
)
from app.modules.purchase_invoice_scanning.models import InvoiceStatus
from app.modules.purchase_invoice_scanning.ocr import (
    TesseractNotInstalledError,
    UnreadableImageError,
    extract_text_from_file,
    reset_ocr_extractor,
    set_ocr_extractor,
)
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft
from tests.mock_pg import MockPgPool


@pytest.fixture(autouse=True)
def cleanup_hooks():
    """Ensure mock hooks are reset between tests."""
    reset_ocr_extractor()
    reset_llm_parser()
    yield
    reset_ocr_extractor()
    reset_llm_parser()


@pytest.fixture
def mock_db_with_invoice(tmp_path, monkeypatch):
    """Fixture providing a mock database with a pre-created draft invoice."""
    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(tmp_path))
    
    # Create sample file on disk
    store_dir = tmp_path / "test_store" / "PINV-TEST-001"
    store_dir.mkdir(parents=True)
    sample_file = store_dir / "invoice.png"
    sample_file.write_bytes(b"\x89PNG\r\n\x1a\nFake PNG content with valid size")
    
    pg_pool = MockPgPool()
    app.state.pg_pool = pg_pool
    
    # Insert invoice header in mock pool
    pg_pool.invoices["PINV-TEST-001"] = {
        "id": "PINV-TEST-001",
        "store_id": "test_store",
        "supplier_id": None,
        "invoice_number": None,
        "invoice_date": None,
        "subtotal": 0.0,
        "tax_amount": 0.0,
        "grand_total": 0.0,
        "ocr_image_url": "test_store/PINV-TEST-001/invoice.png",
        "payment_status": "UNPAID",
        "idempotency_key": "test_hash_001",
        "created_at": "2026-10-22T10:00:00Z",
    }
    return pg_pool, sample_file


# ─────────────────────────────────────────────────────────────────────────────
# 1. OCR Unit Tests
# ─────────────────────────────────────────────────────────────────────────────

@pytest.mark.anyio
async def test_ocr_extract_unreadable_image_raises_error(tmp_path):
    blank_file = tmp_path / "blank.png"
    blank_file.write_text("")
    set_ocr_extractor(lambda p: "    \n\t  ")

    with pytest.raises(UnreadableImageError) as exc_info:
        await extract_text_from_file(blank_file)
    assert "no readable text" in str(exc_info.value).lower()


@pytest.mark.anyio
async def test_ocr_extract_valid_text_succeeds(tmp_path):
    img_file = tmp_path / "bill.png"
    img_file.write_text("Dummy")
    sample_text = "MedPlus Pharma Dist\nInvoice: INV-1004\nParacetamol 500mg Batch: BAT-1 Exp: 2027-10 Qty: 20 Rate: 15.00 Total: 300.00"
    set_ocr_extractor(lambda p: sample_text)

    text = await extract_text_from_file(img_file)
    assert "MedPlus Pharma Dist" in text
    assert "INV-1004" in text


# ─────────────────────────────────────────────────────────────────────────────
# 2. LLM Extractor Unit Tests
# ─────────────────────────────────────────────────────────────────────────────

@pytest.mark.anyio
async def test_llm_extractor_raises_when_key_unconfigured(monkeypatch):
    monkeypatch.setenv("OPENAI_API_KEY", "")
    from app.core.config import get_settings
    get_settings.cache_clear()

    with pytest.raises(OpenAIKeyNotConfiguredError):
        await parse_invoice_text_with_openai("Some OCR text")


@pytest.mark.anyio
async def test_llm_extractor_custom_parser_success():
    mock_json = {
        "supplier_name": "Apollo Care Distributors",
        "supplier_gstin": "36AAAAA0000A1Z5",
        "invoice_number": "APO-9988",
        "invoice_date": "2026-10-18",
        "subtotal": 1000.0,
        "total_tax": 120.0,
        "round_off": 0.0,
        "total_amount": 1120.0,
        "items": [
            {
                "raw_medicine_name": "Azithromycin 500mg",
                "batch_number": "AZ-2026",
                "expiry_date": "2028-06-30",
                "quantity": 10.0,
                "unit": "strips",
                "pack_size": 1.0,
                "mrp": 150.0,
                "unit_cost_price": 100.0,
                "tax_rate": 12.0,
                "line_total": 1120.0,
            }
        ],
    }
    set_llm_parser(lambda text: mock_json)

    result = await parse_invoice_text_with_openai("Raw OCR text")
    assert result["supplier_name"] == "Apollo Care Distributors"
    assert len(result["items"]) == 1
    assert result["items"][0]["batch_number"] == "AZ-2026"


# ─────────────────────────────────────────────────────────────────────────────
# 3. Validator Unit Tests
# ─────────────────────────────────────────────────────────────────────────────

def test_validator_detects_missing_required_fields():
    invalid_invoice = {
        "supplier_name": "",
        "invoice_number": "",
        "invoice_date": None,
        "items": [],
    }
    result = validate_invoice_draft(invalid_invoice)
    assert not result.is_valid
    assert not result.can_confirm
    fields_with_errors = [e.field for e in result.errors]
    assert "supplier_name" in fields_with_errors
    assert "invoice_number" in fields_with_errors
    assert "invoice_date" in fields_with_errors
    assert "items" in fields_with_errors


def test_validator_detects_expired_medicine():
    invoice = {
        "supplier_name": "Care Meds",
        "invoice_number": "INV-123",
        "invoice_date": "2026-10-15",
        "subtotal": 100.0,
        "tax_amount": 12.0,
        "grand_total": 112.0,
        "items": [
            {
                "raw_medicine_name": "Old Cough Syrup",
                "batch_number": "EXP-01",
                "expiry_date": "2024-01-01",  # Past date
                "quantity": 5.0,
                "unit_cost_price": 20.0,
                "line_total": 100.0,
            }
        ],
    }
    result = validate_invoice_draft(invoice)
    assert not result.is_valid
    assert any("expired" in e.message.lower() for e in result.errors)


def test_validator_passes_valid_invoice():
    valid_invoice = {
        "supplier_name": "Apollo Pharmacy Distributors",
        "invoice_number": "AP-7788",
        "invoice_date": "2026-10-20",
        "subtotal": 500.0,
        "tax_amount": 60.0,
        "grand_total": 560.0,
        "items": [
            {
                "raw_medicine_name": "Paracetamol 650mg",
                "batch_number": "BATCH-99",
                "expiry_date": "2028-12-31",
                "quantity": 50.0,
                "unit_cost_price": 10.0,
                "line_total": 500.0,
            }
        ],
    }
    result = validate_invoice_draft(valid_invoice)
    assert result.is_valid
    assert result.can_confirm
    assert len(result.errors) == 0


# ─────────────────────────────────────────────────────────────────────────────
# 4. End-to-End Review & Edit API Endpoints Tests
# ─────────────────────────────────────────────────────────────────────────────

def test_process_ocr_flow_and_review(mock_db_with_invoice):
    pg_pool, sample_file = mock_db_with_invoice
    
    # Setup mock OCR and LLM
    set_ocr_extractor(lambda p: "Sample extracted text from bill image")
    set_llm_parser(lambda t: {
        "supplier_name": "MedPlus Wholesale",
        "invoice_number": "INV-OCR-001",
        "invoice_date": "2026-10-18",
        "subtotal": 1000.0,
        "total_tax": 120.0,
        "total_amount": 1120.0,
        "items": [
            {
                "raw_medicine_name": "Amoxicillin 500mg",
                "batch_number": "AMX-10",
                "expiry_date": "2027-11-30",
                "quantity": 10.0,
                "unit": "strips",
                "pack_size": 1.0,
                "mrp": 120.0,
                "unit_cost_price": 100.0,
                "tax_rate": 12.0,
                "line_total": 1120.0,
            }
        ],
    })

    client = TestClient(app)
    
    # 1. Process OCR
    resp = client.post("/api/v1/stores/test_store/purchase-invoices/PINV-TEST-001/process")
    assert resp.status_code == 200
    data = resp.json()
    assert data["supplier_name"] == "MedPlus Wholesale"
    assert data["invoice_number"] == "INV-OCR-001"
    assert data["status"] == "REVIEW_REQUIRED"
    assert len(data["items"]) == 1
    assert data["items"][0]["raw_medicine_name"] == "Amoxicillin 500mg"

    # 2. Validate endpoint
    val_resp = client.post("/api/v1/stores/test_store/purchase-invoices/PINV-TEST-001/validate")
    assert val_resp.status_code == 200
    val_data = val_resp.json()
    assert val_data["is_valid"] is True
    assert val_data["can_confirm"] is True

    # 3. Review & Edit: User updates quantity and batch number
    update_payload = {
        "supplier_name": "MedPlus Wholesale Ltd",
        "invoice_number": "INV-OCR-001",
        "invoice_date": "2026-10-18",
        "total_amount": 2240.0,
        "items": [
            {
                "raw_medicine_name": "Amoxicillin 500mg",
                "batch_number": "AMX-CORRECTED-20",
                "expiry_date": "2027-11-30",
                "quantity": 20.0,
                "unit": "strips",
                "pack_size": 1.0,
                "mrp": 120.0,
                "unit_cost_price": 100.0,
                "tax_rate": 12.0,
                "line_total": 2240.0,
            }
        ],
    }
    put_resp = client.put(
        "/api/v1/stores/test_store/purchase-invoices/PINV-TEST-001",
        json=update_payload,
    )
    assert put_resp.status_code == 200
    put_data = put_resp.json()
    assert put_data["supplier_name"] == "MedPlus Wholesale Ltd"
    assert len(put_data["items"]) == 1
    assert put_data["items"][0]["batch_number"] == "AMX-CORRECTED-20"
    assert put_data["items"][0]["quantity"] == 20.0

    # 4. Confirm invoice
    confirm_resp = client.post(
        "/api/v1/stores/test_store/purchase-invoices/PINV-TEST-001/confirm",
        json={"idempotency_key": "inward-confirm-uuid-999"},
    )
    assert confirm_resp.status_code == 200
    confirm_data = confirm_resp.json()
    assert confirm_data["status"] == "CONFIRMED"
    assert confirm_data["confirmed_at"] is not None


def test_process_ocr_unreadable_image_returns_422(mock_db_with_invoice):
    set_ocr_extractor(lambda p: "    ")  # Blank / unreadable

    client = TestClient(app)
    resp = client.post("/api/v1/stores/test_store/purchase-invoices/PINV-TEST-001/process")
    assert resp.status_code == 422
    assert resp.json()["detail"]["code"] == "UNREADABLE_IMAGE"
    assert "no readable text" in resp.json()["detail"]["message"].lower()
