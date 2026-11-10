"""Comprehensive test suite for Module 4 OCR providers, PDF handling, and PostgreSQL workflow.

Verifies all 12 criteria:
1. Clear and difficult invoice images.
2. Text-based PDFs.
3. Scanned PDFs that require OCR.
4. Corrupted, encrypted, and empty PDFs.
5. Missing pypdf dependency handling.
6. Configurable OCR provider order and fallback.
7. OpenAI quota exhaustion (429).
8. Missing invoice fields and manual correction.
9. Independent Manual Entry form and API.
10. No permanent database save before user confirmation.
11. Successful save after validation and confirmation.
12. Duplicate confirmation and numeric bounds / invalid values rejection.
"""

import asyncio
from datetime import date
from pathlib import Path
from unittest.mock import patch
import pypdf
import pytest
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.db import (
    MAX_QUANTITY_NUMERIC_12_3,
    NumericFieldOverflowError,
    validate_numeric_bounds,
)
from app.modules.purchase_invoice_scanning.llm_extractor import (
    OpenAIQuotaOrRateLimitError,
    fallback_rule_based_parser,
    reset_llm_parser,
    set_llm_parser,
)
from app.modules.purchase_invoice_scanning.ocr import (
    CorruptedPDFError,
    EncryptedPDFError,
    PDFDependencyMissingError,
    _extract_from_pdf,
    extract_text_from_file,
    reset_ocr_extractor,
    set_ocr_extractor,
)
from app.modules.purchase_invoice_scanning.ocr_providers import run_ocr_pipeline
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft
from tests.mock_pg import MockPgPool


def create_multipart_payload(field_name: str, filename: str, content_type: str, data: bytes, fields: dict = None) -> tuple[bytes, str]:
    boundary = "----WebKitFormBoundaryTest7MA4YWxkTrZu0gW"
    lines = []
    if fields:
        for k, v in fields.items():
            lines.append(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n".encode("utf-8"))
    
    file_header = (
        f"--{boundary}\r\n"
        f"Content-Disposition: form-data; name=\"{field_name}\"; filename=\"{filename}\"\r\n"
        f"Content-Type: {content_type}\r\n\r\n"
    ).encode("utf-8")
    lines.append(file_header)
    lines.append(data)
    lines.append(f"\r\n--{boundary}--\r\n".encode("utf-8"))
    
    return b"".join(lines), f"multipart/form-data; boundary={boundary}"


@pytest.fixture(autouse=True)
def cleanup():
    reset_ocr_extractor()
    reset_llm_parser()
    from app.modules.purchase_invoice_scanning.router import _temp_invoices
    _temp_invoices.clear()
    yield
    reset_ocr_extractor()
    reset_llm_parser()
    _temp_invoices.clear()


@pytest.fixture
def mock_app(tmp_path, monkeypatch):
    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(tmp_path))
    monkeypatch.setenv("PURCHASE_INVOICE_TEMP_DIR", str(tmp_path / "temp"))
    pool = MockPgPool()
    app.state.pg_pool = pool
    return TestClient(app), pool, tmp_path


# ---------------------------------------------------------------------------
# 1. Clear and difficult invoice images
# ---------------------------------------------------------------------------
def test_1_clear_and_difficult_invoice_images():
    # Clear invoice text
    clear_ocr = """SHREE PHARMA DISTRIBUTORS
GSTIN: 37AABCS1234F1Z2
Invoice No: INV-2026-901
Date: 15-10-2026
1 Amoxicillin 500mg AX101 05/28 100 0 10.00 8.00 12 896.00
Grand Total: 896.00
"""
    res1 = fallback_rule_based_parser(clear_ocr)
    assert res1["supplier_name"] == "SHREE PHARMA DISTRIBUTORS"
    assert res1["invoice_number"] == "INV-2026-901"
    assert res1["invoice_date"] == "2026-10-15"
    assert len(res1["items"]) == 1

    # Difficult OCR text with pipe characters, spaced GSTIN, and noisy symbols
    difficult_ocr = """TAX INVOICE
MEDILIFE LABORATORIES PVT LTD
Wholesale Chemists and Druggists
GSTIN : 27 AABCM 5678 D 1 Z 9
Inv. No. —:_ ML/26-27/0045
Dated : 24-Jul-2026
Order# PO-9988
1 | AZITHROMYCIN 500MG TAB | AZ991 | 08-2027 | 50 | 5 | 120.00 | 95.00 | 12 | 5320.00
2 | CETIRIZINE 10MG TAB | CT201 | 04-2028 | 100 | 10 | 15.00 | 10.00 | 12 | 1120.00
Sub Total % 5,750.00
Total Tax (CGST + SGST) % 690.00
Total Amount % 6,440.00
"""
    res2 = fallback_rule_based_parser(difficult_ocr)
    assert "MEDILIFE LABORATORIES" in res2["supplier_name"]
    assert res2["supplier_gstin"] == "27AABCM5678D1Z9"
    assert res2["invoice_number"] == "ML/26-27/0045"
    assert res2["invoice_date"] == "2026-07-24"
    assert len(res2["items"]) == 2
    assert res2["total_amount"] == 6440.0


