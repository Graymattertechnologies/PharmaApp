"""Check each import row and work out what it would do to the shop's stock.

``check_row`` looks at one row on its own (required values, dates, numbers).
``check_rows`` adds what needs the whole file and the shop: the same batch
twice in the file, a batch the shop already holds, and the catalogue match.
Nothing here writes to the database.
"""

from __future__ import annotations

import calendar
import re
from dataclasses import dataclass, field
from datetime import date, datetime
from typing import Any

from app.modules.stock_import.columns import FIELD_LABELS, FIELDS

DEFAULT_REORDER_LEVEL = 10
MAX_NAME_LENGTH = 160
MAX_CODE_LENGTH = 80
MAX_QUANTITY = 10_000_000
MAX_PRICE = 10_000_000

_MONTHS = {
    name: index
    for index, names in enumerate(
        (
            (),
            ("jan", "january"),
            ("feb", "february"),
            ("mar", "march"),
            ("apr", "april"),
            ("may",),
            ("jun", "june"),
            ("jul", "july"),
            ("aug", "august"),
            ("sep", "sept", "september"),
            ("oct", "october"),
            ("nov", "november"),
            ("dec", "december"),
        )
    )
    for name in names
}
_TOTAL_LINE = re.compile(r"^\s*(grand\s*)?(sub\s*)?total\b", re.IGNORECASE)


# --------------------------------------------------------------------------- #
# Keys used to spot the same medicine and batch
# --------------------------------------------------------------------------- #


def name_key(name: Any) -> str:
    """'DOLO-650 Tab' and 'dolo 650 tab' are the same name."""
    return re.sub(r"[^a-z0-9]", "", str(name or "").lower())


def batch_key(batch: Any) -> str:
    return re.sub(r"\s+", "", str(batch or "")).upper()


def barcode_key(barcode: Any) -> str:
    return re.sub(r"\s+", "", str(barcode or ""))


# --------------------------------------------------------------------------- #
# Value parsers
# --------------------------------------------------------------------------- #


def _text(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, float) and value.is_integer():
        value = int(value)
    return re.sub(r"\s+", " ", str(value)).strip()


def _last_day(year: int, month: int) -> date:
    return date(year, month, calendar.monthrange(year, month)[1])


def _year(raw: str) -> int:
    year = int(raw)
    return 2000 + year if year < 100 else year


def parse_expiry(value: Any) -> date | None:
    """Read an expiry date the way Indian pharmacy software writes it.

    Month-only dates (``03/27``, ``MAR-27``, ``2027-03``) mean the end of that
    month. Full dates are day-first (``31/03/2027``), as in India.
    """
    if value is None:
        return None
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    text = _text(value).lower()
    if not text:
        return None
    text = re.sub(r"^(exp(iry)?\.?\s*:?\s*)", "", text)
    # ISO date or date-time: 2027-03-31, 2027-03-31T00:00:00
    match = re.fullmatch(r"(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[ t].*)?", text)
    if match:
        return date(int(match[1]), int(match[2]), int(match[3]))
    # Year and month: 2027-03, 2027/3
    match = re.fullmatch(r"(\d{4})[-/.](\d{1,2})", text)
    if match:
        return _last_day(int(match[1]), int(match[2]))
    # Day-first full date: 31/03/2027, 31-03-27
    match = re.fullmatch(r"(\d{1,2})[-/.](\d{1,2})[-/.](\d{2}|\d{4})", text)
    if match:
        return date(_year(match[3]), int(match[2]), int(match[1]))
    # Month and year: 03/27, 3-2027
    match = re.fullmatch(r"(\d{1,2})[-/.](\d{2}|\d{4})", text)
    if match:
        return _last_day(_year(match[2]), int(match[1]))
    # Month name: MAR-27, Mar 2027, March/27, 31-Mar-2027
    match = re.fullmatch(r"(?:(\d{1,2})[-/. ]+)?([a-z]{3,9})[-/. ,']*(\d{2}|\d{4})", text)
    if match and match[2] in _MONTHS:
        month, year = _MONTHS[match[2]], _year(match[3])
        if match[1]:
            return date(year, month, int(match[1]))
        return _last_day(year, month)
    raise ValueError(text)


def parse_number(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value)
    text = _text(value).lower()
    text = re.sub(r"(rs\.?|inr|₹|/-)", "", text).replace(",", "").strip()
    if not text:
        return None
    return float(text)


# --------------------------------------------------------------------------- #
# One row on its own
# --------------------------------------------------------------------------- #


@dataclass
class RowCheck:
    values: dict[str, Any] = field(default_factory=dict)
    errors: list[dict[str, str]] = field(default_factory=list)
    warnings: list[dict[str, str]] = field(default_factory=list)
    skip_reason: str | None = None
    catalog: dict[str, Any] | None = None
    existing: dict[str, Any] | None = None

    def error(self, field_name: str | None, message: str) -> None:
        self.errors.append({"field": field_name or "", "message": message})

    def warn(self, field_name: str | None, message: str) -> None:
        self.warnings.append({"field": field_name or "", "message": message})

    def to_json(self) -> dict[str, Any]:
        return {
            "values": self.values,
            "errors": self.errors,
            "warnings": self.warnings,
            "skipReason": self.skip_reason,
            "catalog": self.catalog,
            "existing": self.existing,
        }


