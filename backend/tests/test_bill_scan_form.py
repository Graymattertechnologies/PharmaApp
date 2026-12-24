"""From a reader's output to the form staff check: nothing guessed, doubts kept."""

from __future__ import annotations

from typing import Any

import pytest

from app.modules.purchase_invoice_scanning.bill_scan import build_form
from app.modules.purchase_invoice_scanning.printed_totals import read_pack, read_parties, read_printed_totals
from app.modules.purchase_invoice_scanning.tally import check_bill

FOOTER = """SUB TOTAL 840.00
DISCOUNT 42.00
CGST 19.95
SGST 19.95
ROUND OFF 0.10
GRAND TOTAL 838.00"""


def row(**over: Any) -> dict[str, Any]:
    return {
        "product_name": "EXAMPLE 500 TAB", "pack": "15S", "batch_number": "B1", "expiry_date": "2030-05",
        "received_quantity": 10, "free_quantity": 2, "mrp": 120.0, "purchase_rate": 84.0,
        "discount_percent": 5, "tax_percentage": 5, "printed_amount": 798.0, **over,
    }


def parsed(*rows: dict[str, Any], **over: Any) -> dict[str, Any]:
    return {
        "supplier_name": "EXAMPLE AGENCIES", "invoice_number": "A1", "invoice_date": "2026-12-01",
        "items": list(rows) or [row()], **over,
    }


def test_printed_totals_reach_the_form_and_agree() -> None:
    form, doubts, _ = build_form(parsed(), FOOTER)
    assert (form.printed.subtotal, form.printed.discount, form.printed.rounding) == (840, 42, 0.1)
    assert (form.printed.cgst, form.printed.sgst, form.printed.grand_total) == (19.95, 19.95, 838)
    form.items[0].count = 12
    flags = {f["field"] for f in check_bill(form, doubts=doubts)["flags"]}
    assert flags == {"supplier_gstin"}


def test_values_the_bill_does_not_print_stay_empty() -> None:
    form, _, _ = build_form(
        parsed(row(_quantity_not_printed=True, _gst_not_printed=True, mrp=0, batch_number=None)), FOOTER
    )
    item = form.items[0]
    assert (item.quantity, item.gst_percent, item.mrp, item.batch_number) == (None, None, None, None)
    fields = {f["field"] for f in check_bill(form)["flags"] if f["code"] == "UNCLEAR_FIELD"}
    assert {"quantity", "gst_percent", "mrp", "batch_number"} <= fields


def test_a_rate_from_the_amount_is_said_to_be_so() -> None:
    form, _, notes = build_form(parsed(row(_rate_not_printed=True, purchase_rate=0)), "")
    assert form.items[0].rate == 79.8 and form.items[0].rate_from_amount
    assert any("no rate column" in note for note in notes)


def test_two_readings_of_a_total_that_differ_are_flagged() -> None:
    _, doubts, _ = build_form(parsed(printed={"grand_total": 883.0}), FOOTER)
    assert [d["field"] for d in doubts] == ["grand_total"]


def test_a_value_the_form_refuses_is_dropped_not_guessed() -> None:
    form, _, _ = build_form(parsed(row(expiry_date="99/99", tax_percentage=500)), "")
    assert form.items[0].expiry_date is None and form.items[0].gst_percent is None
    assert form.items[0].batch_number == "B1"


def test_the_sign_of_the_rounding_is_kept() -> None:
    assert read_printed_totals("ROUND OFF -0.40\nGRAND TOTAL 500.00")["rounding"] == -0.4


@pytest.mark.parametrize(
    ("pack", "name", "size"),
    [("15S", "X", 15), ("1X10", "X", 10), (None, "GLYCOMET 10'S TAB", 10), (None, "CARVEDILOL M-6.25/25 TAB", None)],
)
def test_pack_sizes(pack: Any, name: str, size: Any) -> None:
    assert read_pack(pack, name).get("pack_size") == size


def test_the_first_gstin_is_the_suppliers_and_bank_details_are_left_out() -> None:
    text = "EXAMPLE AGENCIES\nGSTIN: 37ABCDE1234F1Z5\nTo: DEMO MEDICALS\nGSTIN: 37PQRSX6789K1Z2\nBANK A/C 123456789012 IFSC HDFC0000001"
    parties = read_parties(text)
    assert parties["supplier_gstin"] == "37ABCDE1234F1Z5" and parties["buyer_gstin"] == "37PQRSX6789K1Z2"
    form, _, _ = build_form(parsed(), text)
    assert "123456789012" not in form.model_dump_json()


@pytest.mark.parametrize(("heading", "said"), [("Rate Dis% Gst% Amount", False), ("Rate GST Net Amt", True)])
def test_a_shared_discount_is_only_reported_without_a_discount_column(heading: str, said: bool) -> None:
    _, _, notes = build_form(parsed(_columns=["quantity"], _header_line=heading), FOOTER)
    assert any("only at the bottom" in note for note in notes) is said