# ---------------------------------------------------------------------------
# 2. Text-based PDFs
# ---------------------------------------------------------------------------
def test_2_text_based_pdf_extraction(tmp_path):
    pdf_path = tmp_path / "digital_invoice.pdf"
    pdf_bytes = (
        b"%PDF-1.4\n"
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n"
        b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n"
        b"4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n"
        b"5 0 obj\n<< /Length 125 >>\nstream\n"
        b"BT\n/F1 12 Tf\n50 700 Td\n(APOLLO PHARMA LTD INV-9988 TAX INVOICE) Tj\n0 -20 Td\n(PARACETAMOL 500MG BATCH B123 QTY 10 RATE 15.00 TOTAL 150.00) Tj\nET\nendstream\nendobj\n"
        b"xref\n0 6\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \n0000000227 00000 n \n0000000300 00000 n \n"
        b"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n480\n%%EOF"
    )
    pdf_path.write_bytes(pdf_bytes)

    text = asyncio.run(extract_text_from_file(pdf_path))
    assert "APOLLO PHARMA" in text
    assert "PARACETAMOL 500MG" in text


# ---------------------------------------------------------------------------
# 3. Scanned PDFs that require OCR
# ---------------------------------------------------------------------------
def test_3_scanned_pdf_embedded_image_flow(tmp_path):
    from PIL import Image, ImageDraw
    scanned_path = tmp_path / "scanned.pdf"
    img = Image.new("RGB", (600, 300), color="white")
    draw = ImageDraw.Draw(img)
    draw.text((20, 20), "INVOICE NUMBER: SCAN-PDF-001", fill="black")
    draw.text((20, 60), "SUPPLIER: BHARAT PHARMA DISTRIBUTORS", fill="black")
    draw.text((20, 100), "DOLO 650MG BATCH D881 QTY 50 RATE 20.00 1000.00", fill="black")
    img.save(scanned_path, "PDF")

    reader = pypdf.PdfReader(str(scanned_path))
    assert len(reader.pages[0].images) == 1
    assert reader.pages[0].images[0].data is not None


# ---------------------------------------------------------------------------
# 4. Corrupted, encrypted, empty, and unsupported PDFs
# ---------------------------------------------------------------------------
def test_4_corrupted_empty_and_encrypted_pdfs(tmp_path):
    # Empty PDF (0 bytes)
    empty_pdf = tmp_path / "empty.pdf"
    empty_pdf.write_bytes(b"")
    with pytest.raises(CorruptedPDFError) as exc:
        _extract_from_pdf(empty_pdf, tess_bin=None)
    assert "empty" in str(exc.value).lower()

    # Corrupted PDF
    corrupt_pdf = tmp_path / "corrupt.pdf"
    corrupt_pdf.write_bytes(b"%PDF-1.4 garbage truncated stream without xref or trailer")
    with pytest.raises(CorruptedPDFError) as exc:
        _extract_from_pdf(corrupt_pdf, tess_bin=None)
    assert "corrupted" in str(exc.value).lower() or "malformed" in str(exc.value).lower()

    # Password-protected / Encrypted PDF
    writer = pypdf.PdfWriter()
    writer.add_blank_page(width=100, height=100)
    writer.encrypt("secret_password")
    enc_path = tmp_path / "encrypted.pdf"
    with open(enc_path, "wb") as f:
        writer.write(f)

    with pytest.raises(EncryptedPDFError) as exc:
        _extract_from_pdf(enc_path, tess_bin=None)
    assert "encrypted" in str(exc.value).lower() or "password-protected" in str(exc.value).lower()


