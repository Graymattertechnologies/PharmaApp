"""Test script and CLI tool for testing Module 4 Purchase Invoice OCR and Parsing Logic.

Usage:
    # Run test on built-in sample invoice text:
    python test_parse_logic.py

    # Run test on specific image file (runs Tesseract OCR + parser):
    python test_parse_logic.py --image uploads/purchase_invoices/default_store/.../invoice.png

    # Run test on text from a file:
    python test_parse_logic.py --file invoice_sample.txt

    # Run test with custom raw text string:
    python test_parse_logic.py --text "SRI SAI PHARMA\nInvoice: INV-101\n..."
"""

import argparse
import asyncio
import sys
from pathlib import Path

# Add backend directory to sys.path so app imports work cleanly
sys.path.insert(0, str(Path(__file__).resolve().parent))

from app.modules.purchase_invoice_scanning.db import (
    MAX_CURRENCY_NUMERIC_10_2,
    MAX_CURRENCY_NUMERIC_12_2,
    MAX_QUANTITY_NUMERIC_12_3,
    MAX_TAX_PERCENT_NUMERIC_5_2,
    NumericFieldOverflowError,
    validate_numeric_bounds,
)
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser
from app.modules.purchase_invoice_scanning.ocr import extract_text_from_file
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft

SAMPLE_INVOICE_OCR_TEXT = """SRI SAI PHARMA DISTRIBUTORS
Plot No. 12-3, Industrial Estate, Vijayawada - 520007
Contact : 9876543210 Phone + 0866-2456789
GSTIN : 37AABCS1429B1Z
Invoice No : SSPL/2026-27/0456   Date : 2026-10-18
P.O. No : PO-2026-0891

S.No | Medicine Name                | Batch No  | Expiry  | Qty | Free | MRP   | Rate  | Tax% | Total
1    | Paracetamol 650mg Tab        | B202505A  | 05/27   | 100 | 10   | 3.50  | 2.10  | 5.0  | 220.50
2    | Amoxicillin 500mg Cap        | AX25031   | 03/27   | 60  | 0    | 12.00 | 8.50  | 12.0 | 571.20
3    | Vitamin D3 60000 IU Cap      | VTD399    | 11/26   | 40  | 4    | 45.00 | 32.00 | 12.0 | 1433.60
4    | Cetrizine 10mg Tab           | CTZ882    | 09/27   | 80  | 0    | 4.00  | 2.40  | 12.0 | 215.04
5    | Pantoprazole 40mg Tab        | PNT401    | 04/27   | 50  | 5    | 15.00 | 10.50 | 12.0 | 588.00
6    | Metformin 500mg Tab          | MTF551    | 01/28   | 120 | 10   | 6.00  | 3.80  | 5.0  | 478.80

Subtotal    : Rs. 3507.14
Total Tax   : Rs. 420.86
Grand Total : Rs. 3928.00
Terms & Conditions: Goods once sold will not be taken back.
"""


