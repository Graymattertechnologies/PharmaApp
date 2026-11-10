"""Automated tests for OCR Extraction, Column Mapping, and Provider Fallback.

Covers:
1. Exact 3-row sample invoice from problem specification (Paracetamol, Cough Syrup, Face Mask)
2. Invoices with explicit MRP column (Rate vs MRP alignment)
3. Invoices without MRP column (MRP remains None/blank, never filled with Disc/Tax)
4. Dynamic column order and common header synonyms (Item Description, PTR, PTS, Billed Qty, etc.)
5. Ambiguous or missing headers flagging for fallback
6. Safe mathematical reconciliation without overriding invoice printed amounts
7. Seven-field review response validation for Module 4 UI
"""

import asyncio
from datetime import date
from pathlib import Path
import pytest
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.llm_extractor import (
    fallback_rule_based_parser,
)
from app.modules.purchase_invoice_scanning.ocr_providers import (
    is_extraction_sufficient,
    run_ocr_pipeline,
)
from app.modules.purchase_invoice_scanning.router import (
    _build_invoice_response,
    _temp_invoices,
)
from tests.mock_pg import MockPgPool


# ---------------------------------------------------------------------------
# 1. Section 6 Test Fixture: Exact Sample Invoice Rows
# ---------------------------------------------------------------------------
def test_sample_invoice_three_rows_extraction_and_mapping():
    """Verify exact 3 rows from problem statement:
    | Medicine | HSN | Batch | Expiry | Qty | List Price | Discount | Tax % | Amount |
    | Paracetamol 500mg | 3004 | B1234 | 12/26 | 2 | 20.00 | 0 | 5 | 42.00 |
    | Cough Syrup 100ml | 3004 | C5678 | 10/25 | 1 | 80.00 | 5 | 12 | 84.00 |
    | Face Mask (pack of 10) | 6307 | M9087 | 11/27 | 1 | 100.00 | 0 | 5 | 105.00 |
    """
    raw_ocr = """SHIVA PHARMA DISTRIBUTORS
GSTIN: 36AAAAA0000A1Z5
Invoice No: INV-2026-888
Date: 26/10/2026

Medicine | HSN | Batch | Expiry | Qty | List Price | Discount | Tax % | Amount
Paracetamol 500mg | 3004 | B1234 | 12/26 | 2 | 20.00 | 0 | 5 | 42.00
Cough Syrup 100ml | 3004 | C5678 | 10/25 | 1 | 80.00 | 5 | 12 | 84.00
Face Mask (pack of 10) | 6307 | M9087 | 11/27 | 1 | 100.00 | 0 | 5 | 105.00

Total Items: 3
Total Amount: 231.00
"""
    result = fallback_rule_based_parser(raw_ocr)
    items = result.get("items") or []

    # 1. All three medicine rows must be extracted
    assert len(items) == 3, f"Expected 3 items, got {len(items)}"

    # Row 1: Paracetamol 500mg
    row1 = items[0]
    assert row1["product_name"] == "Paracetamol 500mg"
    assert "3004" not in row1["product_name"], "HSN code must not be in medicine name"
    assert row1["hsn_code"] == "3004"
    assert row1["batch_number"] == "B1234"
    assert row1["expiry_date"] == "2026-12"
    assert row1["received_quantity"] == 2.0
    assert row1["purchase_rate"] == 20.00
    assert row1["line_total"] == 42.00
    assert row1["mrp"] is None, "MRP must remain blank/null when no MRP column is present"

    # Row 2: Cough Syrup 100ml
    row2 = items[1]
    assert row2["product_name"] == "Cough Syrup 100ml"
    assert "3004" not in row2["product_name"], "HSN code must not be in medicine name"
    assert row2["hsn_code"] == "3004"
    assert row2["batch_number"] == "C5678"
    assert row2["expiry_date"] == "2025-10"
    assert row2["received_quantity"] == 1.0
    assert row2["purchase_rate"] == 80.00
    assert row2["line_total"] == 84.00
    assert row2["mrp"] is None, "Discount or Tax must never be mapped to MRP"
    assert row2["discount_percent"] == 5.0
    assert row2["tax_percentage"] == 12.0

    # Row 3: Face Mask (pack of 10)
    row3 = items[2]
    assert "Face Mask" in row3["product_name"]
    assert "6307" not in row3["product_name"], "HSN code must not be in medicine name"
    assert row3["hsn_code"] == "6307"
    assert row3["batch_number"] == "M9087"
    assert row3["expiry_date"] == "2027-11"
    assert row3["received_quantity"] == 1.0
    assert row3["purchase_rate"] == 100.00
    assert row3["line_total"] == 105.00
    assert row3["mrp"] is None


