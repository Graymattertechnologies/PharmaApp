"""Unit tests for Phase 2: Purchase Invoice Models, Schemas, and Validation."""

from datetime import date
import pytest
from pydantic import ValidationError

from app.modules.purchase_invoice_scanning.models import (
    InvoiceStatus,
    PurchaseInvoice,
    PurchaseInvoiceLineItem,
)
from app.modules.purchase_invoice_scanning.schemas import (
    PurchaseInvoiceConfirmRequest,
    PurchaseInvoiceDraftUpdate,
)


def test_valid_line_item_computations() -> None:
    """Verify that valid line item auto-computes line total, base quantity, and discount/tax amounts."""
    item = PurchaseInvoiceLineItem(
        raw_medicine_name="Paracetamol 650mg Dolo",
        product_name="Dolo 650 Tablet",
        batch_number="DL8812",
        expiry_date="2027-11",
        quantity=10,
        unit="strip",
        pack_size=15,  # 15 tablets per strip -> base_quantity = 150
        unit_cost_price=20.0,  # Gross = 200.0
        mrp=30.0,
        discount_percent=5.0,  # Discount = 10.0, Taxable = 190.0
        tax_rate=12.0,         # Tax = 22.8
    )
    
    assert item.base_quantity == 150.0
    assert item.discount_amount == 10.0
    assert item.tax_amount == 22.8
    assert item.line_total == 212.8
    assert item.batch_number == "DL8812"


def test_invalid_line_item_quantity_rejected() -> None:
    """Quantity must be strictly greater than 0."""
    with pytest.raises(ValidationError) as exc_info:
        PurchaseInvoiceLineItem(
            raw_medicine_name="Amoxicillin 500mg",
            batch_number="AX100",
            expiry_date="2027-06",
            quantity=0,  # Invalid
            unit_cost_price=50.0,
        )
    assert "greater than 0" in str(exc_info.value)


def test_invalid_mrp_less_than_cost_rejected() -> None:
    """MRP printed on the medicine cannot be less than the purchase cost."""
    with pytest.raises(ValidationError) as exc_info:
        PurchaseInvoiceLineItem(
            raw_medicine_name="Azithromycin 500mg",
            batch_number="AZ500",
            expiry_date="2028-01",
            quantity=5,
            unit_cost_price=100.0,
            mrp=80.0,  # Invalid: MRP < cost
        )
    assert "MRP (80.0) cannot be less than purchase cost price (100.0)" in str(exc_info.value)


def test_invalid_expiry_date_format_rejected() -> None:
    """Expiry dates must adhere to YYYY-MM or YYYY-MM-DD format with valid calendar ranges."""
    with pytest.raises(ValidationError) as exc_info:
        PurchaseInvoiceLineItem(
            raw_medicine_name="Cetirizine 10mg",
            batch_number="CT12",
            expiry_date="invalid-date",
            quantity=2,
            unit_cost_price=15.0,
        )
    assert "Expiry date must be in YYYY-MM or YYYY-MM-DD" in str(exc_info.value)

    # Invalid month (13)
    with pytest.raises(ValidationError):
        PurchaseInvoiceLineItem(
            raw_medicine_name="Cetirizine 10mg",
            batch_number="CT12",
            expiry_date="2027-13",
            quantity=2,
            unit_cost_price=15.0,
        )


def test_valid_purchase_invoice_with_items() -> None:
    """Verify full PurchaseInvoice document creation and automatic totals consistency."""
    item1 = PurchaseInvoiceLineItem(
        raw_medicine_name="Dolo 650",
        batch_number="DL01",
        expiry_date="2027-10",
        quantity=10,
        pack_size=10,
        unit_cost_price=25.0,  # 250
        tax_rate=12.0,         # 30.0 tax -> total = 280.0
    )
    item2 = PurchaseInvoiceLineItem(
        raw_medicine_name="Azithral 500",
        batch_number="AZ02",
        expiry_date="2028-05",
        quantity=5,
        pack_size=5,
        unit_cost_price=100.0, # 500
        tax_rate=12.0,         # 60.0 tax -> total = 560.0
    )

    # Net total = 280.0 + 560.0 = 840.0
    invoice = PurchaseInvoice(
        store_id="store-test-001",
        supplier_name="Apollo Wholesale Distributors",
        invoice_number="INV-2026-0099",
        invoice_date=date(2026, 10, 15),
        status=InvoiceStatus.REVIEW_REQUIRED,
        total_amount=840.0,
        items=[item1, item2],
    )

    assert invoice.status == InvoiceStatus.REVIEW_REQUIRED
    assert invoice.subtotal == 750.0
    assert invoice.total_tax == 90.0
    assert invoice.total_amount == 840.0
    assert len(invoice.items) == 2


def test_invoice_date_can_remain_unset_until_verified() -> None:
    invoice = PurchaseInvoice(
        store_id="store-test-001",
        supplier_name="Supplier awaiting review",
        invoice_number="DRAFT-001",
        total_amount=0.0,
    )

    assert invoice.invoice_date is None


def test_invoice_totals_mismatch_rejected() -> None:
    """Reject invoice if declared total_amount differs from item calculations beyond tolerance."""
    item = PurchaseInvoiceLineItem(
        raw_medicine_name="Paracetamol 500",
        batch_number="P500",
        expiry_date="2027-08",
        quantity=10,
        unit_cost_price=10.0,  # 100
        tax_rate=0.0,          # Line total = 100.0
    )

    with pytest.raises(ValidationError) as exc_info:
        PurchaseInvoice(
            store_id="store-test-001",
            supplier_name="MedPlus Supply",
            invoice_number="INV-001",
            invoice_date=date(2026, 10, 15),
            total_amount=500.0,  # Mismatch: items sum to 100, not 500
            items=[item],
        )
    assert "does not match computed line sum" in str(exc_info.value)


def test_confirm_request_idempotency_key_validation() -> None:
    """Idempotency key must be at least 8 characters to prevent accidental empty key reuse."""
    with pytest.raises(ValidationError):
        PurchaseInvoiceConfirmRequest(idempotency_key="short")

    valid_req = PurchaseInvoiceConfirmRequest(idempotency_key="idemp-key-uuid-12345678")
    assert valid_req.idempotency_key == "idemp-key-uuid-12345678"


def test_invoice_statuses_enum() -> None:
    """Verify all supported lifecycle statuses."""
    expected = {
        "UPLOADED",
        "PROCESSING",
        "REVIEW_REQUIRED",
        "READY_FOR_CONFIRMATION",
        "CONFIRMED",
        "FAILED",
    }
    actual = {s.value for s in InvoiceStatus}
    assert actual == expected