def test_parsing_and_validate(raw_text: str):
    print("=" * 70)
    print("TESTING INVOICE PARSE LOGIC")
    print("=" * 70)

    # 1. Run parser
    parsed = fallback_rule_based_parser(raw_text)

    print("\n[EXTRACTED HEADER]")
    print(f"  Supplier Name : {parsed.get('supplier_name')}")
    print(f"  Supplier GSTIN: {parsed.get('supplier_gstin')}")
    print(f"  Invoice Number: {parsed.get('invoice_number')}")
    print(f"  Invoice Date  : {parsed.get('invoice_date')}")
    print(f"  PO Number     : {parsed.get('purchase_order_number')}")
    print(f"  Subtotal      : {parsed.get('subtotal')}")
    print(f"  Total Tax     : {parsed.get('total_tax')}")
    print(f"  Grand Total   : {parsed.get('total_amount')}")

    items = parsed.get("items") or []
    print(f"\n[EXTRACTED ITEMS ({len(items)} found)]")

    # 2. Check numeric bounds on every field
    overflow_errors = []
    for idx, item in enumerate(items, start=1):
        name = item.get("product_name")
        batch = item.get("batch_number")
        expiry = item.get("expiry_date")
        qty = item.get("received_quantity")
        free_qty = item.get("free_quantity")
        mrp = item.get("mrp")
        rate = item.get("purchase_rate")
        tax = item.get("tax_percentage")
        total = item.get("line_total")

        print(f"  Item #{idx:02d}: {name:<26} | Batch: {str(batch):<10} | Exp: {str(expiry):<8} | "
              f"Qty: {qty:<5} Free: {free_qty:<4} | Rate: {rate:<6} MRP: {mrp:<6} Tax: {tax}% | Total: {total}")

        # Validate numeric bounds
        try:
            validate_numeric_bounds("received_quantity", qty, MAX_QUANTITY_NUMERIC_12_3)
            validate_numeric_bounds("free_quantity", free_qty, MAX_QUANTITY_NUMERIC_12_3)
            validate_numeric_bounds("purchase_rate", rate, MAX_CURRENCY_NUMERIC_10_2)
            validate_numeric_bounds("mrp", mrp, MAX_CURRENCY_NUMERIC_10_2)
            validate_numeric_bounds("tax_percentage", tax, MAX_TAX_PERCENT_NUMERIC_5_2)
            validate_numeric_bounds("line_total", total, MAX_CURRENCY_NUMERIC_12_2)
        except NumericFieldOverflowError as exc:
            overflow_errors.append((name, str(exc)))

    # 3. Check header numeric bounds
    try:
        validate_numeric_bounds("subtotal", parsed.get("subtotal") or 0.0, MAX_CURRENCY_NUMERIC_12_2)
        validate_numeric_bounds("total_tax", parsed.get("total_tax") or 0.0, MAX_CURRENCY_NUMERIC_12_2)
        validate_numeric_bounds("grand_total", parsed.get("total_amount") or 0.0, MAX_CURRENCY_NUMERIC_12_2)
    except NumericFieldOverflowError as exc:
        overflow_errors.append(("HEADER", str(exc)))

    print("\n[NUMERIC BOUNDS CHECK]")
    if overflow_errors:
        print("  FAILED! Numeric overflow errors detected:")
        for source, err in overflow_errors:
            print(f"    - [{source}]: {err}")
    else:
        print("  PASSED! All numeric values are within valid PostgreSQL schema precision bounds.")

    # 4. Run draft validation
    validation = validate_invoice_draft(parsed)
    print("\n[INVOICE DRAFT VALIDATION]")
    print(f"  Is Valid    : {validation.is_valid}")
    print(f"  Can Confirm : {validation.can_confirm}")
    if validation.errors:
        print("  Errors:")
        for err in validation.errors:
            print(f"    - {err.field}: {err.message}")
    if validation.warnings:
        print("  Warnings:")
        for warn in validation.warnings:
            print(f"    - {warn.field}: {warn.message}")

    print("=" * 70)
    return len(overflow_errors) == 0 and len(items) > 0


def main():
    parser = argparse.ArgumentParser(description="Test invoice OCR and parse logic.")
    parser.add_argument("--image", type=str, help="Path to invoice image file (runs Tesseract OCR + Parser)")
    parser.add_argument("--file", type=str, help="Path to text file containing OCR output")
    parser.add_argument("--text", type=str, help="Raw OCR text string")
    args = parser.parse_args()

    if args.image:
        img_path = Path(args.image)
        if not img_path.exists():
            print(f"Error: Image file '{img_path}' does not exist.")
            sys.exit(1)
        print(f"Extracting text with Tesseract OCR from: {img_path}")
        raw_text = asyncio.run(extract_text_from_file(img_path))
    elif args.file:
        file_path = Path(args.file)
        if not file_path.exists():
            print(f"Error: Text file '{file_path}' does not exist.")
            sys.exit(1)
        raw_text = file_path.read_text(encoding="utf-8")
    elif args.text:
        raw_text = args.text
    else:
        # Default: try local uploaded sample if exists, else use built-in sample
        sample_img = Path("uploads/purchase_invoices/default_store/PINV-2026-FCE9A8/scaled_d7c53a4a-90e3-4159-9387-17ba7a80a2fb.png")
        if sample_img.exists():
            print(f"Using uploaded image sample: {sample_img}")
            raw_text = asyncio.run(extract_text_from_file(sample_img))
        else:
            print("Using built-in sample invoice text:")
            raw_text = SAMPLE_INVOICE_OCR_TEXT

    success = test_parsing_and_validate(raw_text)
    if not success:
        sys.exit(1)


if __name__ == "__main__":
    main()