# ---------------------------------------------------------------------------
# 2. Section 6 Rows without Pipes (Space-delimited OCR text)
# ---------------------------------------------------------------------------
def test_sample_invoice_three_rows_space_delimited():
    """Verify the same 3 sample rows extracted cleanly from flattened space-separated OCR."""
    raw_ocr = """SHIVA PHARMA DISTRIBUTORS
Invoice No: INV-2026-888
Date: 26/10/2026

Item Description HSN Batch Expiry Qty List Price Disc Tax % Amount
Paracetamol 500mg 3004 B1234 12/26 2 20.00 0 5 42.00
Cough Syrup 100ml 3004 C5678 10/25 1 80.00 5 12 84.00
Face Mask (pack of 10) 6307 M9087 11/27 1 100.00 0 5 105.00

Total Amount: 231.00
"""
    result = fallback_rule_based_parser(raw_ocr)
    items = result.get("items") or []
    assert len(items) == 3
    assert items[0]["product_name"] == "Paracetamol 500mg"
    assert items[0]["purchase_rate"] == 20.00
    assert items[0]["line_total"] == 42.00
    assert items[0]["mrp"] is None

    assert items[1]["product_name"] == "Cough Syrup 100ml"
    assert items[1]["purchase_rate"] == 80.00
    assert items[1]["line_total"] == 84.00
    assert items[1]["mrp"] is None


# ---------------------------------------------------------------------------
# 3. Invoice with Explicit MRP Column
# ---------------------------------------------------------------------------
def test_invoice_with_explicit_mrp_column():
    """Verify that when an MRP column is present, MRP is extracted and not confused with Purchase Rate."""
    raw_ocr = """APOLLO WHOLESALE DRUGS
Invoice No: AP-9944
Date: 12-10-2026

Particulars | Batch | Exp Date | Billed Qty | Rate | MRP | Amount
Azithromycin 500mg | AZ-55 | 08/28 | 10 | 95.00 | 145.00 | 950.00
Amoxicillin 250mg | AX-12 | 04/27 | 20 | 25.00 | 38.00 | 500.00
"""
    result = fallback_rule_based_parser(raw_ocr)
    items = result.get("items") or []
    assert len(items) == 2

    assert items[0]["product_name"] == "Azithromycin 500mg"
    assert items[0]["received_quantity"] == 10.0
    assert items[0]["purchase_rate"] == 95.00
    assert items[0]["mrp"] == 145.00
    assert items[0]["line_total"] == 950.00

    assert items[1]["product_name"] == "Amoxicillin 250mg"
    assert items[1]["received_quantity"] == 20.0
    assert items[1]["purchase_rate"] == 25.00
    assert items[1]["mrp"] == 38.00
    assert items[1]["line_total"] == 500.00


# ---------------------------------------------------------------------------
# 4. Inverted Column Order (Rate before MRP, or MRP before Rate)
# ---------------------------------------------------------------------------
def test_invoice_inverted_column_order():
    """Verify handling when MRP comes before Purchase Rate in header."""
    raw_ocr = """MEDILIFE PHARMA
Invoice No: ML-302
Date: 01/11/2026

Product Name | Batch No | Expiry | Qty | MRP | Unit Price | Net Amount
Cefixime 200mg Tab | CF-881 | 09/27 | 5 | 160.00 | 110.00 | 550.00
"""
    result = fallback_rule_based_parser(raw_ocr)
    items = result.get("items") or []
    assert len(items) == 1
    assert items[0]["product_name"] == "Cefixime 200mg Tab"
    assert items[0]["received_quantity"] == 5.0
    assert items[0]["mrp"] == 160.00
    assert items[0]["purchase_rate"] == 110.00
    assert items[0]["line_total"] == 550.00


