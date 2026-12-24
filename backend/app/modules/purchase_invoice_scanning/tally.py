"""Count, value and re-add a supplier bill, and flag whatever does not match.

Ordinary decimal arithmetic on the values of a BillForm. Nothing here reads
images or calls an AI, and no difference is ever absorbed: it is either within
the shop's limits or it is a flag.
"""

from __future__ import annotations

import hashlib
from calendar import monthrange
from collections import Counter
from datetime import date, timedelta
from decimal import ROUND_HALF_UP, Decimal
from typing import Any, Optional

from app.modules.purchase_invoice_scanning.bill_form import BillForm, BillItem, CheckSettings

ZERO = Decimal("0.00")
HUNDRED = Decimal(100)
PAISA = Decimal("0.01")

# Flag codes, as in the client's specification.
UNCLEAR = "UNCLEAR_FIELD"
QUANTITY = "QUANTITY_MISMATCH"
MRP = "MRP_PROBLEM"
AMOUNT = "AMOUNT_MISMATCH"
GST_SPLIT = "GST_SPLIT_MISMATCH"
ROUNDING = "ROUNDING_OUT_OF_RANGE"
EXPIRY = "EXPIRY_PROBLEM"
DUPLICATE = "DUPLICATE_BILL"

ACTIONS = {
    UNCLEAR: "Check the bill image and type the value.",
    QUANTITY: "Recount, then report a shortage to the supplier.",
    MRP: "Check the pack and update the selling price.",
    AMOUNT: "Check for a misread digit, then ask the supplier.",
    GST_SPLIT: "Ask the supplier for a corrected bill.",
    ROUNDING: "Treat it as an amount mismatch.",
    EXPIRY: "Read it from the pack, accept or return.",
    DUPLICATE: "Open the earlier record.",
}


def dec(value: Any) -> Decimal:
    return ZERO if value is None else Decimal(str(value))


def money(value: Decimal) -> Decimal:
    return value.quantize(PAISA, ROUND_HALF_UP)


def nearest_rupee(value: Decimal) -> Decimal:
    return value.quantize(Decimal(1), ROUND_HALF_UP).quantize(PAISA)


def rupees(value: Decimal) -> str:
    """₹1,20,000.00 with a leading minus when negative."""
    whole, paise = f"{abs(money(value)):.2f}".split(".")
    head, tail = whole[:-3], whole[-3:]
    while head:
        tail, head = f"{head[-2:]},{tail}", head[:-2]
    return f"{'-' if value < 0 else ''}₹{tail}.{paise}"


def plain(value: Decimal) -> str:
    """12, 5.5: a quantity without needless zeros."""
    text = f"{value:f}"
    return text.rstrip("0").rstrip(".") if "." in text else text


def financial_year(day: date) -> int:
    """The year an Indian financial year (April to March) starts in."""
    return day.year if day.month >= 4 else day.year - 1


def valid_gstin(gstin: str) -> bool:
    """Check the shape and the check character of a GSTIN."""
    digits = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    if len(gstin) != 15 or not gstin[:2].isdigit() or any(c not in digits for c in gstin):
        return False
    total = 0
    for index, char in enumerate(gstin[:14]):
        product = digits.index(char) * (2 if index % 2 else 1)
        total += product // 36 + product % 36
    return digits[(36 - total % 36) % 36] == gstin[14]


def last_day(expiry: str) -> date:
    parts = [int(part) for part in expiry.split("-")]
    if len(parts) == 3:
        return date(*parts)
    return date(parts[0], parts[1], monthrange(parts[0], parts[1])[1])