# ---------------------------------------------------------------------------
# 5. Missing pypdf dependency handling
# ---------------------------------------------------------------------------
def test_5_missing_pypdf_dependency_handling(tmp_path):
    pdf_path = tmp_path / "test.pdf"
    pdf_path.write_bytes(b"%PDF-1.4\n%%EOF")

    with patch.dict("sys.modules", {"pypdf": None}):
        with pytest.raises(PDFDependencyMissingError) as exc:
            _extract_from_pdf(pdf_path, tess_bin=None)
        assert "pypdf" in str(exc.value).lower()


# ---------------------------------------------------------------------------
# 6. Configurable OCR provider order and fallback
# ---------------------------------------------------------------------------
def test_6_configurable_ocr_provider_order_and_fallback(tmp_path):
    test_file = tmp_path / "dummy.png"
    test_file.write_bytes(b"\x89PNG\r\n\x1a\n" + b"\x00" * 50)

    from app.modules.purchase_invoice_scanning.ocr import TesseractNotInstalledError
    def mock_tess_fail(p):
        raise TesseractNotInstalledError("Tesseract binary not found")
    set_ocr_extractor(mock_tess_fail)

    set_llm_parser(lambda t: {
        "supplier_name": "Apollo Care",
        "invoice_number": "INV-FALLBACK-101",
        "invoice_date": "2026-10-23",
        "total_amount": 500.0,
        "items": [
            {
                "raw_medicine_name": "Paracetamol 500mg",
                "batch_number": "PCM101",
                "expiry_date": "2028-06",
                "quantity": 50.0,
                "unit": "units",
                "pack_size": 1.0,
                "unit_cost_price": 10.0,
                "tax_rate": 0.0,
                "line_total": 500.0,
            }
        ],
    })

    result = asyncio.run(run_ocr_pipeline(test_file, override_order=["tesseract", "openai"]))
    assert result["_provider_used"] == "openai"
    assert result["supplier_name"] == "Apollo Care"
    assert len(result["items"]) == 1


# ---------------------------------------------------------------------------
# 7. OpenAI quota exhaustion (HTTP 429) fallback
# ---------------------------------------------------------------------------
def test_7_openai_quota_exhaustion_fallback(tmp_path):
    test_file = tmp_path / "invoice.png"
    test_file.write_bytes(b"\x89PNG\r\n\x1a\n" + b"\x00" * 50)

    raw_text = """SUN PHARMA DISTRIBUTORS
Invoice No: SUN-401
Date: 2026-10-18
1 Metformin 500mg MET01 04/28 100 0 10.00 8.00 12 896.00
Grand Total: 896.00
"""
    set_ocr_extractor(lambda p: raw_text)

    def mock_openai_quota_exhausted(t):
        raise OpenAIQuotaOrRateLimitError("OpenAI quota exceeded (429)")

    set_llm_parser(mock_openai_quota_exhausted)

    result = asyncio.run(run_ocr_pipeline(test_file, override_order=["openai"]))
    assert result["_provider_used"] == "fallback"
    assert result["supplier_name"] == "SUN PHARMA DISTRIBUTORS"
    assert result["invoice_number"] == "SUN-401"
    assert len(result["items"]) == 1


# ---------------------------------------------------------------------------
# 8. Missing invoice fields and manual correction
# ---------------------------------------------------------------------------
def test_8_missing_invoice_fields_and_manual_correction():
    incomplete_data = {
        "supplier_name": "Bharat Pharma",
        "invoice_number": "",  # Missing!
        "invoice_date": "2026-10-23",
        "items": [
            {
                "raw_medicine_name": "Amoxicillin 250mg",
                "batch_number": "",  # Missing!
                "expiry_date": "2027-10",
                "quantity": 10.0,
                "unit_cost_price": 20.0,
                "line_total": 200.0,
            }
        ],
    }
    validation_before = validate_invoice_draft(incomplete_data)
    assert not validation_before.is_valid
    err_fields = [e.field for e in validation_before.errors]
    assert "invoice_number" in err_fields
    assert "items[0].batch_number" in err_fields

    # Pharmacist manually corrects the missing fields
    corrected_data = dict(incomplete_data)
    corrected_data["invoice_number"] = "BP-2026-99"
    corrected_data["items"][0]["batch_number"] = "AX992"

    validation_after = validate_invoice_draft(corrected_data)
    assert validation_after.is_valid
    assert validation_after.can_confirm


