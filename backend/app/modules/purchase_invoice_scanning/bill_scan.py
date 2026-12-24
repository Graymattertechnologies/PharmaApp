"""Turn a bill photo or PDF into a BillForm for staff to check.

The readers give their best values; this module keeps only what the bill
prints, marks everything uncertain, and remembers where each value sits on the
page. A value the reader had to work out is never passed off as printed.
"""

from __future__ import annotations

import asyncio
import re
from datetime import date
from pathlib import Path
from typing import Any, Awaitable, Callable, Optional

from pydantic import ValidationError

from app.common import ocr as shared_ocr
from app.modules.purchase_invoice_scanning.bill_checks import find_doubts
from app.modules.purchase_invoice_scanning.bill_form import BillForm, BillItem, PrintedTotals
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser
from app.modules.purchase_invoice_scanning.ocr_providers import run_ocr_pipeline
from app.modules.purchase_invoice_scanning.photo_check import check_not_cut_off, check_photo
from app.modules.purchase_invoice_scanning.printed_totals import (
    note_adjustment,
    read_pack,
    read_parties,
    read_printed_totals,
)
from app.modules.purchase_invoice_scanning.tally import check_bill, last_day

LoadProfile = Callable[[Optional[str], Optional[str]], Awaitable[dict[str, Any]]]

_UNSURE = "The scan was not sure of this value. Check it against the bill."
_LOW_SCORE = 0.8
# Doubts whose figures the tally checks itself, more exactly.
_CHECKED_BY_TALLY = {"line_total", "total_amount"}
_FIELD_NAMES = {"received_quantity": "quantity"}
_MONTHS = "JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC".split()


def _positive(value: Any) -> Optional[float]:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if number > 0 else None


def _keep_valid(model: type, values: dict[str, Any]) -> Any:
    """Build the model, dropping any misread value it refuses."""
    values = {key: value for key, value in values.items() if value is not None}
    while True:
        try:
            return model.model_validate(values)
        except ValidationError as exc:
            bad = {error["loc"][0] for error in exc.errors() if error["loc"]} & set(values)
            if not bad:
                raise
            for key in bad:
                values.pop(key)


def _item(row: dict[str, Any]) -> BillItem:
    name = str(row.get("product_name") or row.get("raw_medicine_name") or "").strip()
    quantity = None if row.get("_quantity_not_printed") else _positive(row.get("received_quantity"))
    amount = None if row.get("_amount_not_printed") else _positive(row.get("printed_amount") or row.get("line_total"))
    from_amount = bool(row.get("_rate_not_printed"))
    rate = _positive(row.get("purchase_rate"))
    if from_amount:
        rate = round(amount / quantity, 2) if amount and quantity else None
    gst = None if row.get("_gst_not_printed") else row.get("tax_percentage")
    pack = read_pack(row.get("pack"), name)
    return _keep_valid(
        BillItem,
        {
            "product_name": name[:160] or None,
            "bill_text": name[:255] or None,
            **pack,
            "hsn_code": row.get("hsn_code"),
            "manufacturer": row.get("manufacturer"),
            "batch_number": row.get("batch_number"),
            "expiry_date": row.get("expiry_date"),
            "quantity": quantity,
            "free_quantity": _positive(row.get("free_quantity")) or 0,
            "mrp": _positive(row.get("_mrp_read") or row.get("mrp")),
            "rate": rate,
            "rate_from_amount": from_amount,
            "discount_percent": row.get("discount_percent") or 0,
            "gst_percent": gst,
            "amount": amount,
        },
    )


def _total_fits(form: BillForm) -> bool:
    """True when the grand total check itself passes."""
    return form.printed.grand_total is not None and not any(
        flag["field"] in {"grand_total", "rounding"} for flag in check_bill(form)["flags"]
    )