class _Line:
    """One item with everything worked out from it, at full precision."""

    def __init__(self, item: BillItem, inclusive: bool) -> None:
        self.item = item
        per_box = dec(item.strips_per_box) if item.unit == "box" and item.strips_per_box else Decimal(1)
        quantity = dec(item.quantity)
        self.billed = quantity * per_box
        self.received = (quantity + dec(item.free_quantity)) * per_box
        self.tablets = self.received * dec(item.pack_size) if item.unit != "unit" and item.pack_size else None
        self.from_amount = item.rate_from_amount and item.amount is not None and quantity > 0
        self.gross = dec(item.amount) if self.from_amount else quantity * dec(item.rate)
        self.discount = self.gross * dec(item.discount_percent) / HUNDRED
        self.net = self.gross - self.discount
        self.gst_rate = dec(item.gst_percent)
        if inclusive:
            self.taxable = self.net / (1 + self.gst_rate / HUNDRED)
            self.cost = self.net
        else:
            self.taxable = self.net
            self.cost = self.net * (1 + self.gst_rate / HUNDRED)
        self.mrp_value = self.received * dec(item.mrp)
        self.unit_cost = self.cost / self.received if self.received > 0 else None

    @property
    def unit_name(self) -> str:
        return "unit" if self.item.unit == "unit" else "strip"

    def amount_on(self, basis: str) -> Decimal:
        return money({"gross": self.gross, "net": self.net, "with_gst": self.cost}[basis])


def amount_basis(lines: list[_Line], tolerance: Decimal, saved: Optional[str]) -> str:
    """What this supplier prints in the amount column.

    Suppliers print quantity x rate, or that less discount, or with GST added.
    The column means the same on every row, so the reading that fits the most
    rows wins; the remembered one, then quantity x rate, breaks a tie.
    """
    votes: Counter[str] = Counter()
    for line in lines:
        if line.item.amount is None or line.from_amount or line.gross <= 0:
            continue
        for basis in ("gross", "net", "with_gst"):
            if abs(line.amount_on(basis) - dec(line.item.amount)) <= tolerance:
                votes[basis] += 1
    order = [b for b in (saved, "gross", "net", "with_gst") if b in ("gross", "net", "with_gst")]
    return max(order, key=lambda basis: (votes[basis], -order.index(basis)))