# ---------------------------------------------------------------------------
# 5. Common Header Synonyms (PTR, PTS, Particulars, Supplied Qty)
# ---------------------------------------------------------------------------
def test_common_header_synonyms():
    """Test PTR / PTS as purchase rate synonyms."""
    raw_ocr = """BHARAT PHARMACEUTICAL TRADERS
Invoice No: BP-8891
Date: 2026-10-15

Particulars | Batch Number | Expiry Date | Supplied Qty | PTR | Value
Telmisartan 40mg | TEL-40 | 11/28 | 50 | 18.50 | 925.00
"""
    result = fallback_rule_based_parser(raw_ocr)
    items = result.get("items") or []
    assert len(items) == 1
    assert items[0]["product_name"] == "Telmisartan 40mg"
    assert items[0]["batch_number"] == "TEL-40"
    assert items[0]["expiry_date"] == "2028-11"
    assert items[0]["received_quantity"] == 50.0
    assert items[0]["purchase_rate"] == 18.50
    assert items[0]["line_total"] == 925.00
    assert items[0]["mrp"] is None


# ---------------------------------------------------------------------------
# 6. Extraction Sufficiency Checks (Section 4)
# ---------------------------------------------------------------------------
def test_is_extraction_sufficient_accepts_good_extraction():
    good_data = {
        "invoice_number": "INV-101",
        "invoice_date": "2026-10-26",
        "supplier_name": "Good Pharma",
        "_is_ambiguous": False,
        "items": [
            {
                "product_name": "Paracetamol 500mg",
                "received_quantity": 10.0,
                "purchase_rate": 20.0,
                "mrp": None,
                "line_total": 200.0,
                "expiry_date": "2027-10",
                "batch_number": "B123",
            }
        ],
    }
    raw_text = "INV-101 Date: 2026-10-26 Paracetamol 500mg Exp: 10/27"
    assert is_extraction_sufficient(good_data, raw_text=raw_text) is True


def test_is_extraction_sufficient_rejects_ambiguous_mapping():
    ambiguous_data = {
        "invoice_number": "INV-101",
        "_is_ambiguous": True,
        "items": [
            {
                "product_name": "Paracetamol 500mg",
                "received_quantity": 10.0,
                "purchase_rate": 20.0,
                "line_total": 200.0,
            }
        ],
    }
    assert is_extraction_sufficient(ambiguous_data) is False


def test_is_extraction_sufficient_rejects_contradictory_mrp_less_than_rate():
    contradictory_data = {
        "invoice_number": "INV-101",
        "_is_ambiguous": False,
        "items": [
            {
                "product_name": "Paracetamol 500mg",
                "received_quantity": 10.0,
                "purchase_rate": 100.0,
                "mrp": 10.0,  # Contradiction: MRP is smaller than wholesale cost!
                "line_total": 1000.0,
            }
        ],
    }
    assert is_extraction_sufficient(contradictory_data) is False


def test_is_extraction_sufficient_rejects_severe_under_extraction():
    # Raw text has 4 candidate rows, but parsed data only got 1 item
    under_extracted_data = {
        "invoice_number": "INV-101",
        "_is_ambiguous": False,
        "items": [
            {
                "product_name": "Item 1",
                "received_quantity": 1.0,
                "purchase_rate": 10.0,
                "line_total": 10.0,
                "expiry_date": "2027-10",
            }
        ],
    }
    raw_text = """
    Item 1 10/27 1 10.0 10.0
    Item 2 11/27 2 20.0 40.0
    Item 3 12/27 3 30.0 90.0
    Item 4 01/28 4 40.0 160.0
    """
    assert is_extraction_sufficient(under_extracted_data, raw_text=raw_text) is False


