"""Bulk stock import: reading files, matching columns and checking rows.

Pure tests; no database. The database flow (nothing written before confirm,
all-or-nothing confirm, duplicates against the shop) is in
``test_stock_import_postgres.py``.
"""

from __future__ import annotations

import io
import json
from datetime import date

import pytest

from app.core.errors import ApiError
from app.modules.stock_import import checks, columns, parsers, template

TODAY = date(2026, 12, 10)


# --------------------------------------------------------------------------- #
# Reading files
# --------------------------------------------------------------------------- #


def test_csv_with_title_lines_bom_and_total_line() -> None:
    text = (
        "Sharma Medical Stores\n"
        "Stock report as on 09-12-2026\n"
        "\n"
        "Item Name,Batch No,Exp,Cl. Stock,MRP,P.Rate\n"
        "Dolo 650 Tab,DL2241,08/28,20,30.50,21\n"
        ",,,,,\n"
        "Pan 40,PN99,MAR-28,15,120,90\n"
        "Total,,,35,,\n"
    )
    parsed = parsers.parse_file("stock.csv", text.encode("utf-8-sig"))
    assert parsed.file_type == "csv"
    assert parsed.headers == ["Item Name", "Batch No", "Exp", "Cl. Stock", "MRP", "P.Rate"]
    assert [line for line, _ in parsed.rows] == [5, 7, 8]
    assert parsed.rows[0][1]["Item Name"] == "Dolo 650 Tab"


def test_semicolon_csv_in_windows_1252() -> None:
    text = "Product;Batch;Expiry;Qty;Price\nCrocin Advance;CR1;2027-01-31;10;€5\n"
    parsed = parsers.parse_file("export.csv", text.encode("cp1252"))
    assert parsed.headers == ["Product", "Batch", "Expiry", "Qty", "Price"]
    assert parsed.rows[0][1]["Product"] == "Crocin Advance"


def test_json_list_and_items_wrapper() -> None:
    records = [{"name": "Dolo 650", "batch": "B1", "expiry": "2027-05", "qty": 5, "mrp": 30}]
    assert parsers.parse_file("a.json", json.dumps(records).encode()).rows[0][1]["qty"] == 5
    wrapped = parsers.parse_file("b.json", json.dumps({"items": records}).encode())
    assert wrapped.headers == ["name", "batch", "expiry", "qty", "mrp"]


def test_xlsx_dates_and_float_barcodes() -> None:
    from openpyxl import Workbook

    workbook = Workbook()
    cover = workbook.active
    cover.title = "Cover"
    cover.append(["Exported from old software"])
    sheet = workbook.create_sheet("Stock")
    sheet.append(["Medicine", "Barcode", "Batch", "Expiry", "Qty", "MRP"])
    sheet.append(["Dolo 650", 8901234567890, "DL1", date(2027, 8, 31), 20, 30.0])
    buffer = io.BytesIO()
    workbook.save(buffer)

    parsed = parsers.parse_file("stock.xlsx", buffer.getvalue())
    row = parsed.rows[0][1]
    assert row["Barcode"] == 8901234567890
    assert row["Expiry"] == "2027-08-31"
    assert row["Qty"] == 20


@pytest.mark.parametrize(
    "name,data,code",
    [
        ("stock.pdf", b"x", "UNSUPPORTED_FILE"),
        ("stock.csv", b"", "EMPTY_FILE"),
        ("stock.json", b"{not json", "UNREADABLE_FILE"),
        ("stock.json", b'{"other": 1}', "UNREADABLE_FILE"),
        ("stock.xlsx", b"not a workbook", "UNREADABLE_FILE"),
        ("stock.csv", b"Name,Batch\n", "NO_ROWS"),
    ],
)
def test_unusable_files_are_refused(name: str, data: bytes, code: str) -> None:
    with pytest.raises(ApiError) as caught:
        parsers.parse_file(name, data)
    assert caught.value.code == code


