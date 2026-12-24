"""The client's acceptance tests for "Supplier bill scan and tally"."""

from datetime import date
from typing import Any

import pytest

from app.modules.purchase_invoice_scanning.bill_form import BillForm
from app.modules.purchase_invoice_scanning.tally import check_bill, valid_gstin

TODAY = date(2026, 12, 23)
SAME_STATE, OTHER_STATE = "36AAAPS1111A1ZK", "27AAAPS3333C1Z3"


def example(item: dict[str, Any] | None = None, printed: dict[str, Any] | None = None, **bill: Any) -> BillForm:
    """The invented item of the specification, as the only one on the bill."""
    return BillForm.model_validate(
        {
            "supplier_name": "Example Agencies", "supplier_gstin": SAME_STATE, "buyer_gstin": "36AAAPB2222B1ZT",
            "invoice_number": "E-1", "invoice_date": "2026-12-20",
            "items": [{
                "line_id": "L1", "product_name": "Example Tablet", "pack": "15s", "pack_size": 15, "batch_number": "EX1",
                "expiry_date": "2028-06", "quantity": 10, "free_quantity": 2, "count": 12, "mrp": 120, "rate": 84,
                "discount_percent": 5, "gst_percent": 5, "amount": 840, **(item or {}),
            }],
            "printed": {
                "subtotal": 840, "discount": 42, "taxable": 798, "cgst": 19.95, "sgst": 19.95,
                "rounding": 0.10, "grand_total": 838, "total_quantity": 12, **(printed or {}),
            },
            **bill,
        }
    )


def run(bill: BillForm, **kwargs: Any) -> dict[str, Any]:
    return check_bill(bill, today=TODAY, **kwargs)


def found(result: dict[str, Any]) -> list[tuple[str, str]]:
    return [(flag["code"], flag["message"]) for flag in result["flags"]]


def test_1_example_bill_matches():
    result = run(example())
    assert (result["result"], result["flags"]) == ("MATCHED", [])
    row, totals = result["items"][0], result["totals"]
    assert (row["received"], row["tablets"], row["mrp_value"]) == ("12", "180", "1440.00")
    assert (row["cost"], row["unit_cost"], row["difference"]) == ("837.90", "69.83", "0")
    assert (totals["subtotal"], totals["discount"], totals["taxable"], totals["gst"]) == ("840.00", "42.00", "798.00", "39.90")
    assert (totals["cgst"], totals["sgst"]) == ("19.95", "19.95")
    assert (totals["before_rounding"], totals["rounding"], totals["grand_total"]) == ("837.90", "0.10", "838.00")


def test_2_one_strip_short():
    result = run(example({"count": 11}))
    assert result["result"] == "NEEDS_REVIEW"
    assert found(result) == [("QUANTITY_MISMATCH", "Short by 1 strip (15 tablets).")]


def test_3_wrong_grand_total_is_not_called_rounding():
    for rounding in (0.10, None):
        result = run(example(printed={"grand_total": 848, "rounding": rounding}))
        assert [code for code, _ in found(result)] == ["AMOUNT_MISMATCH"]
        assert "The difference is ₹10.00." in found(result)[0][1]
        assert result["totals"]["rounding"] == "0.10"


@pytest.mark.parametrize(
    "before, rounding, grand", [(1000.35, "-0.35", "1000.00"), (1000.50, "0.50", "1001.00"), (1000.49, "-0.49", "1000.00")]
)
def test_4_rounding_goes_to_the_nearest_rupee(before: float, rounding: str, grand: str):
    result = run(example(
        {"quantity": 1, "free_quantity": 0, "count": 1, "rate": before, "amount": before, "mrp": 2000, "discount_percent": 0, "gst_percent": 0},
        {"subtotal": None, "discount": None, "taxable": None, "cgst": None, "sgst": None, "rounding": None, "grand_total": float(grand), "total_quantity": 1},
    ))
    assert found(result) == []
    assert (result["totals"]["rounding"], result["totals"]["grand_total"]) == (rounding, grand)


def test_5_misprinted_item_amount():
    assert found(run(example({"amount": 480}))) == [
        ("AMOUNT_MISMATCH", "The bill prints ₹480.00, but ₹840.00 is expected.")
    ]


def test_6_misread_mrp():
    assert found(run(example({"mrp": 12}))) == [("MRP_PROBLEM", "Cost per strip ₹69.83 is above MRP ₹12.00.")]


def test_7_gst_halves_do_not_make_the_total():
    assert found(run(example(printed={"cgst": 19, "sgst": 19}))) == [
        ("GST_SPLIT_MISMATCH", "CGST and SGST add up to ₹38.00 against ₹39.90.")
    ]


