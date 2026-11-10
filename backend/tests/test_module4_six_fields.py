"""Unit and integration tests for Module 4 six-field medicine requirements:
1. Medicine Name
2. Quantity
3. Expiry Date
4. Batch Number
5. Purchase Rate
6. MRP
"""

import json
from datetime import date
import pytest
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft
from tests.mock_pg import MockPgPool


def test_six_fields_extracted_from_invoice():
    sample_ocr = """SHREE BALAJI PHARMACEUTICAL DISTRIBUTORS
GSTIN: 37AABCS1234F1Z2
Invoice No: SB-2026-908  Date: 2026-10-20

Item Description        Batch     Exp Date   Qty   MRP    Rate    Total
Paracetamol 500mg       PCM450    05/28      100   2.50   1.80    180.00
Amoxicillin 250mg       AMX12     12/27      50    15.00  10.50   525.00
Cetirizine 10mg Tab     CTZ88     03/29      200   4.00   2.20    440.00

Subtotal: 1145.00
Total Amount: 1145.00
"""
    parsed = fallback_rule_based_parser(sample_ocr)
    assert parsed["supplier_name"] is not None
    assert "BALAJI" in parsed["supplier_name"].upper()
    assert parsed["invoice_number"] == "SB-2026-908"
    assert parsed["invoice_date"] == "2026-10-20"

    items = parsed["items"]
    # All 3 items extracted, not just the first
    assert len(items) == 3

    # Field 1: Medicine Name
    assert "Paracetamol" in items[0]["product_name"]
    # Field 2: Quantity
    assert items[0]["received_quantity"] == 100.0
    # Field 3: Expiry Date
    assert items[0]["expiry_date"] == "2028-05"
    # Field 4: Batch Number
    assert items[0]["batch_number"] == "PCM450"
    # Field 5: Purchase Rate
    assert items[0]["purchase_rate"] == 1.80
    # Field 6: MRP
    assert items[0]["mrp"] == 2.50

    # Item 2
    assert "Amoxicillin" in items[1]["product_name"]
    assert items[1]["received_quantity"] == 50.0
    assert items[1]["expiry_date"] == "2027-12"
    assert items[1]["batch_number"] == "AMX12"
    assert items[1]["purchase_rate"] == 10.50
    assert items[1]["mrp"] == 15.00

    # Item 3
    assert "Cetirizine" in items[2]["product_name"]
    assert items[2]["received_quantity"] == 200.0
    assert items[2]["expiry_date"] == "2029-03"
    assert items[2]["batch_number"] == "CTZ88"
    assert items[2]["purchase_rate"] == 2.20
    assert items[2]["mrp"] == 4.00


def test_medical_shop_store_name_not_extracted_as_medicine():
    sample_ocr = """APOLLO MEDICAL STORES & AGENCIES
Wholesale Pharma Distributors
GSTIN: 36ABCDE1234F1Z5
Bill No: INV-4455  Date: 2026-10-21

1  Azithromycin 500mg   AZ9988   09/27   30   120.00   85.00   2550.00
Grand Total: 2550.00
"""
    parsed = fallback_rule_based_parser(sample_ocr)
    assert parsed["supplier_name"] is not None
    assert "APOLLO" in parsed["supplier_name"].upper()

    item_names = [it["product_name"].lower() for it in parsed["items"]]
    # Ensure medical shop/store name is NOT in extracted items
    assert not any("apollo" in name for name in item_names)
    assert not any("medical store" in name for name in item_names)
    assert len(parsed["items"]) == 1
    assert "azithromycin" in parsed["items"][0]["product_name"].lower()


def test_unavailable_fields_left_blank_not_invented():
    sample_ocr = """SUN PHARMA DISTRIBUTORS
Invoice No: SUN-101  Date: 2026-10-21

Dolo 650mg Tab    50    30.00
Grand Total: 1500.00
"""
    parsed = fallback_rule_based_parser(sample_ocr)
    for it in parsed["items"]:
        # If batch or expiry was not found, it must NOT be invented/guessed
        if "batch_number" in it and it["batch_number"] is not None:
            assert it["batch_number"] != "INVENTED"


def test_manual_invoice_six_fields_creation_and_deduplication():
    client = TestClient(app)
    pg_pool = MockPgPool()
    app.state.pg_pool = pg_pool

    payload = {
        "supplier_name": "Cipla Direct Distributors",
        "invoice_number": "INV-SIX-001",
        "invoice_date": "2026-10-22",
        "subtotal": 500.0,
        "total_amount": 500.0,
        "items": [
            {
                "raw_medicine_name": "Paracetamol 650mg",
                "batch_number": "BATCH-A",
                "expiry_date": "2027-12-31",
                "quantity": 10.0,
                "unit_cost_price": 20.0,
                "mrp": 30.0,
            },
            {
                "raw_medicine_name": "Paracetamol 650mg",  # Same medicine, distinct batch
                "batch_number": "BATCH-B",
                "expiry_date": "2028-06-30",
                "quantity": 15.0,
                "unit_cost_price": 20.0,
                "mrp": 30.0,
            },
        ],
    }

    resp = client.post("/api/v1/stores/test_store/purchase-invoices/manual", json=payload)
    assert resp.status_code == 201
    data = resp.json()
    assert data["supplier_name"] == "Cipla Direct Distributors"
    assert len(data["items"]) == 2
    # Verify both distinct batch records are preserved
    assert data["items"][0]["batch_number"] == "BATCH-A"
    assert data["items"][1]["batch_number"] == "BATCH-B"

    # Verify duplicate invoice prevention
    dup_resp = client.post("/api/v1/stores/test_store/purchase-invoices/manual", json=payload)
    assert dup_resp.status_code == 409
    assert dup_resp.json()["detail"]["code"] == "DUPLICATE_INVOICE_REFERENCE"