def test_row_limit(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(parsers, "MAX_DATA_ROWS", 2)
    data = "Name,Batch\nA,1\nB,2\nC,3\n".encode()
    with pytest.raises(ApiError) as caught:
        parsers.parse_file("s.csv", data)
    assert caught.value.code == "TOO_MANY_ROWS"


# --------------------------------------------------------------------------- #
# Column matching
# --------------------------------------------------------------------------- #


def test_guess_columns_from_common_export_names() -> None:
    headers = ["Sr", "Item Name", "Mfg", "Batch No", "Exp", "Cl. Stock", "MRP", "P.Rate", "Stock Value"]
    mapping = columns.guess_column_map(headers)
    assert mapping["medicineName"] == "Item Name"
    assert mapping["batchNumber"] == "Batch No"
    assert mapping["expiryDate"] == "Exp"
    assert mapping["quantity"] == "Cl. Stock"
    assert mapping["sellingPrice"] == "MRP"
    assert mapping["purchaseRate"] == "P.Rate"
    assert mapping["barcode"] is None
    assert "Stock Value" not in mapping.values()
    assert columns.missing_required(mapping) == []


def test_column_map_keeps_one_heading_per_field() -> None:
    headers = ["Name", "Batch"]
    cleaned = columns.clean_column_map(
        {"medicineName": "Name", "batchNumber": "Name", "quantity": "Nope", "bogus": "Batch"}, headers
    )
    assert cleaned["medicineName"] == "Name"
    assert cleaned["batchNumber"] is None
    assert cleaned["quantity"] is None
    assert "bogus" not in cleaned


def test_headers_key_ignores_order_and_case() -> None:
    assert columns.headers_key(["Item Name", "Batch"]) == columns.headers_key(["batch", "ITEM NAME"])


# --------------------------------------------------------------------------- #
# One row
# --------------------------------------------------------------------------- #


@pytest.mark.parametrize(
    "raw,expected",
    [
        ("2027-03-31", date(2027, 3, 31)),
        ("2027-03", date(2027, 3, 31)),
        ("31/03/2027", date(2027, 3, 31)),
        ("05-02-27", date(2027, 2, 5)),
        ("03/27", date(2027, 3, 31)),
        ("2/2028", date(2028, 2, 29)),
        ("MAR-27", date(2027, 3, 31)),
        ("March 2027", date(2027, 3, 31)),
        ("Sep'27", date(2027, 9, 30)),
        ("15-Aug-2027", date(2027, 8, 15)),
        ("Exp: 08/28", date(2028, 8, 31)),
        (date(2027, 1, 1), date(2027, 1, 1)),
    ],
)
def test_expiry_formats(raw: object, expected: date) -> None:
    assert checks.parse_expiry(raw) == expected


@pytest.mark.parametrize("raw", ["soon", "13/2027", "31/02/2027", "2027"])
def test_bad_expiry(raw: str) -> None:
    with pytest.raises((ValueError, OverflowError)):
        checks.parse_expiry(raw)


def _check(**inputs: object) -> checks.RowCheck:
    base = {
        "medicineName": "Dolo 650",
        "barcode": None,
        "batchNumber": "DL1",
        "expiryDate": "2027-08",
        "quantity": 20,
        "sellingPrice": "₹ 30.50",
        "purchaseRate": None,
        "reorderLevel": None,
    }
    base.update(inputs)
    return checks.check_row(base, TODAY)


def test_good_row() -> None:
    result = _check()
    assert result.errors == [] and result.warnings == [] and result.skip_reason is None
    assert result.values == {
        "medicineName": "Dolo 650",
        "barcode": "",
        "batchNumber": "DL1",
        "expiryDate": "2027-08-31",
        "quantity": 20,
        "sellingPrice": 30.5,
        "purchaseRate": None,
        "reorderLevel": 10,
    }


@pytest.mark.parametrize(
    "inputs,field",
    [
        ({"medicineName": " "}, "medicineName"),
        ({"batchNumber": None}, "batchNumber"),
        ({"expiryDate": None}, "expiryDate"),
        ({"expiryDate": "next year"}, "expiryDate"),
        ({"expiryDate": "2099-01-01"}, "expiryDate"),
        ({"quantity": None}, "quantity"),
        ({"quantity": -3}, "quantity"),
        ({"quantity": "2.5"}, "quantity"),
        ({"quantity": "ten"}, "quantity"),
        ({"sellingPrice": None}, "sellingPrice"),
        ({"sellingPrice": 0}, "sellingPrice"),
        ({"reorderLevel": "-1"}, "reorderLevel"),
    ],
)
def test_row_errors(inputs: dict, field: str) -> None:
    result = _check(**inputs)
    assert [e["field"] for e in result.errors] == [field]


def test_expired_and_costly_rows_are_warnings_not_errors() -> None:
    result = _check(expiryDate="2025-01", purchaseRate=40)
    assert result.errors == []
    assert {w["field"] for w in result.warnings} == {"expiryDate", "purchaseRate"}


def test_zero_quantity_and_totals_line_are_skipped() -> None:
    assert _check(quantity=0).skip_reason
    assert _check(medicineName="Grand Total").skip_reason


def test_float_barcode_from_excel_keeps_its_digits() -> None:
    assert _check(barcode=8901234567890.0).values["barcode"] == "8901234567890"


# --------------------------------------------------------------------------- #
# The whole file against itself and the shop
# --------------------------------------------------------------------------- #

MAP = {
    "medicineName": "Name",
    "barcode": "Code",
    "batchNumber": "Batch",
    "expiryDate": "Expiry",
    "quantity": "Qty",
    "sellingPrice": "MRP",
    "purchaseRate": None,
    "reorderLevel": None,
}


def _row(row_no: int, name: str, batch: str, code: str = "", **extra: object) -> dict:
    return {
        "row_no": row_no,
        "raw": {"Name": name, "Code": code, "Batch": batch, "Expiry": "2027-08", "Qty": 5, "MRP": 30},
        "edits": extra.pop("edits", {}),
        "skipped": extra.pop("skipped", False),
        "add_to_existing": extra.pop("add_to_existing", False),
    }


def _run(rows: list[dict], stock: list[checks.ExistingBatch] | None = None, catalog: dict | None = None):
    return checks.check_rows(
        rows, column_map=MAP, shop_stock=checks.ShopStock(stock or []), catalog=catalog or {}, today=TODAY
    )


def test_same_medicine_and_batch_twice_in_file() -> None:
    results = _run([_row(2, "Dolo 650", "dl1"), _row(3, "DOLO-650", "DL 1"), _row(4, "Dolo 650", "DL2")])
    assert [status for status, _ in results] == ["READY", "ERROR", "READY"]
    assert "row 2" in results[1][1].errors[0]["message"]


def test_same_barcode_and_batch_with_different_names() -> None:
    results = _run([_row(2, "Dolo 650", "B1", "890"), _row(3, "Dolo 650mg Tablet", "B1", "890")])
    assert [status for status, _ in results] == ["READY", "ERROR"]


def test_skipping_one_duplicate_clears_the_other() -> None:
    results = _run([_row(2, "Dolo 650", "B1", skipped=True), _row(3, "Dolo 650", "B1")])
    assert [status for status, _ in results] == ["SKIPPED", "READY"]


def _existing(**overrides: object) -> checks.ExistingBatch:
    values = {
        "item_id": "item-1",
        "medicine_name": "Dolo 650",
        "barcode": "MANUAL-ABC",
        "batch_number": "B1",
        "expiry_date": date(2027, 8, 31),
        "quantity": 12,
        "archived": False,
    }
    values.update(overrides)
    return checks.ExistingBatch(**values)


def test_batch_already_in_stock_needs_add_to_existing() -> None:
    [(status, check)] = _run([_row(2, "dolo 650", "b1")], [_existing()])
    assert status == "ERROR" and check.existing["itemId"] == "item-1"
    [(status, _)] = _run([_row(2, "dolo 650", "b1", add_to_existing=True)], [_existing()])
    assert status == "READY"


def test_add_to_existing_with_other_expiry_is_an_error() -> None:
    [(status, check)] = _run([_row(2, "Dolo 650", "B1", add_to_existing=True)], [_existing(expiry_date=date(2027, 5, 31))])
    assert status == "ERROR" and check.errors[0]["field"] == "expiryDate"



def test_add_to_existing_accepts_the_same_expiry_month() -> None:
    # The file says 2027-08 (taken as the 31st); the shop saved the 27th.
    [(status, _)] = _run([_row(2, "Dolo 650", "B1", add_to_existing=True)], [_existing(expiry_date=date(2027, 8, 27))])
    assert status == "READY"

def test_archived_batch_must_be_restored_first() -> None:
    [(status, _)] = _run([_row(2, "Dolo 650", "B1", add_to_existing=True)], [_existing(archived=True)])
    assert status == "ERROR"


def test_existing_batch_found_by_barcode_even_with_another_name() -> None:
    [(status, _)] = _run([_row(2, "Paracetamol", "B1", "890")], [_existing(medicine_name="Dolo", barcode="890")])
    assert status == "ERROR"


def test_catalogue_match_fills_a_missing_barcode() -> None:
    entry = {"name": "Dolo 650", "barcode": "8901", "category": "Fever"}
    [(status, check)] = _run([_row(2, "Dolo 650", "B1")], catalog={"name:dolo 650": entry})
    assert status == "READY"
    assert check.values["barcode"] == "8901"
    assert check.catalog == entry


def test_owner_edit_overrides_the_file() -> None:
    [(status, check)] = _run([_row(2, "Dolo 650", "B1", edits={"quantity": "7", "batchNumber": "B9"})])
    assert status == "READY"
    assert check.values["quantity"] == 7 and check.values["batchNumber"] == "B9"


# --------------------------------------------------------------------------- #
# Template
# --------------------------------------------------------------------------- #


def test_template_has_headings_only_and_reads_back() -> None:
    csv_data = template.csv_bytes()
    assert csv_data.decode("utf-8-sig").strip() == ",".join(template.headings())
    from openpyxl import load_workbook

    workbook = load_workbook(io.BytesIO(template.xlsx_bytes()))
    rows = list(workbook["Stock"].iter_rows(values_only=True))
    assert rows == [tuple(template.headings())]
    assert columns.missing_required(columns.guess_column_map(template.headings())) == []