def build_form(parsed: dict[str, Any], raw_text: str) -> tuple[BillForm, list[dict[str, Any]], list[str]]:
    """The form, what is uncertain on it, and notes on how it was read."""
    notes: list[str] = []
    doubts: list[dict[str, Any]] = []
    rows = parsed.get("items") or []
    items = [_item(row) for row in rows]

    def doubt(item: Optional[BillItem], field: str, message: str) -> None:
        doubts.append({"line_id": item.line_id if item else None, "field": field, "message": message})

    seen_totals = read_printed_totals(raw_text)
    ai_totals = parsed.get("printed") or {}
    printed = _keep_valid(PrintedTotals, {**seen_totals, **{k: v for k, v in ai_totals.items() if v is not None}})
    for field, value in ai_totals.items():
        other = seen_totals.get(field)
        if value is not None and other is not None and abs(float(value) - float(other)) > 0.005:
            doubt(None, field, _UNSURE)

    parties = read_parties(raw_text)
    form = _keep_valid(
        BillForm,
        {
            "supplier_name": parsed.get("supplier_name"),
            "supplier_gstin": parsed.get("supplier_gstin") or parties["supplier_gstin"],
            "supplier_licence": parsed.get("supplier_licence") or parties["supplier_licence"],
            "invoice_number": parsed.get("invoice_number"),
            "invoice_date": parsed.get("invoice_date"),
            "buyer_name": parsed.get("buyer_name") or parties["buyer_name"],
            "buyer_gstin": parsed.get("buyer_gstin") or parties["buyer_gstin"],
            "po_id": parsed.get("purchase_order_number") or parsed.get("po_number"),
        },
    )
    form.items, form.printed = items, printed

    for row, item in zip(rows, items):
        if row.get("_quantity_estimated"):
            doubt(item, "quantity", "The quantity was worked out from the amount. Check it against the bill.")
    for note in parsed.get("_review_notes") or []:
        field = _FIELD_NAMES.get(note["field"], note["field"])
        item = items[note["line"]] if note.get("line") is not None and note["line"] < len(items) else None
        if note["field"] in _CHECKED_BY_TALLY or (field == "mrp" and "lower" in note["message"]):
            continue
        if field == "quantity" and item is not None and item.quantity is None:
            continue  # reported as a missing value
        if field == "expiry_date" and item and item.expiry_date and last_day(item.expiry_date) < date.today():
            continue  # reported as expired
        doubt(item, field, note["message"])

    if any(item.rate_from_amount for item in items):
        notes.append("The bill has no rate column, so each rate is the amount divided by the quantity.")
    if parsed.get("_gst_from_total"):
        notes.append("GST % is not printed on each item. It was worked out from the GST at the bottom of the bill.")
    columns = parsed.get("_columns") or []
    # The parser keeps no discount column for headings such as "Dis%".
    has_column = "discount" in columns or re.search(r"(?i)\bdisc?(?:ount)?\b", parsed.get("_header_line") or "")
    if columns and not has_column and any(item.discount_percent for item in items):
        notes.append("The discount is printed only at the bottom, so the same % was used for every item.")

    # Figures the bill prints without saying how they apply: use the reading
    # that makes the printed total come out, and say so.
    if printed.adjustments is None and (amount := note_adjustment(raw_text)) and not _total_fits(form):
        for sign, note in (
            (1, "The CN/DN amount on the bill was added, because the printed total includes it."),
            (-1, "The CN/DN amount on the bill was taken off, because the printed total leaves it out."),
        ):
            form.printed.adjustments = sign * amount
            if _total_fits(form):
                notes.append(note)
                break
        else:
            form.printed.adjustments = None
            doubt(None, "adjustments", "The bill prints a CN/DN amount. Enter it as plus or minus.")
    if items and not _total_fits(form):
        form.prices_include_gst = True
        if not _total_fits(form):
            form.prices_include_gst = False
    elif items and any((printed.cgst, printed.igst, printed.gst)) and all(i.gst_percent is None for i in items):
        # The amounts alone make the total although GST is charged.
        form.prices_include_gst = True
    if form.prices_include_gst:
        notes.append("The prices on this bill already include GST.")
    return form, doubts, notes


# --- Where each value is printed ----------------------------------------------


def _squash(text: Any) -> str:
    return re.sub(r"[^A-Z0-9]", "", str(text or "").upper())


def _finder(field: str, value: Any) -> Optional[Callable[[str], bool]]:
    """A test telling whether a printed text shows this value."""
    if value is None or value == "":
        return None
    if field in {"expiry_date", "invoice_date"}:
        parts = str(value).split("-")
        year, month = parts[0], int(parts[1])
        name = _MONTHS[month - 1]
        day = rf"0?{int(parts[2])}\s?[-/. ]\s?" if len(parts) == 3 else ""
        pattern = re.compile(
            rf"(?i)(?<!\d){day}(?:0?{month}|{name}[A-Z]*)\s?[-/. ']\s?(?:20)?{year[2:]}(?!\d)|{year}-{month:02d}"
        )
        return lambda text: bool(pattern.search(text))
    if isinstance(value, (int, float)):
        number = abs(float(value))
        return lambda text: any(
            abs(float(token) - number) < 0.0001 for token in re.findall(r"\d+(?:\.\d+)?", text.replace(",", ""))
        )
    wanted = _squash(value)
    if len(wanted) < 2:
        return None
    return lambda text: wanted in _squash(text) or (len(_squash(text)) >= 6 and _squash(text) in wanted)


def _union(words: list[dict[str, Any]]) -> list[float]:
    boxes = [word["box"] for word in words]
    return [min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes)]


_ITEM_FIELDS = (
    "product_name", "pack", "hsn_code", "manufacturer", "batch_number", "expiry_date", "quantity",
    "free_quantity", "mrp", "rate", "discount_percent", "gst_percent", "amount",
)
_HEAD_FIELDS = ("supplier_name", "supplier_gstin", "supplier_licence", "invoice_number", "invoice_date", "buyer_name", "buyer_gstin")