def row_inputs(
    raw: dict[str, Any], column_map: dict[str, str | None], edits: dict[str, Any]
) -> dict[str, Any]:
    """The value of each field for a row: the owner's edit, else the file's cell."""
    inputs: dict[str, Any] = {}
    for name in FIELDS:
        if name in edits:
            inputs[name] = edits[name]
        else:
            header = column_map.get(name)
            inputs[name] = raw.get(header) if header else None
    return inputs


def check_row(inputs: dict[str, Any], today: date) -> RowCheck:
    result = RowCheck()
    values = result.values

    name = _text(inputs.get("medicineName"))
    values["medicineName"] = name
    if not name:
        result.error("medicineName", "Medicine name is missing")
    elif _TOTAL_LINE.match(name):
        result.skip_reason = "Looks like a totals line, not a medicine"
    elif len(name) < 2:
        result.error("medicineName", "Medicine name is too short")
    elif len(name) > MAX_NAME_LENGTH:
        result.error("medicineName", f"Medicine name is longer than {MAX_NAME_LENGTH} characters")

    barcode = barcode_key(_text(inputs.get("barcode")))
    values["barcode"] = barcode
    if len(barcode) > MAX_CODE_LENGTH:
        result.error("barcode", f"Barcode is longer than {MAX_CODE_LENGTH} characters")

    batch = _text(inputs.get("batchNumber"))
    values["batchNumber"] = batch
    if not batch:
        result.error("batchNumber", "Batch number is missing")
    elif len(batch) > MAX_CODE_LENGTH:
        result.error("batchNumber", f"Batch number is longer than {MAX_CODE_LENGTH} characters")

    raw_expiry = inputs.get("expiryDate")
    values["expiryDate"] = None
    try:
        expiry = parse_expiry(raw_expiry)
    except (ValueError, OverflowError):
        expiry = None
        result.error(
            "expiryDate",
            f"Expiry date '{_text(raw_expiry)}' is not a date. Use a form like 2027-03-31, 31/03/2027, 03/27 or MAR-27",
        )
    else:
        if expiry is None:
            result.error("expiryDate", "Expiry date is missing")
        else:
            values["expiryDate"] = expiry.isoformat()
            if expiry < today:
                result.warn("expiryDate", "Already expired: it will be added as expired stock, ready for a supplier return")
            elif expiry.year > today.year + 15:
                result.error("expiryDate", f"Expiry year {expiry.year} looks wrong")

    raw_quantity = inputs.get("quantity")
    values["quantity"] = None
    try:
        quantity = parse_number(raw_quantity)
    except ValueError:
        quantity = None
        result.error("quantity", f"Quantity '{_text(raw_quantity)}' is not a number")
    else:
        if quantity is None:
            result.error("quantity", "Quantity is missing")
        elif quantity < 0:
            result.error("quantity", "Quantity is negative. Check this batch in your old software")
        elif not float(quantity).is_integer():
            result.error("quantity", f"Quantity {quantity:g} is not a whole number")
        elif quantity > MAX_QUANTITY:
            result.error("quantity", "Quantity is too large")
        else:
            values["quantity"] = int(quantity)
            if quantity == 0 and result.skip_reason is None:
                result.skip_reason = "Quantity is 0, so there is no stock to add"

    raw_price = inputs.get("sellingPrice")
    values["sellingPrice"] = None
    try:
        price = parse_number(raw_price)
    except ValueError:
        price = None
        result.error("sellingPrice", f"Selling price '{_text(raw_price)}' is not a number")
    else:
        if price is None:
            result.error("sellingPrice", "Selling price / MRP is missing")
        elif price <= 0:
            result.error("sellingPrice", "Selling price / MRP must be more than 0")
        elif price > MAX_PRICE:
            result.error("sellingPrice", "Selling price is too large")
        else:
            values["sellingPrice"] = round(price, 2)

    raw_rate = inputs.get("purchaseRate")
    values["purchaseRate"] = None
    try:
        rate = parse_number(raw_rate)
    except ValueError:
        result.warn("purchaseRate", f"Purchase rate '{_text(raw_rate)}' is not a number and is ignored")
    else:
        if rate is not None:
            if rate < 0:
                result.warn("purchaseRate", "Purchase rate is negative and is ignored")
            else:
                values["purchaseRate"] = round(rate, 2)
                if values["sellingPrice"] is not None and rate > values["sellingPrice"]:
                    result.warn("purchaseRate", "Purchase rate is higher than the selling price")

    raw_reorder = inputs.get("reorderLevel")
    values["reorderLevel"] = DEFAULT_REORDER_LEVEL
    try:
        reorder = parse_number(raw_reorder)
    except ValueError:
        result.error("reorderLevel", f"Reorder level '{_text(raw_reorder)}' is not a number")
    else:
        if reorder is not None:
            if reorder < 0 or not float(reorder).is_integer():
                result.error("reorderLevel", "Reorder level must be a whole number, 0 or more")
            else:
                values["reorderLevel"] = int(reorder)
    return result