def check_bill(
    bill: BillForm,
    *,
    settings: Optional[CheckSettings] = None,
    profile: Optional[dict[str, Any]] = None,
    doubts: Optional[list[dict[str, Any]]] = None,
    last_mrps: Optional[dict[str, Any]] = None,
    duplicate: Optional[dict[str, Any]] = None,
    today: Optional[date] = None,
) -> dict[str, Any]:
    """Run every check. Amounts come back as two-decimal strings.

    ``doubts`` are values the scan was unsure of that staff have not changed,
    ``last_mrps`` maps line_id to the MRP of the previous purchase, and
    ``duplicate`` is the saved bill with the same supplier, number and year.
    """
    settings = settings or CheckSettings()
    profile = profile or {}
    today = today or date.today()
    line_limit, total_limit = dec(settings.line_tolerance), dec(settings.total_tolerance)
    printed = bill.printed
    inclusive = bill.prices_include_gst
    lines = [_Line(item, inclusive) for item in bill.items]
    flags: list[dict[str, Any]] = []

    def flag(code: str, field: str, message: str, line: Optional[_Line] = None, can_accept: bool = True) -> None:
        line_id = line.item.line_id if line else None
        # A changed figure changes the key, so an old acceptance no longer counts.
        key = hashlib.sha256(f"{code}|{line_id}|{field}|{message}".encode()).hexdigest()[:16]
        if any(existing["key"] == key for existing in flags):
            return
        flags.append(
            {
                "key": key,
                "code": code,
                "line_id": line_id,
                "line": lines.index(line) if line else None,
                "field": field,
                "message": message,
                "action": ACTIONS[code],
                "can_accept": can_accept and code != DUPLICATE,
            }
        )

    # --- Fields that must be readable -------------------------------------
    if duplicate:
        flag(DUPLICATE, "invoice_number", "This supplier's bill with the same number is already saved for this financial year.")
    for field, value, message in (
        ("supplier_name", bill.supplier_name, "The supplier name could not be read."),
        ("invoice_number", bill.invoice_number, "The invoice number could not be read."),
        ("invoice_date", bill.invoice_date, "The invoice date could not be read."),
    ):
        if not value:
            flag(UNCLEAR, field, message, can_accept=False)
    if not bill.supplier_gstin:
        flag(UNCLEAR, "supplier_gstin", "The supplier GSTIN could not be read.")
    elif not valid_gstin(bill.supplier_gstin):
        flag(UNCLEAR, "supplier_gstin", "The supplier GSTIN is not a valid number. A character may be misread.")
    if printed.grand_total is None:
        flag(UNCLEAR, "grand_total", "The grand total could not be read.")
    if not lines:
        flag(UNCLEAR, "items", "No medicines could be read.", can_accept=False)

    gst_printed = any(value for value in (printed.cgst, printed.sgst, printed.igst, printed.gst))
    for line in lines:
        item = line.item
        if not item.product_name:
            flag(UNCLEAR, "product_name", "The medicine name could not be read.", line, can_accept=False)
        if not item.batch_number:
            flag(UNCLEAR, "batch_number", "The batch number could not be read.", line)
        # Goods sent wholly free may leave the billed quantity blank.
        if not line.billed and (not dec(item.free_quantity) or (item.quantity is None and item.amount)):
            flag(UNCLEAR, "quantity", "The quantity could not be read.", line)
        if item.unit != "unit" and not item.pack_size:
            flag(UNCLEAR, "pack_size", "The pack size (tablets in a strip) could not be read.", line)
        if item.unit == "box" and not item.strips_per_box:
            flag(UNCLEAR, "strips_per_box", "Enter how many strips are in one box.", line)
        if not item.mrp:
            flag(UNCLEAR, "mrp", "The MRP could not be read.", line)
        if item.rate is None and not line.from_amount:
            flag(UNCLEAR, "rate", "The rate could not be read.", line)
        if item.amount is None:
            flag(UNCLEAR, "amount", "The item amount could not be read.", line)
        if item.gst_percent is None and gst_printed:
            flag(UNCLEAR, "gst_percent", "The GST % could not be read.", line)
    by_id = {line.item.line_id: line for line in lines}
    for doubt in doubts or []:
        line = by_id.get(doubt.get("line_id") or "")
        if doubt.get("line_id") and line is None:
            continue  # that row was removed
        flag(UNCLEAR, doubt["field"], doubt["message"], line)

    # --- Strips and MRP ---------------------------------------------------
    for line in lines:
        item = line.item
        if line.received != line.received.to_integral_value():
            flag(QUANTITY, "quantity", f"Billed and free add up to {plain(line.received)}, which is not a whole pack.", line)
        if item.count is not None and item.count != line.received:
            gap = abs(item.count - line.received)
            word = "Short" if item.count < line.received else "Extra"
            text = f"{word} by {plain(gap)} {line.unit_name}{'' if gap == 1 else 's'}"
            if line.tablets is not None:
                text += f" ({plain(gap * dec(item.pack_size))} tablets)"
            flag(QUANTITY, "count", text + ".", line)
        if item.mrp and line.unit_cost is not None and money(line.unit_cost) > dec(item.mrp):
            flag(MRP, "mrp", f"Cost per {line.unit_name} {rupees(line.unit_cost)} is above MRP {rupees(dec(item.mrp))}.", line)
        before = (last_mrps or {}).get(item.line_id)
        if item.mrp and before and money(dec(before)) != money(dec(item.mrp)):
            flag(MRP, "mrp", f"MRP changed from {rupees(dec(before))} to {rupees(dec(item.mrp))} since the last purchase.", line)
        if not item.expiry_date:
            flag(EXPIRY, "expiry_date", "The expiry date is missing.", line)
        else:
            ends = last_day(item.expiry_date)
            if ends < today:
                # Expired stock never goes on the shelf, whatever the reason.
                flag(
                    EXPIRY, "expiry_date",
                    "This medicine has expired. Set the count to 0 and return it to the supplier.",
                    line, can_accept=item.count == 0,
                )
            elif ends <= today + timedelta(days=settings.near_expiry_days):
                flag(EXPIRY, "expiry_date", f"This medicine expires soon, on {ends:%d/%m/%Y}.", line)

    billed = sum((line.billed for line in lines), ZERO)
    received = sum((line.received for line in lines), ZERO)
    quantity_basis = profile.get("quantity_basis")
    if printed.total_quantity is not None:
        shown = dec(printed.total_quantity)
        fits = [name for name, value in (("received", received), ("billed", billed)) if value == shown]
        if len(fits) == 1 and quantity_basis not in ("received", "billed"):
            quantity_basis = fits[0]
        if not fits or (quantity_basis in ("received", "billed") and quantity_basis not in fits):
            expected = billed if quantity_basis == "billed" else received
            flag(QUANTITY, "total_quantity", f"The bill prints a total quantity of {plain(shown)}, but the items add up to {plain(expected)}.")
    if printed.total_products is not None and printed.total_products != len(lines):
        flag(QUANTITY, "total_products", f"The bill prints {printed.total_products} products, but {len(lines)} were read.")

    # --- Item amounts -----------------------------------------------------
    basis = amount_basis(lines, line_limit, profile.get("amount_basis"))
    for line in lines:
        if line.item.amount is None or line.from_amount or line.item.rate is None or not line.item.quantity:
            continue
        expected = line.amount_on(basis)
        if abs(expected - dec(line.item.amount)) > line_limit:
            flag(AMOUNT, "amount", f"The bill prints {rupees(dec(line.item.amount))}, but {rupees(expected)} is expected.", line)

    # --- Totals: each rounded figure feeds the next step ------------------
    subtotal = money(sum((line.gross for line in lines), ZERO))
    discount = money(sum((line.discount for line in lines), ZERO))
    groups: list[dict[str, Decimal]] = []
    for rate in sorted({line.gst_rate for line in lines}):
        value = money(sum((line.taxable for line in lines if line.gst_rate == rate), ZERO))
        groups.append({"rate": rate, "taxable": value, "gst": money(value * rate / HUNDRED)})
    gst = sum((group["gst"] for group in groups), ZERO)
    after_discount = subtotal - discount
    taxable = after_discount - gst if inclusive else after_discount
    adjustments = money(dec(printed.adjustments))
    before_rounding = after_discount + adjustments + (ZERO if inclusive else gst)
    grand_total = nearest_rupee(before_rounding)
    rounding = grand_total - before_rounding

    supplier_state = (bill.supplier_gstin or "")[:2]
    buyer_state = (bill.buyer_gstin or "")[:2]
    if supplier_state.isdigit() and buyer_state.isdigit():
        other_state = supplier_state != buyer_state
    else:
        other_state = bool(printed.igst) and not printed.cgst and not printed.sgst
    cgst = ZERO if other_state else money(gst / 2)
    sgst = ZERO if other_state else gst - cgst
    igst = gst if other_state else ZERO

    def differs(shown: Optional[float], expected: Decimal) -> bool:
        return shown is not None and abs(dec(shown) - expected) > total_limit

    def total_flag(field: str, name: str, shown: Optional[float], expected: Decimal) -> None:
        if differs(shown, expected):
            gap = abs(dec(shown) - expected)
            flag(AMOUNT, field, f"{name}: the bill prints {rupees(dec(shown))}, but {rupees(expected)} is expected. The difference is {rupees(gap)}.")

    if lines:
        # Some suppliers print the subtotal after taking the discount off.
        if differs(printed.subtotal, taxable) and differs(printed.subtotal, after_discount):
            total_flag("subtotal", "Subtotal", printed.subtotal, subtotal)
        total_flag("discount", "Discount", printed.discount, discount)
        # Without every GST % the tax cannot be checked; that is flagged above.
        rates_known = not gst_printed or all(line.item.gst_percent is not None for line in lines)
        if rates_known:
            total_flag("taxable", "Taxable value", printed.taxable, taxable)
            total_flag("gst", "GST", printed.gst, gst)

        if rates_known and (printed.cgst is not None or printed.sgst is not None or printed.igst is not None):
            halves = dec(printed.cgst) + dec(printed.sgst)
            if other_state:
                if halves:
                    flag(GST_SPLIT, "cgst", "The supplier is in another state, so the bill should charge IGST, not CGST and SGST.")
                elif differs(printed.igst, igst):
                    flag(GST_SPLIT, "igst", f"IGST is {rupees(dec(printed.igst))} against {rupees(igst)}.")
            elif printed.igst:
                flag(GST_SPLIT, "igst", "The supplier is in the same state, so the bill should charge CGST and SGST, not IGST.")
            elif abs(halves - gst) > total_limit:
                flag(GST_SPLIT, "cgst", f"CGST and SGST add up to {rupees(halves)} against {rupees(gst)}.")
            elif differs(printed.cgst, dec(printed.sgst)):
                flag(GST_SPLIT, "cgst", f"CGST {rupees(dec(printed.cgst))} and SGST {rupees(dec(printed.sgst))} should be equal.")

        low, high = dec(settings.rounding_min), dec(settings.rounding_max)
        out_of_range = printed.rounding is not None and not low <= dec(printed.rounding) <= high
        if out_of_range:
            flag(ROUNDING, "rounding", f"The bill rounds by {rupees(dec(printed.rounding))}, which is more than normal rounding.")
        if printed.grand_total is not None:
            shown = dec(printed.grand_total)
            # A supplier may also leave the total unrounded.
            unrounded = not differs(printed.grand_total, before_rounding)
            if differs(printed.grand_total, grand_total) and not unrounded:
                implied = shown - before_rounding
                if printed.rounding is None and abs(implied) < 1:
                    flag(ROUNDING, "grand_total", f"The grand total is {rupees(abs(implied))} away from the total before rounding, which is more than normal rounding.")
                elif not out_of_range or abs(shown - before_rounding - dec(printed.rounding)) > total_limit:
                    total_flag("grand_total", "Grand total", printed.grand_total, grand_total)
            elif unrounded and shown != grand_total:
                grand_total, rounding = shown, shown - before_rounding
        if printed.rounding is not None and not out_of_range:
            # Many bills print the rounding without its sign.
            if abs(abs(dec(printed.rounding)) - abs(rounding)) > total_limit:
                total_flag("rounding", "Rounding off", printed.rounding, rounding)

    missing = [line.item.line_id for line in lines if line.item.count is None]
    return {
        "result": "MATCHED" if not flags and not missing else "NEEDS_REVIEW",
        "flags": flags,
        "missing_counts": missing,
        "duplicate_id": (duplicate or {}).get("id"),
        "amount_basis": basis,
        "quantity_basis": quantity_basis,
        "items": [
            {
                "line_id": line.item.line_id,
                "unit": line.unit_name,
                "received": plain(line.received),
                "tablets": None if line.tablets is None else plain(line.tablets),
                "difference": None if line.item.count is None else plain(line.item.count - line.received),
                "mrp_value": str(money(line.mrp_value)),
                "rate_value": str(money(line.gross)),
                "cost": str(money(line.cost)),
                "unit_cost": None if line.unit_cost is None else str(money(line.unit_cost)),
                "expected_amount": str(line.amount_on(basis)),
            }
            for line in lines
        ],
        "totals": {
            "products": len(lines),
            "billed_quantity": plain(billed),
            "received_quantity": plain(received),
            "mrp_value": str(money(sum((line.mrp_value for line in lines), ZERO))),
            "subtotal": str(subtotal),
            "discount": str(discount),
            "taxable": str(taxable),
            "gst": str(gst),
            "gst_groups": [{"rate": plain(g["rate"]), "taxable": str(g["taxable"]), "gst": str(g["gst"])} for g in groups],
            "cgst": str(cgst),
            "sgst": str(sgst),
            "igst": str(igst),
            "other_state": other_state,
            "adjustments": str(adjustments),
            "before_rounding": str(before_rounding),
            "rounding": str(rounding),
            "grand_total": str(grand_total),
        },
    }