def locate(form: BillForm, pages: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Places on the bill, keyed "line_id|field" ("|field" for the bill).

    "line_id|" is the whole row, for values that could not be found.
    """
    words = [
        {**word, "page": number, "tilt": page.get("tilt") or 0.0, "x": (word["box"][0] + word["box"][2]) / 2, "y": (word["box"][1] + word["box"][3]) / 2, "h": word["box"][3] - word["box"][1]}
        for number, page in enumerate(pages)
        for word in page["words"]
    ]
    places: dict[str, dict[str, Any]] = {}

    def put(key: str, found: list[dict[str, Any]]) -> None:
        places[key] = {
            "page": found[0]["page"],
            "box": _union(found),
            "score": min(word["score"] for word in found),
        }

    taken: set[int] = set()
    for item in form.items:
        anchor = None
        for field in ("batch_number", "product_name"):
            shows = _finder(field, getattr(item, field))
            anchor = next((w for w in words if shows and id(w) not in taken and shows(w["text"])), None)
            if anchor:
                break
        if anchor is None:
            continue
        taken.add(id(anchor))
        row = [
            w
            for w in words
            if w["page"] == anchor["page"]
            and abs(w["y"] - anchor["y"] - anchor["tilt"] * (w["x"] - anchor["x"])) <= 0.6 * max(anchor["h"], w["h"])
        ]
        put(f"{item.line_id}|", row)
        for field in _ITEM_FIELDS:
            shows = _finder(field, getattr(item, field))
            found = [w for w in row if shows and shows(w["text"])]
            if len(found) == 1:  # two equal figures on a row cannot be told apart
                put(f"{item.line_id}|{field}", found)

    for field in _HEAD_FIELDS:
        shows = _finder(field, getattr(form, field))
        found = next((w for w in words if shows and shows(w["text"])), None)
        if found:
            put(f"|{field}", [found])
    last = max((place["box"][3] + place["page"] for key, place in places.items() if not key.startswith("|")), default=0)
    below = [w for w in words if w["y"] + w["page"] >= last - 0.01]
    for field, value in form.printed.model_dump().items():
        shows = _finder(field, value) if value else None
        found = next((w for w in reversed(below) if shows and shows(w["text"])), None)
        if found:
            put(f"|{field}", [found])
    return places


def _digital_pages(path: Path) -> list[dict[str, Any]]:
    """Word places of a PDF that carries its own text."""
    import fitz

    pages = []
    with fitz.open(str(path)) as document:
        for sheet in document:
            width, height = sheet.rect.width or 1, sheet.rect.height or 1
            words = [
                {
                    "text": span["text"],
                    "score": 1.0,
                    "box": [
                        round(span["bbox"][0] / width, 4), round(span["bbox"][1] / height, 4),
                        round(span["bbox"][2] / width, 4), round(span["bbox"][3] / height, 4),
                    ],
                }
                for block in sheet.get_text("dict")["blocks"]
                for line in block.get("lines", [])
                for span in line["spans"]
                if span["text"].strip()
            ]
            pages.append({"words": words})
    return pages


async def scan_bill(path: Path, load_profile: LoadProfile) -> dict[str, Any]:
    """Read a stored bill. Raises RetakePhotoError when the photo is not usable."""
    from app.modules.purchase_invoice_scanning.ocr import _custom_extractor

    if _custom_extractor is None:
        await asyncio.to_thread(check_photo, path)
    with shared_ocr.collect_pages() as pages:
        parsed = await run_ocr_pipeline(path)
    if not pages and path.suffix.lower() == ".pdf" and _custom_extractor is None:
        pages = await asyncio.to_thread(_digital_pages, path)
    else:
        check_not_cut_off(pages)

    raw_text = str(parsed.get("_raw_text") or "")
    local = parsed.get("_provider_used") in {"tesseract", "fallback"} and "printed" not in parsed
    gstin = parsed.get("supplier_gstin") or read_parties(raw_text)["supplier_gstin"]
    profile = await load_profile(gstin, parsed.get("supplier_name"))
    if local and raw_text and not parsed.get("_header_detected") and profile.get("columns"):
        # The headings were unreadable, but this supplier's order is remembered.
        again = fallback_rule_based_parser(raw_text, profile["columns"])
        again["_review_notes"] = find_doubts(again, raw_text)
        if again.get("items") and len(again["_review_notes"]) <= len(parsed.get("_review_notes") or []):
            parsed = {**parsed, **again}

    form, doubts, notes = build_form(parsed, raw_text)
    places = locate(form, pages)
    if local:
        marked = {(d["line_id"], d["field"]) for d in doubts}
        for key, place in places.items():
            line_id, field = key.split("|")
            if field and place["score"] < _LOW_SCORE and (line_id or None, field) not in marked:
                doubts.append({"line_id": line_id or None, "field": field, "message": _UNSURE})
    return {
        "form": form.model_dump(mode="json"),
        "doubts": doubts,
        "notes": notes,
        "places": {key: {"page": p["page"], "box": p["box"]} for key, p in places.items()},
        "pages": [{"turned": page.get("turned") or 0} for page in pages],
        "reader": "gemini" if not local else "local",
        "columns": parsed.get("_columns") or [],
        "header_line": str(parsed.get("_header_line") or "")[:500],
    }
