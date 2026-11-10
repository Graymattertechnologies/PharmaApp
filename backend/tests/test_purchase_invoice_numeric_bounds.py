"""Tests for numeric field bounds, normalization, and overflow protection (Module 4)."""

import pytest
from datetime import date
from fastapi.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.db import (
    NumericFieldOverflowError,
    validate_numeric_bounds,
    insert_purchase_invoice,
    update_purchase_invoice,
    MAX_QUANTITY_NUMERIC_12_3,
    MAX_CURRENCY_NUMERIC_10_2,
    MAX_CURRENCY_NUMERIC_12_2,
    MAX_TAX_PERCENT_NUMERIC_5_2,
)
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser
from tests.mock_pg import MockPgPool


def test_validate_numeric_bounds_normal_values():
    assert validate_numeric_bounds("received_quantity", 150.5, MAX_QUANTITY_NUMERIC_12_3) == 150.5
    assert validate_numeric_bounds("free_quantity", 0, MAX_QUANTITY_NUMERIC_12_3) == 0.0
    assert validate_numeric_bounds("mrp", 99.99, MAX_CURRENCY_NUMERIC_10_2) == 99.99
    assert validate_numeric_bounds("purchase_rate", "45.50", MAX_CURRENCY_NUMERIC_10_2) == 45.50
    assert validate_numeric_bounds("tax_percent", 18.0, MAX_TAX_PERCENT_NUMERIC_5_2) == 18.0
    assert validate_numeric_bounds("line_total", 10500.25, MAX_CURRENCY_NUMERIC_12_2) == 10500.25


def test_validate_numeric_bounds_overflow_raises_error():
    # Value >= 10^9 in numeric(12, 3) (e.g. phone number 9876543210)
    with pytest.raises(NumericFieldOverflowError) as exc_info:
        validate_numeric_bounds("received_quantity", 9876543210.0, MAX_QUANTITY_NUMERIC_12_3)
    assert "exceeds maximum allowed database limit" in str(exc_info.value)

    # Value >= 10^8 in numeric(10, 2)
    with pytest.raises(NumericFieldOverflowError):
        validate_numeric_bounds("purchase_rate", 100_000_000.0, MAX_CURRENCY_NUMERIC_10_2)

    # Value >= 10^10 in numeric(12, 2)
    with pytest.raises(NumericFieldOverflowError):
        validate_numeric_bounds("line_total", 10_000_000_000.0, MAX_CURRENCY_NUMERIC_12_2)

    # Negative values
    with pytest.raises(NumericFieldOverflowError):
        validate_numeric_bounds("received_quantity", -1.0, MAX_QUANTITY_NUMERIC_12_3)


@pytest.mark.anyio
async def test_insert_rejects_numeric_overflow_and_rolls_back():
    pool = MockPgPool()
    header = {
        "id": "PINV-TEST-OVERFLOW",
        "store_id": "store_test",
        "supplier_id": "SUPP-01",
        "invoice_number": "INV-OVERFLOW",
        "idempotency_key": "hash_uniq_123",
    }
    # Item with telephone number as quantity (>= 10^9)
    overflow_items = [
        {
            "id": "ITEM-1",
            "product_name": "Test Medicine",
            "received_quantity": 9876543210.0,
            "purchase_rate": 10.0,
        }
    ]
    with pytest.raises(NumericFieldOverflowError) as exc_info:
        await insert_purchase_invoice(pool, header, overflow_items)
    assert "received_quantity" in str(exc_info.value)
    # Ensure header was NOT persisted in database
    assert "PINV-TEST-OVERFLOW" not in pool.invoices


def test_draft_validator_flags_numeric_overflow_as_blocking_error():
    invoice = {
        "id": "PINV-VALIDATE-1",
        "supplier_name": "Apex Pharma",
        "invoice_number": "INV-101",
        "invoice_date": date(2026, 10, 20),
        "items": [
            {
                "product_name": "Test Cap",
                "batch_number": "B123",
                "expiry_date": "2027-12",
                "received_quantity": 9876543210.0,  # Overflow
                "purchase_rate": 10.0,
                "mrp": 20.0,
                "line_total": 500.0,
            }
        ],
        "grand_total": 500.0,
    }
    result = validate_invoice_draft(invoice)
    assert result.is_valid is False
    assert result.can_confirm is False
    assert any("exceeds maximum allowed limit" in err.message for err in result.errors)


def test_fallback_parser_rejects_phone_numbers_and_extracts_clean_items():
    raw_ocr = """SRI SAI PHARMA
Plot No. 12-3, Industrial Estate, Invoice No : SSPL/2026-27/0456
Phone: 0866-2456789 | Email: srisai@gmail.com
Contact : 9876543210 Phone + 0866-2456789
1 Paracetamol 650mg Tab B202505A 05-2027 100 10 =| 3.50 | 2.10 5 220.50
2 | Amoxicillin 500mg Cap AX25031 03-2027 60 0 | 12.00 8.50 12 612.00
Total Items: 2 Subtotal % 832.50
Grand Total % 832.50
"""
    data = fallback_rule_based_parser(raw_ocr)
    assert data["supplier_name"] == "SRI SAI PHARMA"
    assert data["invoice_number"] == "SSPL/2026-27/0456"
    assert len(data["items"]) == 2
    # Ensure contact line with 9876543210 is NOT in items
    for it in data["items"]:
        assert it["received_quantity"] < 10**9
        assert "Contact" not in it["product_name"]
    assert data["items"][0]["product_name"] == "Paracetamol 650mg Tab"
    assert data["items"][0]["received_quantity"] == 100.0
    assert data["items"][0]["free_quantity"] == 10.0
    assert data["items"][0]["mrp"] == 3.5
    assert data["items"][0]["purchase_rate"] == 2.1
