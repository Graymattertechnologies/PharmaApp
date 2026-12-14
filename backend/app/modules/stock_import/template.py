"""The blank stock file owners can download and fill in.

It holds headings only, never sample medicines, so an unedited template can
never add made-up stock.
"""

from __future__ import annotations

import csv
import io

from app.modules.stock_import.columns import FIELD_LABELS, FIELDS, REQUIRED_FIELDS

_NOTES = {
    "medicineName": "Name as you sell it, e.g. with strength and form",
    "barcode": "Optional. Left empty, the catalogue barcode is used when the name matches",
    "batchNumber": "As printed on the pack",
    "expiryDate": "2027-03-31, 31/03/2027, 03/27 or MAR-27 (month only means its last day)",
    "quantity": "Whole number in hand, in the unit you sell",
    "sellingPrice": "Price per unit you sell (usually the MRP)",
    "purchaseRate": "Optional. Used only for the stock value total",
    "reorderLevel": "Optional. Defaults to 10",
}


def headings() -> list[str]:
    return [FIELD_LABELS[name] for name in FIELDS]


def csv_bytes() -> bytes:
    buffer = io.StringIO()
    csv.writer(buffer).writerow(headings())
    # utf-8-sig so Excel opens it with the right characters.
    return buffer.getvalue().encode("utf-8-sig")


def xlsx_bytes() -> bytes:
    from openpyxl import Workbook
    from openpyxl.styles import Font

    workbook = Workbook()
    sheet = workbook.active
    sheet.title = "Stock"
    sheet.append(headings())
    for cell in sheet[1]:
        cell.font = Font(bold=True)
    for index, _ in enumerate(FIELDS, start=1):
        sheet.column_dimensions[sheet.cell(row=1, column=index).column_letter].width = 22
    sheet.freeze_panes = "A2"

    guide = workbook.create_sheet("How to fill")
    guide.append(["Column", "Required", "What to enter"])
    for cell in guide[1]:
        cell.font = Font(bold=True)
    for name in FIELDS:
        guide.append([FIELD_LABELS[name], "Yes" if name in REQUIRED_FIELDS else "No", _NOTES[name]])
    guide.column_dimensions["A"].width = 22
    guide.column_dimensions["B"].width = 10
    guide.column_dimensions["C"].width = 80

    buffer = io.BytesIO()
    workbook.save(buffer)
    return buffer.getvalue()
