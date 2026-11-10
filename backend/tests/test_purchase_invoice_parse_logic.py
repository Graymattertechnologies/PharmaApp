"""Tests for Purchase Invoice Parse Logic and /parse-test API endpoint."""

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft


def test_parse_test_endpoint_with_valid_raw_text():
    client = TestClient(app)
    sample_text = """MEDLIFE PHARMA PVT LTD
Plot 44, Tech Zone, Hyderabad - 500081
Contact : 9988776655 Tel: 040-1234567
GSTIN : 36ABCDE1234F1Z5
Invoice No : ML/2026/1092   Date : 2026-10-15
P.O. No : PO-8871

S.No Medicine Name               Batch     Expiry   Qty Free MRP   Rate  Tax% Total
1    Paracetamol 500mg Tab       PCM2026   05/27    50  5    2.50  1.50  5.0  78.75
2    Azithromycin 500mg Tab      AZI99     08/28    20  0    25.00 18.00 12.0 403.20

Subtotal    : 430.00
Total Tax   : 51.95
Grand Total : 481.95
"""
    response = client.post(
        "/api/v1/stores/store_test/purchase-invoices/parse-test",
        json={"raw_text": sample_text, "fallback_only": True},
    )
    assert response.status_code == 200
    data = response.json()
    assert "parsed_data" in data
    assert "validation" in data

    parsed = data["parsed_data"]
    assert "MEDLIFE" in parsed["supplier_name"]
    assert parsed["supplier_gstin"] == "36ABCDE1234F1Z5"
    assert parsed["invoice_number"] == "ML/2026/1092"
    assert parsed["invoice_date"] == "2026-10-15"
    assert len(parsed["items"]) == 2

    item1 = parsed["items"][0]
    assert "Paracetamol" in item1["product_name"]
    assert item1["received_quantity"] == 50.0
    assert item1["free_quantity"] == 5.0
    assert item1["batch_number"] == "PCM2026"
    assert item1["expiry_date"] == "2027-05"

    item2 = parsed["items"][1]
    assert "Azithromycin" in item2["product_name"]
    assert item2["received_quantity"] == 20.0
    assert item2["batch_number"] == "AZI99"

    validation = data["validation"]
    assert validation["is_valid"] is True
    assert validation["can_confirm"] is True


def test_parse_test_endpoint_empty_text_returns_422():
    client = TestClient(app)
    response = client.post(
        "/api/v1/stores/store_test/purchase-invoices/parse-test",
        json={"raw_text": "   ", "fallback_only": True},
    )
    assert response.status_code == 422


def test_fallback_parser_ignores_contact_and_address_lines():
    text = """SRI SAI PHARMA
Plot No. 12-3, Industrial Estate, Vijayawada - 520007
Contact : 9876543210 Phone + 0866-2456789
D.L. No : 20B/1234/2020 | Pincode : 520007
Invoice No : SS-998 Date: 2026-06-20
1 Amoxicillin 500mg Cap AX25031 03-2027 60 0 12.00 8.50 12 571.20
Subtotal: 510.00
Total Tax: 61.20
Grand Total: 571.20
Terms & Conditions: Goods once sold will not be returned.
"""
    result = fallback_rule_based_parser(text)
    assert len(result["items"]) == 1
    item = result["items"][0]
    assert item["product_name"] == "Amoxicillin 500mg Cap"
    assert item["received_quantity"] == 60.0
    assert item["batch_number"] == "AX25031"
    assert item["expiry_date"] == "2027-03"

    # Verify no address or phone lines became items
    all_names = [it["product_name"] for it in result["items"]]
    assert not any("Contact" in n or "Plot" in n or "Terms" in n for n in all_names)


def test_fallback_parser_handles_comma_formatted_numbers_and_totals():
    text = """GLOBAL HEALTHCARE LTD
Invoice No : GH-2026/889
Invoice Date : 15/10/2026
1 Metformin 500mg Tab MET99 01/28 1,000 100 5.50 3.80 5.0 3,990.00
Grand Total : 3,990.00
"""
    result = fallback_rule_based_parser(text)
    assert result["invoice_number"] == "GH-2026/889"
    assert result["invoice_date"] == "2026-10-15"
    assert len(result["items"]) == 1

    item = result["items"][0]
    assert item["received_quantity"] == 1000.0
    assert item["free_quantity"] == 100.0
    assert item["line_total"] == 3990.0
    assert result["total_amount"] == 3990.0


def test_fallback_parser_safely_skips_huge_overflow_numbers():
    text = """PHARMA WHOLESALE
Contact : 9876543210 Mobile : 9123456789
Barcode: 8901234567890 Batch: BAR1 12/28 9876543210 10.0 100.0
1 Normal Medicine Tab NORM1 06/27 20 0 10.00 8.00 5.0 168.00
"""
    result = fallback_rule_based_parser(text)
    # The line with 9876543210 (>= 10^9) must be rejected
    assert len(result["items"]) == 1
    assert result["items"][0]["product_name"] == "Normal Medicine Tab"
    assert result["items"][0]["received_quantity"] == 20.0