# --------------------------------------------------------------------------- #
# The whole file against itself and the shop
# --------------------------------------------------------------------------- #


@dataclass
class ExistingBatch:
    item_id: str
    medicine_name: str
    barcode: str
    batch_number: str
    expiry_date: date | None
    quantity: int
    archived: bool

    def to_json(self) -> dict[str, Any]:
        return {
            "itemId": self.item_id,
            "medicineName": self.medicine_name,
            "barcode": self.barcode,
            "batchNumber": self.batch_number,
            "expiryDate": self.expiry_date.isoformat() if self.expiry_date else None,
            "quantity": self.quantity,
            "archived": self.archived,
        }


class ShopStock:
    """The shop's current batches, looked up by barcode+batch and name+batch."""

    def __init__(self, batches: list[ExistingBatch]) -> None:
        self.by_barcode: dict[tuple[str, str], ExistingBatch] = {}
        self.by_name: dict[tuple[str, str], ExistingBatch] = {}
        for batch in batches:
            bkey = batch_key(batch.batch_number)
            if batch.barcode:
                self.by_barcode.setdefault((batch.barcode, bkey), batch)
            self.by_name.setdefault((name_key(batch.medicine_name), bkey), batch)

    def find(self, barcode: str, name: str, batch: str) -> ExistingBatch | None:
        bkey = batch_key(batch)
        if barcode and (barcode, bkey) in self.by_barcode:
            return self.by_barcode[(barcode, bkey)]
        return self.by_name.get((name_key(name), bkey))


def _date(value: str | None) -> date | None:
    return date.fromisoformat(value) if value else None


def _same_month(a: date, b: date) -> bool:
    return (a.year, a.month) == (b.year, b.month)


def check_rows(
    rows: list[dict[str, Any]],
    *,
    column_map: dict[str, str | None],
    shop_stock: ShopStock,
    catalog: dict[str, dict[str, Any]],
    today: date,
) -> list[tuple[str, RowCheck]]:
    """Check every row. Each input row has ``row_no``, ``raw``, ``edits``,
    ``skipped`` and ``add_to_existing``; returns (status, check) per row."""
    checks: list[RowCheck] = []
    for row in rows:
        inputs = row_inputs(row["raw"], column_map, row.get("edits") or {})
        checks.append(check_row(inputs, today))

    first_seen: dict[tuple[str, str], int] = {}
    results: list[tuple[str, RowCheck]] = []
    for row, check in zip(rows, checks):
        values = check.values
        skipped_by_owner = bool(row.get("skipped"))
        in_play = not skipped_by_owner and check.skip_reason is None

        # Catalogue match: a barcode match wins, else the exact name. Nothing
        # is guessed from a partial name.
        match = None
        if values.get("barcode"):
            match = catalog.get("barcode:" + values["barcode"])
        if match is None and values.get("medicineName"):
            match = catalog.get("name:" + values["medicineName"].lower())
        check.catalog = match
        if match and not values.get("barcode") and match.get("barcode"):
            values["barcode"] = match["barcode"]

        if in_play and values.get("medicineName") and values.get("batchNumber"):
            # The same medicine and batch twice in this file.
            keys = [("name", name_key(values["medicineName"]) + "|" + batch_key(values["batchNumber"]))]
            if values.get("barcode"):
                keys.append(("code", values["barcode"] + "|" + batch_key(values["batchNumber"])))
            earlier = next((first_seen[k] for k in keys if k in first_seen), None)
            if earlier is not None:
                check.error(
                    "batchNumber",
                    f"Same medicine and batch as row {earlier}. Fix one of them, or skip one",
                )
            else:
                for key in keys:
                    first_seen[key] = row["row_no"]

            # A batch the shop already holds.
            existing = shop_stock.find(values.get("barcode", ""), values["medicineName"], values["batchNumber"])
            if existing is not None:
                check.existing = existing.to_json()
                if existing.archived:
                    check.error(
                        "batchNumber",
                        "This batch is in your archived stock. Restore it in Inventory first, or skip this row",
                    )
                elif not row.get("add_to_existing"):
                    check.error(
                        "batchNumber",
                        f"Already in your stock ({existing.quantity} in hand). "
                        "Tick 'Add to existing batch' to add this quantity, or skip this row",
                    )
                elif existing.expiry_date and values.get("expiryDate") and not _same_month(
                    existing.expiry_date, _date(values["expiryDate"])
                ):
                    # Packs print expiry as a month, so the same month is the
                    # same expiry. A top-up keeps the batch's own date.
                    check.error(
                        "expiryDate",
                        f"Your stock has this batch expiring {existing.expiry_date.isoformat()}, "
                        f"but this row says {values['expiryDate']}",
                    )

        if skipped_by_owner or check.skip_reason is not None:
            status = "SKIPPED"
        elif check.errors:
            status = "ERROR"
        elif check.warnings:
            status = "WARNING"
        else:
            status = "READY"
        results.append((status, check))
    return results


def field_label(name: str) -> str:
    return FIELD_LABELS.get(name, name)