# ---------------------------------------------------------------------------
# 7. Verification of Exactly Seven Business Fields in Review Response
# ---------------------------------------------------------------------------
def test_frontend_review_response_contains_exact_seven_fields():
    """Verify that _build_invoice_response returns exactly the 7 fields expected by the UI."""
    invoice_dict = {
        "id": "PINV-TEST-SEVEN",
        "store_id": "store_01",
        "supplier_name": "Apollo Dist",
        "invoice_number": "INV-SEVEN-01",
        "invoice_date": "2026-10-26",
        "subtotal": 231.0,
        "tax_amount": 0.0,
        "grand_total": 231.0,
        "payment_status": "UNPAID",
        "items": [
            {
                "id": "PITEM-01",
                "product_name": "Paracetamol 500mg",
                "received_quantity": 2.0,
                "expiry_date": "2026-12",
                "batch_number": "B1234",
                "purchase_rate": 20.00,
                "mrp": None,  # absent MRP
                "line_total": 42.00,
            }
        ],
    }

    response = _build_invoice_response(invoice_dict)
    item = response.items[0]

    # Verify the exact 7 business fields
    assert item.product_name == "Paracetamol 500mg"      # 1. medicine_name
    assert item.quantity == 2.0                          # 2. quantity
    assert item.expiry_date == "2026-12"                 # 3. expiry_date
    assert item.batch_number == "B1234"                  # 4. batch_number
    assert item.unit_cost_price == 20.00                 # 5. purchase_rate
    assert item.mrp is None                              # 6. mrp (null when absent!)
    assert item.line_total == 42.00                      # 7. line_total

    # Verify model dump produces pure null for mrp in JSON response to frontend
    dumped = item.model_dump(mode="json")
    assert dumped["mrp"] is None
    assert dumped["quantity"] == 2.0
    assert dumped["unit_cost_price"] == 20.00
    assert dumped["line_total"] == 42.00


def test_real_scanned_invoice_image_extraction():
    """Verify extraction on the actual scanned invoice image with OCR typos and narrow column artifacts."""
    from app.modules.purchase_invoice_scanning.ocr import extract_text_from_file

    img_path = Path(r"C:\Users\srava\.gemini\antigravity-ide\brain\de393eaf-be92-4bb2-8216-22bd9e51a176\.user_uploaded\media_1793004299199.jpg")
    if not img_path.exists():
        pytest.skip("Test image not available in local environment")

    raw_text = asyncio.run(extract_text_from_file(img_path))
    parsed = fallback_rule_based_parser(raw_text)
    items = parsed.get("items") or []

    assert len(items) == 3, f"Expected 3 items from scanned invoice, got {len(items)}"

    # Row 1: Paracetamol
    p = items[0]
    assert "Paracetamol" in p["product_name"]
    assert p["batch_number"] in ("1234", "B1234")
    assert p["expiry_date"] == "2026-12"
    assert p["received_quantity"] == 2.0
    assert p["purchase_rate"] == 20.00
    assert p["mrp"] is None
    assert p["line_total"] == 42.00

    # Row 2: Cough Syrup (1 scanned as w, disc 5, tax 12, amount 84)
    c = items[1]
    assert "Cough Syrup" in c["product_name"]
    assert c["batch_number"] == "CS678"
    assert c["expiry_date"] == "2025-10"
    assert c["received_quantity"] == 1.0
    assert c["purchase_rate"] == 80.00
    assert c["mrp"] is None
    assert c["line_total"] == 84.00

    # Row 3: Face Mask (expiry 1/27, disc be, amount 105)
    f = items[2]
    assert "Face Mask" in f["product_name"]
    assert f["batch_number"] == "G087"
    assert f["expiry_date"] == "2027-01"
    assert f["received_quantity"] == 1.0
    assert f["purchase_rate"] == 100.00
    assert f["mrp"] is None
    assert f["line_total"] == 105.00