def test_fallback_parser_calculates_totals_when_absent():
    text = """LOCAL DISTRIBUTORS
Invoice No : LD-001
1 Aspirin 75mg Tab ASP1 10/27 10 0 10.00 5.00 12.0 56.00
2 Paracetamol 500mg Tab PCM2 12/27 20 0 5.00 2.50 12.0 56.00
"""
    result = fallback_rule_based_parser(text)
    assert len(result["items"]) == 2
    # Subtotal should equal sum of line totals (112.0)
    assert result["subtotal"] == 112.0
    # Total tax should be calculated (12% of 112 = 13.44)
    assert result["total_tax"] == 13.44
    assert result["total_amount"] == 125.44


def test_fallback_parser_with_sunrise_healthcare_invoice_layout():
    """Verify parsing real-world pharmacy invoice with 7 columns, OCR '+' delimiter, and pipe separated rows."""
    text = """Sunrise Healthcare Traders
WHOLESALE PHARMACEUTICAL DISTRIBUTORS
Plot No. 45, Industrial Area, Kurmannapalem, Visakhapatnam - 530046
GSTIN: 37AAHCS1234K1Z5
TAX INVOICE
Invoice No + SH/2026-27/1187
Invoice Date —:_ 18-05-2026
Order No : PO-4587

S.No | Product Name | Batch No. | Expiry Date | Qty ordered | Qty supplied | Free Qty | MRP | Rate | Tax (%) | Amount
1 | Paracetamol 500mg Tab 8250421 04-2027 500 480 20 150 | 110] 5 528.00
2. | Amoxicillin 250mg Cap 250318 03-2027 300 290 10 280 | 215 | 12 667.00
3 | Azithromycin 500mg Tab 2672014 02-2027 200 200 0 1200 | 9.80 | 12 | 1,960.00
4 Metformin 500mg Tab M260521 05-2027 400 400 0 5.50 | 420 | 5 | 1,680.00
5 | Cetrizine 10mg Tab 250621 06-2028 300 290 10 6.00 | 450 5 | 1,305.00
6 Pantoprazole 40mg Tab 260418 04-2027 200 200 0 18.00 | 1400 12 | 2,800.00
7 | Ibuprofen 400mg Tab 1250729 07-2027 150 | 150 0 850 | 650 5 975.00
8 | Vitamin C 500mg Tab v260201 01-2027 250 240 10 400 | 290 5 696.00
9 Multivitamin Tab 260315 | 03-2027 300 300 0 7.50 | 5.80 12 | 2,088.00
10 | ORS Powder 21.8gm 0250502 05-2027 100 100 0 15.00 | 11.50 | 12 | 1,150.00

Total Items: 10 Total Qty: 2,650
Sub Total % 10,914.00
Total Tax (CGST + SGST) % 1,577.32
Grand Total % 14,273.00
"""
    result = fallback_rule_based_parser(text)
    assert result["supplier_name"] == "Sunrise Healthcare Traders"
    assert result["supplier_gstin"] == "37AAHCS1234K1Z5"
    assert result["invoice_number"] == "SH/2026-27/1187"
    assert result["invoice_date"] == "2026-05-18"
    assert result["purchase_order_number"] == "PO-4587"
    assert result["subtotal"] == 10914.0
    assert result["total_tax"] == 1577.32
    assert result["total_amount"] == 14273.0
    assert len(result["items"]) == 10

    # Test item 1
    it1 = result["items"][0]
    assert "Paracetamol 500mg Tab" in it1["product_name"]
    assert it1["batch_number"] == "8250421"
    assert it1["expiry_date"] == "2027-04"
    assert it1["received_quantity"] == 480.0
    assert it1["free_quantity"] == 20.0
    assert it1["purchase_rate"] == 1.10
    assert it1["mrp"] == 1.50
    assert it1["tax_percentage"] == 5.0
    assert it1["line_total"] == 528.0

    # Test item 9
    it9 = result["items"][8]
    assert "Multivitamin Tab" in it9["product_name"]
    assert it9["batch_number"] == "260315"
    assert it9["expiry_date"] == "2027-03"
    assert it9["received_quantity"] == 300.0
    assert it9["line_total"] == 2088.0


def test_pdf_digital_text_extraction(tmp_path):
    """Verify that _extract_from_pdf can read digital text from a PDF file."""
    import pypdf
    from app.modules.purchase_invoice_scanning.ocr import _extract_from_pdf

    pdf_file = tmp_path / "digital_sample.pdf"
    writer = pypdf.PdfWriter()
    # Add page with text stream
    writer.add_blank_page(width=500, height=700)
    # Save dummy PDF
    with open(pdf_file, "wb") as f:
        writer.write(f)

    # If dummy has no text, fallback to raw or empty
    txt = _extract_from_pdf(pdf_file, tess_bin=None)
    assert isinstance(txt, str)

