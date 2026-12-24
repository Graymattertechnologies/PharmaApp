"""Arithmetic checks on a scanned supplier bill.

A reading can look complete and still have its values in the wrong boxes (a
tax code as the quantity, the manufacturing date as the expiry). These checks
use the bill's own figures to find that out. A bill with any doubt is offered
to the next reader (Gemini, when a key is set), and whatever is still in doubt
is pointed out on the review screen.

Each doubt is ``{"line": index or None, "field": name, "message": text}``.
Messages are fixed sentences so the app can translate them.
"""

from __future__ import annotations

import re
from datetime import date
from typing import Any, Optional

_EXPIRY_TOKEN = re.compile(r"(?<![\d/.\-])(?:0\d|1[0-2])\s?/\s?\d{2}(?![\d/])")
_DECIMAL = re.compile(r"\d+\.\d{1,2}(?!\d)")
_ITEM_COUNT = re.compile(r"(?i)\btotal\s+(?:products|items)\s*[:=]\s*(\d{1,3})\b(?!\.\d)")
_FIGURES_IN_NAME = re.compile(r"(?<!\d)\d{6,}(?!\d)|\d+\.\d+\s+\d+\.\d+")
_MAX_QUANTITY = 100_000


def _number(value: Any) -> Optional[float]:
    try:
        return None if value is None or value == "" else float(value)
    except (TypeError, ValueError):
        return None


def _quantity(item: dict[str, Any]) -> float:
    value = _number(item.get("received_quantity"))
    return (value if value is not None else _number(item.get("quantity"))) or 0.0


def _rate(item: dict[str, Any]) -> float:
    value = _number(item.get("purchase_rate"))
    return (value if value is not None else _number(item.get("unit_cost_price"))) or 0.0


def _tax(item: dict[str, Any]) -> float:
    value = _number(item.get("tax_percentage"))
    return (value if value is not None else _number(item.get("tax_rate"))) or 0.0


def _month(value: Any) -> Optional[tuple[int, int]]:
    match = re.match(r"\s*(\d{4})-(\d{1,2})", str(value or ""))
    return (int(match.group(1)), int(match.group(2))) if match else None


def _amount_with_tax(item: dict[str, Any]) -> Optional[float]:
    """What the line costs with GST, or None when its figures do not add up."""
    gross = _quantity(item) * _rate(item)
    amount = _number(item.get("line_total")) or 0.0
    if gross <= 0 or amount <= 0:
        return None
    net = gross * (1 - (_number(item.get("discount_percent")) or 0.0) / 100)
    tax = 1 + _tax(item) / 100
    allowed = max(1.0, amount * 0.02)
    # A bill prints the line before or after discount, with or without GST.
    readings = [(net, net * tax), (net * tax, net * tax), (gross, net * tax), (gross * tax, net * tax)]
    printed, with_tax = min(readings, key=lambda pair: abs(pair[0] - amount))
    return with_tax if abs(printed - amount) <= allowed else None


def _expected_rows(raw_text: str) -> int:
    """How many medicine rows the text shows, going by its expiry dates."""
    return sum(
        len(_EXPIRY_TOKEN.findall(line))
        for line in raw_text.splitlines()
        if len(_DECIMAL.findall(line)) >= 3
    )


def find_doubts(data: dict[str, Any], raw_text: str = "") -> list[dict[str, Any]]:
    """Return everything on this reading that does not add up."""
    doubts: list[dict[str, Any]] = []

    def doubt(line: Optional[int], field: str, message: str) -> None:
        doubts.append({"line": line, "field": field, "message": message})

    items = data.get("items") or []
    bought = _month(data.get("invoice_date"))
    line_sum = printed_sum = 0.0
    all_add_up = bool(items)
    for index, item in enumerate(items):
        name = str(item.get("product_name") or item.get("raw_medicine_name") or "")
        if _FIGURES_IN_NAME.search(name):
            doubt(index, "product_name", "Other figures are mixed into the medicine name.")

        quantity, rate = _quantity(item), _rate(item)
        if quantity <= 0 or quantity >= _MAX_QUANTITY:
            doubt(index, "received_quantity", "The quantity does not look right.")
            all_add_up = False
        else:
            with_tax = _amount_with_tax(item)
            if with_tax is None:
                doubt(index, "line_total", "Quantity × rate does not match the line total.")
                all_add_up = False
            else:
                line_sum += with_tax
                printed_sum += _number(item.get("line_total")) or 0.0

        mrp = _number(item.get("mrp"))
        if mrp and rate and mrp < rate * 0.95:
            doubt(index, "mrp", "The MRP is lower than the purchase rate.")
        expiry = _month(item.get("expiry_date"))
        if expiry and expiry <= (bought or (date.today().year, date.today().month)):
            doubt(index, "expiry_date", "The expiry date is not after the bill date.")

    total = _number(data.get("total_amount"))
    # Shop bills print amounts that already include GST, without saying so.
    if all_add_up and total and min(abs(total - line_sum), abs(total - printed_sum)) > max(2.0, line_sum * 0.03):
        doubt(None, "total_amount", "The medicines do not add up to the bill total.")

    printed_count = _ITEM_COUNT.search(raw_text)
    rows = _expected_rows(raw_text)
    if (printed_count and int(printed_count.group(1)) > len(items)) or (
        # Bills that print both manufacturing and expiry dates show two per row.
        rows > len(items) and rows != 2 * len(items)
    ):
        doubt(None, "items", "The bill seems to have more medicines than were read.")
    return doubts


def find_unseen_values(data: dict[str, Any], raw_text: str) -> list[dict[str, Any]]:
    """Point out AI values that the plain text reading of the photo lacks.

    An AI reader can return a believable value that is not on the bill. Batch
    numbers and MRPs are printed exactly, so they can be looked up in the text.
    """
    seen = re.sub(r"[^A-Z0-9]", "", raw_text.upper())
    if len(seen) < 40:
        return []
    figures = {float(m) for m in re.findall(r"\d+(?:\.\d+)?", raw_text.replace(",", ""))}
    notes: list[dict[str, Any]] = []
    for index, item in enumerate(data.get("items") or []):
        batch = re.sub(r"[^A-Z0-9]", "", str(item.get("batch_number") or "").upper())
        if batch and batch not in seen:
            notes.append({"line": index, "field": "batch_number", "message": "Check the batch number against the bill."})
        mrp = _number(item.get("mrp"))
        if mrp and mrp not in figures:
            notes.append({"line": index, "field": "mrp", "message": "Check the MRP against the bill."})
    return notes