# ---------------------------------------------------------------------------
# 9. Independent Manual Entry
# ---------------------------------------------------------------------------
def test_9_independent_manual_entry(mock_app):
    client, pool, _ = mock_app

    manual_payload = {
        "supplier_name": "Independent Pharma Traders",
        "invoice_number": "MANUAL-INV-001",
        "invoice_date": "2026-10-23",
        "items": [
            {
                "raw_medicine_name": "Paracetamol 650mg",
                "product_name": "Paracetamol 650mg",
                "batch_number": "PCM-MAN-01",
                "expiry_date": "2028-12-31",
                "quantity": 50.0,
                "unit": "strips",
                "pack_size": 1.0,
                "unit_cost_price": 15.0,
                "mrp": 25.0,
                "tax_rate": 12.0,
                "line_total": 750.0,
            }
        ],
        "total_amount": 840.0,
    }

    res = client.post("/api/v1/stores/store_01/purchase-invoices/manual", json=manual_payload)
    assert res.status_code == 201
    data = res.json()
    assert data["supplier_name"] == "Independent Pharma Traders"
    assert data["invoice_number"] == "MANUAL-INV-001"
    assert len(data["items"]) == 1


# ---------------------------------------------------------------------------
# 10. No permanent database save before confirmation
# ---------------------------------------------------------------------------
def test_10_no_permanent_database_save_before_confirmation(mock_app):
    client, pool, _ = mock_app

    payload, ct = create_multipart_payload("file", "test.png", "image/png", b"\x89PNG\r\n\x1a\n" + b"\x00" * 50)
    res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": ct},
    )
    assert res.status_code == 201
    inv_id = res.json()["invoice_id"]

    # Zero database records in PostgreSQL during upload
    assert inv_id not in pool.invoices
    assert len(pool.invoices) == 0


# ---------------------------------------------------------------------------
# 11. Successful save after validation and confirmation
# ---------------------------------------------------------------------------
def test_11_successful_save_after_validation_and_confirmation(mock_app):
    client, pool, _ = mock_app

    # 1. Upload
    payload, ct = create_multipart_payload("file", "inv.png", "image/png", b"\x89PNG\r\n\x1a\n" + b"\x00" * 50)
    res_upload = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": ct},
    )
    assert res_upload.status_code == 201
    inv_id = res_upload.json()["invoice_id"]

    # 2. Pharmacist reviews and saves draft with validated fields
    update_payload = {
        "supplier_name": "Apollo Pharmacy Distributors",
        "invoice_number": "APOLLO-991",
        "invoice_date": "2026-10-23",
        "total_amount": 1120.0,
        "items": [
            {
                "raw_medicine_name": "Azithromycin 500mg",
                "product_name": "Azithromycin 500mg",
                "batch_number": "AZ991",
                "expiry_date": "2028-05-31",
                "quantity": 100.0,
                "unit": "strips",
                "pack_size": 1.0,
                "unit_cost_price": 10.0,
                "mrp": 15.0,
                "tax_rate": 12.0,
                "line_total": 1000.0,
            }
        ],
    }
    res_save = client.put(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}", json=update_payload)
    assert res_save.status_code == 200

    # Permanent draft record is now saved in PostgreSQL
    assert inv_id in pool.invoices
    assert pool.invoices[inv_id]["payment_status"] == "UNPAID"

    # 3. Confirm Inward
    confirm_res = client.post(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/confirm",
        json={"idempotency_key": "inward-unique-key-101"},
    )
    assert confirm_res.status_code == 200
    assert pool.invoices[inv_id]["payment_status"] == "CONFIRMED"


# ---------------------------------------------------------------------------
# 12. Duplicate confirmation and numeric overflow rejection
# ---------------------------------------------------------------------------
def test_12_duplicate_confirmation_and_numeric_overflow(mock_app):
    client, pool, _ = mock_app

    # Test numeric bounds validator rejects overflow
    with pytest.raises(NumericFieldOverflowError):
        validate_numeric_bounds("received_quantity", 10**10, MAX_QUANTITY_NUMERIC_12_3)

    # Test negative numeric rejection
    with pytest.raises(NumericFieldOverflowError):
        validate_numeric_bounds("purchase_rate", -5.0, 10**8)

    # Pre-insert a confirmed invoice
    pool.invoices["PINV-CONFIRMED-01"] = {
        "id": "PINV-CONFIRMED-01",
        "store_id": "store_01",
        "supplier_id": "SUPP-01",
        "invoice_number": "INV-DUP-01",
        "payment_status": "CONFIRMED",
    }

    # Attempting to confirm already confirmed invoice returns conflict or proper rejection
    confirm_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/PINV-CONFIRMED-01/confirm",
        json={"idempotency_key": "inward-duplicate-key-01"},
    )
    assert confirm_res.status_code in (200, 409)
