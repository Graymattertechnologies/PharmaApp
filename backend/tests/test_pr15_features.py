"""Billing payments, master catalogue mapping and local OCR parsing (from PR #15)."""

import pytest

from app.core.errors import ApiError
from app.modules.ai_document_scanning.service import _parse_register_lines
from app.modules.bills.service import bill_status, normalize_payment_mode
from app.modules.catalog.service import form_code, shop_category
from app.modules.inventory.service import _bill_price, _parse_bill_text


def test_bill_status_from_payments():
    assert bill_status(100, 100) == ("PAID", 0.0)
    assert bill_status(100, 40) == ("PARTIAL", 60.0)
    assert bill_status(100, 0) == ("CREDIT", 100.0)
    # Paying more than the total never shows negative due.
    assert bill_status(100, 150) == ("PAID", 0.0)


def test_payment_modes_accept_old_online_value():
    assert normalize_payment_mode("online") == "UPI"
    assert normalize_payment_mode("card") == "CARD"
    assert normalize_payment_mode(None) == "CASH"
    with pytest.raises(ApiError):
        normalize_payment_mode("cheque-ish")


@pytest.mark.parametrize(
    ("dosage_form", "name", "expected"),
    [
        ("tablet", "Dolo 650 Tablet", "tablet"),
        ("", "Benadryl Cough Syrup", "syrup"),
        ("suspension", "Dolo 120 Suspension", "syrup"),
        ("infusion", "10 D Infusion", "injection"),
        ("ointment", "Betnovate-N Ointment", "cream_gel"),
        ("", "ORS Powder Sachet", "powder"),
        ("capsule", "Omez 20 Capsule", "capsule"),
        ("", "Asthalin Inhaler", "inhaler"),
        ("eye drop", "Moxi Eye Drop", "drops"),
        ("", "Crepe Bandage", "other"),
    ],
)
def test_master_dosage_forms_map_to_app_forms(dosage_form, name, expected):
    assert form_code(dosage_form, name) == expected


def test_master_categories_map_to_shop_categories():
    assert shop_category("Skin & dermatology") == "derma"
    assert shop_category("Medical devices & diagnostics") == "clinic"
    assert shop_category("Baby care") == "personal_care"
    assert shop_category("Nutrition & protein") == "food"
    assert shop_category("Pain & fever") == "medicine"


def test_sales_register_lines_split_name_quantity_unit():
    lines = _parse_register_lines(
        "SALES REGISTER 08-12-2026\nDolo 650 2 strips\nPan 40 1 strip Rs.45\n"
        "Benadryl Syrup 1 bottle\nCrocin 500mg 10T\nTOTAL 340"
    )
    got = [(line["medicine_name"], line["quantity"]) for line in lines]
    assert got == [("Dolo 650", 2), ("Pan 40", 1), ("Benadryl Syrup", 1), ("Crocin 500mg", 10)]


def test_supplier_bill_text_lines_and_dropped_decimals():
    assert _bill_price("1250") == 12.5
    assert _bill_price("₹45") == 45.0
    lines = _parse_bill_text("Dolo 650 10 30.00\nPARACETAMOL 500\n10 25.00\nTOTAL 55")
    assert [(l["medicineName"], l["quantity"], l["sellingPrice"]) for l in lines] == [
        ("Dolo 650", 10, 30.0),
        ("PARACETAMOL 500", 10, 25.0),
    ]


def test_bill_batch_must_be_unexpired_and_cover_quantity():
    from datetime import datetime, timedelta

    from app.modules.bills.service import _batch_can_cover
    from app.modules.stock import core as stock

    today = datetime.combine(stock._today(), datetime.min.time())
    assert _batch_can_cover({"expiry_date": today + timedelta(days=60), "quantity": 5}, 5)
    assert _batch_can_cover({"expiry_date": today, "quantity": 5}, 1)  # expires today: still sellable
    assert not _batch_can_cover({"expiry_date": today - timedelta(days=1), "quantity": 50}, 1)
    assert not _batch_can_cover({"expiry_date": today + timedelta(days=60), "quantity": 2}, 3)