def two_rates() -> BillForm:
    bill = example()
    second = bill.items[0].model_copy(update={"line_id": "L2", "gst_percent": 12, "batch_number": "EX2"})
    bill.items.append(second)
    bill.printed = bill.printed.model_copy(update={
        "subtotal": 1680, "discount": 84, "taxable": 1596, "cgst": 67.83, "sgst": 67.83, "rounding": 0.34,
        "grand_total": 1732, "total_quantity": 24,
    })
    return bill


def test_8_each_gst_rate_is_worked_out_on_its_own():
    result = run(two_rates())
    assert found(result) == []
    assert result["totals"]["gst_groups"] == [
        {"rate": "5", "taxable": "798.00", "gst": "39.90"}, {"rate": "12", "taxable": "798.00", "gst": "95.76"},
    ]


def test_9_another_state_is_checked_on_igst():
    igst = {"cgst": None, "sgst": None, "igst": 39.90}
    result = run(example(printed=igst, supplier_gstin=OTHER_STATE))
    assert found(result) == []
    assert (result["totals"]["igst"], result["totals"]["cgst"]) == ("39.90", "0.00")
    assert found(run(example(supplier_gstin=OTHER_STATE)))[0][0] == "GST_SPLIT_MISMATCH"
    assert found(run(example(printed=igst)))[0][0] == "GST_SPLIT_MISMATCH"


def test_10_a_duplicate_cannot_be_accepted():
    result = run(example(), duplicate={"id": "PINV-OLD"})
    assert [(f["code"], f["can_accept"]) for f in result["flags"]] == [("DUPLICATE_BILL", False)]
    assert result["duplicate_id"] == "PINV-OLD"


# --- The rest of the specification -----------------------------------------


def test_split_schemes_must_make_whole_packs():
    whole = run(example({"quantity": 4.5, "free_quantity": 0.5, "count": 5, "amount": 378}))
    assert not any(code == "QUANTITY_MISMATCH" and "whole" in text for code, text in found(whole))
    assert any("not a whole pack" in text for _, text in found(run(example({"quantity": 4.5, "count": 6}))))


def test_boxes_are_counted_in_strips():
    row = run(example({"unit": "box", "strips_per_box": 10, "quantity": 1, "free_quantity": 0, "count": 10, "rate": 840}))["items"][0]
    assert (row["received"], row["tablets"], row["unit_cost"]) == ("10", "150", "83.79")


def test_supplier_printing_billed_quantity_only():
    result = run(example(printed={"total_quantity": 10}))
    assert (found(result), result["quantity_basis"]) == ([], "billed")
    # Once remembered as counting free strips too, the same figure is a mismatch.
    assert found(run(example(printed={"total_quantity": 10}), profile={"quantity_basis": "received"}))[0][0] == "QUANTITY_MISMATCH"


def test_expiry_and_changed_mrp():
    assert "missing" in found(run(example({"expiry_date": None})))[0][1]
    assert "expires soon" in found(run(example({"expiry_date": "2027-02"})))[0][1]
    expired = run(example({"expiry_date": "2026-11"}))["flags"][0]
    assert (expired["code"], expired["can_accept"]) == ("EXPIRY_PROBLEM", False)
    assert found(run(example(), last_mrps={"L1": 110})) == [
        ("MRP_PROBLEM", "MRP changed from ₹110.00 to ₹120.00 since the last purchase.")
    ]


def test_rounding_out_of_range():
    assert [code for code, _ in found(run(example(printed={"rounding": 1.10, "grand_total": 839})))] == ["ROUNDING_OUT_OF_RANGE"]
    assert [code for code, _ in found(run(example(printed={"rounding": None, "grand_total": 837})))] == ["ROUNDING_OUT_OF_RANGE"]


def test_adjustments_come_before_rounding():
    result = run(example(printed={"adjustments": -37.90, "rounding": 0, "grand_total": 800}))
    assert (found(result), result["totals"]["before_rounding"]) == ([], "800.00")


def test_nothing_matches_until_it_is_counted():
    result = run(example({"count": None}))
    assert (result["result"], result["flags"], result["missing_counts"]) == ("NEEDS_REVIEW", [], ["L1"])


def test_acceptance_key_changes_with_the_figure():
    keys = {run(example({"count": n}))["flags"][0]["key"] for n in (11, 10)}
    assert len(keys) == 2


def test_gstin_check_character():
    assert valid_gstin("27AAPFU0939F1ZV") and not valid_gstin("27AAPFU0939F1ZW")
