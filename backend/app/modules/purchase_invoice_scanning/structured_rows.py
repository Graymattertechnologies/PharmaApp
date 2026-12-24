"""Read item rows of a columnar distributor invoice from OCR text.

Indian pharma distributor bills (Marg and similar software) print one line per
item, e.g.::

    HSN LOC MFG EXP. M.R.P. PACK PRODUCT DESCRIPTION BATCH QTY FREE RATE GST NET AMT
    30049091 D JENP/07/27 96.60 60ML PIRITEXYL LS JUNIOR EXPEC PLJ012601 5 73.60 5% 374.80

Phone photos add noise: pen tick-marks before the quantity are read as
"r", "<" or "C", "5%" comes back as "58", and pack text sticks to the MRP
("113.4310S"). The quantity is the easiest field to misread, so every row is
checked with arithmetic: qty x rate, plus GST, less the bill's discount, has to
give the row's amount. When the read quantity fails that check it is worked out
from the amount instead.
"""

from __future__ import annotations

import re
from statistics import median
from typing import Any, Optional

GST_RATES = (0, 5, 12, 18, 28)

_EXPIRY = re.compile(r"(?<!\d)(0?[1-9]|1[0-2])\s*[/-]\s*(\d{4}|\d{2})(?!\d)")
_MONEY = re.compile(r"\d+\.\d{1,2}")
_HSN = re.compile(r"^\d{4,8}$")
_PACK = re.compile(
    r"^(?:\d{1,4}|[A-Z0-9]{1,3})?(?:S|ML|TAB|TABS|CAP|CAPS|GM|G|KG|KIT|PCS|NOS|OS|VIAL|AMP|STRIP|LTR|L)$",
    re.IGNORECASE,
)
# Pen ticks and brackets that OCR glues to the front of a small number
# ("r1", "<2", "C1"). Only short numbers are cleaned this way, so a batch code
# such as "GT09096" is never mistaken for a quantity.
_NUMBER_NOISE = re.compile(r"^[<>(\[|'\"~✓/rcCvVJj]{1,2}(?=\d)")


def _clean_number(token: str) -> Optional[str]:
    token = token.rstrip("%").rstrip(",")
    if re.fullmatch(r"\d+(?:\.\d+)?", token):
        return token
    cleaned = _NUMBER_NOISE.sub("", token)
    if cleaned != token and re.fullmatch(r"\d{1,4}", cleaned):
        return cleaned
    return None


def _gst(token: str) -> Optional[float]:
    """Read a GST rate, allowing for "%" being read as an extra digit (5% -> 58)."""
    digits = re.sub(r"\D", "", token)
    if not digits:
        return None
    if int(digits) in GST_RATES:
        return float(int(digits))
    if len(digits) >= 2 and int(digits[:-1]) in GST_RATES:
        return float(int(digits[:-1]))
    return None


def _expiry(text: str) -> Optional[str]:
    match = _EXPIRY.search(text)
    if not match:
        return None
    month, year = match.groups()
    year = f"20{year}" if len(year) == 2 else year
    return f"{year}-{int(month):02d}"


def _is_batch(token: str) -> bool:
    return (
        len(token) >= 4
        and bool(re.search(r"\d", token))
        and bool(re.fullmatch(r"[A-Za-z0-9/\-]+", token))
        and not _EXPIRY.fullmatch(token)
    )


def clean_batch(batch: Any) -> Optional[str]:
    """Drop separators around a batch number: "CS7781/" from "CS7781/11-27"."""
    return re.sub(r"^[^A-Za-z0-9]+|[^A-Za-z0-9]+$", "", str(batch or "")) or None


COMPANY_COLUMN = re.compile(
    r"(?i)\b(?:company(?:\s+name)?|manufacturer|mfg\.?|mfr\.?|make|brand)\s+(?:hsn\S*\s+(?:code\s+)?)?(?:batch|b\.?\s*no|lot)"
)
_NAME_PART = re.compile(r"(?i)[\d()]|^(?:ml|mg|mcg|gm|g|iu|w/w)$")


def name_without_company(name: str, has_company_column: bool) -> str:
    """Take the maker's name off the end of a medicine name.

    Bills with a company column between the name and the batch come out of OCR
    as "Dolo 650 Micro Labs". The company is what follows the last strength,
    pack or form word. "Generic" is never part of a medicine's name.
    """
    from app.modules.inventory.service import _FORM_WORDS
    from app.modules.purchase_invoice_scanning.catalogue_match import _VARIANT_WORDS

    words = name.split()
    if has_company_column:
        keep = 0
        for index, word in enumerate(words):
            plain = word.upper().strip(".,()")
            if _NAME_PART.search(word) or plain in _FORM_WORDS or plain in _VARIANT_WORDS:
                keep = index + 1
        if keep >= 2:
            words = words[:keep]
    while len(words) > 1 and words[-1].lower().strip(".,()-") == "generic":
        words.pop()
    return " ".join(words)


def _parse_row(line: str, tail_cols: list[str]) -> Optional[dict[str, Any]]:
    tokens = line.split()
    if len(tokens) < 6:
        return None

    # 1. Numbers at the end of the row: qty, free, rate, GST, amount ...
    tail: list[str] = []
    tail_expiry: Optional[str] = None
    index = len(tokens)
    while index > 0:
        token = tokens[index - 1]
        if _EXPIRY.fullmatch(token):
            # Layouts that print expiry after the batch: "BATCH 07/27 QTY ...".
            tail_expiry = _expiry(token)
            index -= 1
            continue
        if _clean_number(token) is None:
            break
        tail.insert(0, token)
        index -= 1
    if len(tail) < 3 or index == 0:
        return None

    # 2. The batch sits just before those numbers.
    batch = tokens[index - 1]
    if not _is_batch(batch):
        return None
    head = tokens[: index - 1]

    # 3. Before the product: HSN, maker, expiry, MRP and pack.
    hsn = head[0] if head and _HSN.match(head[0]) else None
    head_text = " ".join(head)
    expiry = _expiry(head_text)
    if not expiry and not tail_expiry and not hsn:
        # Item rows carry an expiry or an HSN code; footer lines (bank details,
        # tax summaries) do not.
        return None
    mrp: Optional[float] = None
    pack: Optional[str] = None
    name_start = 1 if hsn else 0
    if expiry:
        exp_end = _EXPIRY.search(head_text).end()  # type: ignore[union-attr]
        consumed = 0
        for position, token in enumerate(head):
            consumed += len(token) + 1
            if consumed > exp_end:
                rest = head[position + 1 :]
                money_at = next(
                    (i for i, tok in enumerate(rest) if _MONEY.search(tok)), None
                )
                if money_at is None:
                    name_start = position + 1
                    break
                money_token = rest[money_at]
                money = _MONEY.search(money_token)
                mrp = float(money.group(0))  # type: ignore[union-attr]
                name_start = position + 1 + money_at + 1
                glued_pack = money_token[money.end() :]  # type: ignore[union-attr]
                pack = glued_pack or None
                if not glued_pack and name_start < len(head) - 1 and _PACK.match(head[name_start]):
                    pack = head[name_start]
                    name_start += 1
                break
    name_tokens = head[name_start:]
    if not expiry and name_tokens and _PACK.match(name_tokens[-1]) and len(name_tokens) > 1:
        pack = name_tokens[-1]
        name_tokens = name_tokens[:-1]
    name = " ".join(name_tokens).strip(" -|")
    if len(re.sub(r"[^A-Za-z]", "", name)) < 3:
        return None

    # 4. Read the numbers from the right, in the order the header prints them
    # (e.g. QTY FREE RATE GST NET AMT). Quantity and free are read last: they
    # are left-most and the most likely to carry pen marks.
    numbers = list(tail)
    values: dict[str, float] = {}
    for column in reversed(tail_cols):
        if column in ("quantity", "free_quantity"):
            continue
        if not numbers:
            break
        token = numbers[-1]
        if column == "tax":
            gst = _gst(token)
            if gst is None:
                continue  # GST column left blank on this row
            values["tax"] = gst
        else:
            values[column] = float(_clean_number(token) or 0)
        numbers.pop()
    quantities = [float(_clean_number(tok) or 0) for tok in numbers]
    qty = quantities[0] if quantities else 0.0
    free = quantities[1] if len(quantities) > 1 and "free_quantity" in tail_cols else 0.0
    amount = values.get("line_total", 0.0)
    rate = values.get("purchase_rate", 0.0)
    mrp = values.get("mrp", mrp)
    gst = values.get("tax")
    if amount <= 0 or rate <= 0:
        return None

    return {
        "product_name": name,
        "raw_medicine_name": name,
        "hsn_code": hsn,
        "batch_number": batch,
        "expiry_date": expiry or tail_expiry,
        "received_quantity": qty,
        "free_quantity": free,
        "base_unit": "units",
        "mrp": mrp,
        "purchase_rate": rate,
        "discount_percent": 0.0,
        "tax_percentage": gst if gst is not None else 0.0,
        "line_total": amount,
        "pack": pack,
        "_gst_not_printed": gst is None,
    }


def _factor(item: dict[str, Any]) -> Optional[float]:
    qty, rate = item["received_quantity"], item["purchase_rate"]
    if qty <= 0 or rate <= 0:
        return None
    return item["line_total"] / (qty * rate)


def _plausible(factor: Optional[float]) -> bool:
    # GST adds up to 28%; trade discounts rarely take off more than 30%.
    return factor is not None and 0.7 <= factor <= 1.35


_TAIL_COLUMNS = {"quantity", "free_quantity", "mrp", "purchase_rate", "tax", "line_total"}


def parse_structured_rows(lines: list[str], columns: list[str]) -> list[dict[str, Any]]:
    """Return item rows when the header and at least two rows fit this layout.

    `columns` is the header's column order. The reader only takes over when the
    numbers after the batch are a known run ending in the amount (for example
    QTY FREE RATE GST AMOUNT), and every row it returns adds up.
    """
    if "batch" not in columns:
        return []
    tail_cols = [c for c in columns[columns.index("batch") + 1 :] if c != "expiry"]
    if (
        not tail_cols
        or tail_cols[-1] != "line_total"
        or "purchase_rate" not in tail_cols
        or "quantity" not in tail_cols
        or any(c not in _TAIL_COLUMNS for c in tail_cols)
    ):
        return []
    items = [row for row in (_parse_row(line, tail_cols) for line in lines) if row]
    if len(items) < 2:
        return []

    good = [f for f in (_factor(item) for item in items) if _plausible(f)]
    typical = median(good) if good else None

    for item in items:
        factor = _factor(item)
        if not _plausible(factor) and typical:
            # The quantity was misread: work it out from the amount.
            estimate = item["line_total"] / (item["purchase_rate"] * typical)
            if round(estimate) >= 1 and abs(estimate - round(estimate)) <= 0.08:
                item["received_quantity"] = float(round(estimate))
                item["free_quantity"] = 0.0
                item["_quantity_estimated"] = True
                factor = _factor(item)
        gst = item["tax_percentage"] or 0.0
        if factor and _plausible(factor):
            discount = round((1 - factor / (1 + gst / 100)) * 100, 1)
            if 0.5 <= discount <= 30:
                item["discount_percent"] = discount
    if not all(_plausible(_factor(item)) for item in items):
        # Some row does not add up, so this layout guess is wrong; let the
        # general parser handle the bill instead.
        return []
    return items


_SUPPLIER_WORDS = {
    "pharma", "pharmaceuticals", "distributor", "distributors", "medical", "medicals",
    "drug", "drugs", "enterprises", "agency", "agencies", "laboratories", "labs",
    "ltd", "pvt", "private", "limited", "traders", "healthcare", "surgicals",
    "medico", "chemists", "druggists", "lifesciences", "&", "co", "co.",
}


def supplier_from_first_line(line: str) -> Optional[str]:
    """Cut the seller's name off a first line that also holds the buyer's name.

    Bills print "SELLER AGENCIES   BUYER MEDICAL ... TAX INVOICE" across the top,
    which OCR returns as a single line. The seller's name ends at its run of
    trade words ("AGENCIES", "PHARMA DISTRIBUTORS PVT LTD").
    """
    text = re.sub(r"(?i)\b(tax invoice|retail invoice|bill of supply|cash memo|invoice)\b", " ", line)
    words = text.split()
    for index, word in enumerate(words):
        if word.lower().strip(".,") in _SUPPLIER_WORDS and index > 0:
            end = index
            while end + 1 < len(words) and words[end + 1].lower().strip(".,") in _SUPPLIER_WORDS:
                end += 1
            # Walk back over the name itself, stopping at copy labels such as
            # "Customer Copy GST" printed before it.
            start = index
            while start > 0 and words[start - 1].lower().strip(".,:") not in _NOT_SUPPLIER_WORDS:
                start -= 1
            return " ".join(words[start : end + 1]).strip(" ,.-") or None
    return None


_NOT_SUPPLIER_WORDS = {
    "copy", "customer", "lomer", "gst", "tax", "original", "duplicate", "triplicate",
    "recipient", "for", "to", "from", "credit", "debit", "memo", "bill",
}


# ---------------------------------------------------------------------------
# Bills that print the product name first, e.g.
#   PRODUCT PARTICULARS GST% HSN Code MFR MRP BATCH NO EXP PACK QTY RATE SchDisc CashDis AMOUNT
#   ANOVATE OIN.  5% 30049079 USV 152.55 15002836 07/28 20GM 1 116.23 2.32 113.91
# The header decides which value is which, so the same reader handles other
# column orders. Dot-matrix bills often print the name a fraction of a line
# below its figures; OCR then pairs each row's figures with the line above.
# ---------------------------------------------------------------------------

_HEADER_WORDS: list[tuple[str, str]] = [
    ("name", r"product\s+particulars|product\s+description|product\s+name|item\s+description|item\s+name|particulars|description|product"),
    ("qty", r"qty\s*\+\s*\w+|qty\.?|quantity"),
    ("gst", r"gst\s*%|tax\s*%|gst|igst"),
    ("hsn", r"hsn\s*code|hsn/sac|hsn"),
    ("mfr", r"mfr|mfg|company|make|mkt"),
    ("mrp", r"m\.?r\.?p\.?|mrr"),
    ("batch", r"batch\s*no\.?|batch"),
    ("expiry", r"exp\.?\s*dt|expiry|exp\.?"),
    ("pack", r"packing|pack"),
    ("free", r"free"),
    ("rate", r"rate|ptr"),
    ("disc", r"sch\s*disc|cash\s*dis\w*|disc?\s*%|disc\.?|discount"),
    ("amount", r"net\s+amt|net\s+amount|amount|amt|value"),
]

_MONEY_PATTERN = r"\d+\.\d{1,2}"
_COLUMN_PATTERNS = {
    "gst": r"(?P<gst>\d{1,2}(?:\.\d{1,2})?)\s?%?",
    "hsn": r"(?P<hsn>\d{4,8})",
    "mfr": r"(?P<mfr>[A-Za-z][A-Za-z0-9.&\-]{0,12})",
    "mrp": rf"(?P<mrp>{_MONEY_PATTERN})",
    "batch": r"(?P<batch>[A-Za-z0-9][A-Za-z0-9/\-]{2,19})",
    "expiry": r"(?P<expiry>\d{1,2}\s?[/-]\s?\d{2,4})",
    "pack": r"(?P<pack>\S{1,10})",
    "qty": r"(?P<qty>\d+(?:\.\d+)?)(?:\s?\+\s?(?P<qty_free>\d+))?",
    "free": r"(?P<free>\d+(?:\.\d+)?)",
    "rate": rf"(?P<rate>{_MONEY_PATTERN})",
    "amount": rf"(?P<amount>{_MONEY_PATTERN})",
}
_SERIAL_HEADER = re.compile(r"(?i)^\W*(?:s\.?\s*no|sr\.?\s*no|sl\.?\s*no|sr|sn|#)\b")
_PERCENT_DISCOUNT = re.compile(r"(?i)\b(?:disc?|discount|sch|scheme)\.?\s*%")
_TOTALS_WORDS = re.compile(r"(?i)\b(gross|sub-?\s?total|total|gst|disc|invoice\s+amt|grand)\b")
# Printed when a medicine has no expiry date.
_NO_EXPIRY = re.compile(r"0{1,2}\s?[/-]\s?0{2,4}")
_NOT_A_NAME = re.compile(r"(?i)\b(memo|date|invoice|bill|order|challan)\b|\bno\.|:")


def _header_columns(line: str) -> list[str]:
    found: list[tuple[int, int, str]] = []
    taken: list[tuple[int, int]] = []
    for kind, pattern in _HEADER_WORDS:
        for match in re.finditer(rf"(?i)(?<![a-z])(?:{pattern})(?![a-z])", line):
            start, end = match.span()
            if any(s < end and start < e for s, e in taken):
                continue
            found.append((start, end, kind))
            taken.append((start, end))
            if kind != "disc":
                break
    return [kind for _, _, kind in sorted(found)]


def _row_regex(columns: list[str]) -> re.Pattern[str]:
    parts: list[str] = []
    disc_no = 0
    for kind in columns:
        if kind == "name":
            continue
        if kind == "disc":
            disc_no += 1
            parts.append(rf"(?:\s+(?P<disc{disc_no}>{_MONEY_PATTERN}))?")
            continue
        piece = _COLUMN_PATTERNS.get(kind, r"\S+")
        parts.append(piece if not parts else r"\s+" + piece)
    return re.compile("".join(parts) + r"\s*$")


def _clean_name(text: str) -> str:
    text = re.sub(r"^[#*\s]+", "", text)
    return re.sub(r"\s+", " ", text).strip(" .-|#")


def parse_name_first_rows(lines: list[str]) -> tuple[list[dict[str, Any]], bool]:
    """Read rows of a bill whose header starts with the product name.

    Returns the rows and whether their amounts already include GST.
    """
    header_at, columns = None, []
    for index, line in enumerate(lines[:40]):
        cols = _header_columns(line)
        if len(cols) >= 6 and cols[0] == "name" and {"batch", "rate", "amount"} <= set(cols) and cols[-1] == "amount":
            header_at, columns = index, cols
            break
    if header_at is None:
        return [], False

    pattern = _row_regex(columns)
    rows: list[tuple[int, str, re.Match[str]]] = []
    for index in range(header_at + 1, len(lines)):
        match = pattern.search(lines[index])
        if not match:
            continue
        if (
            "expiry" in columns
            and _expiry(match.group("expiry")) is None
            and not _NO_EXPIRY.fullmatch(match.group("expiry"))
        ):
            continue
        rows.append((index, lines[index][: match.start()], match))
    if len(rows) < 2:
        return [], False

    # Pair names with figures.
    prefixes = [_clean_name(prefix) for _, prefix, _ in rows]
    if _SERIAL_HEADER.match(lines[header_at]):
        prefixes = [re.sub(r"^\d{1,3}[.)]?\s+(?=\S)", "", prefix) for prefix in prefixes]
    after_last = rows[-1][0] + 1
    trailing = ""
    if after_last < len(lines):
        tail_line = lines[after_last]
        cut = _TOTALS_WORDS.search(tail_line)
        candidate = _clean_name(tail_line[: cut.start()] if cut else tail_line)
        if len(re.sub(r"[^A-Za-z]", "", candidate)) >= 3 and not pattern.search(tail_line):
            trailing = candidate
    first_is_not_a_name = not re.search(r"[A-Za-z]{3}", prefixes[0]) or bool(_NOT_A_NAME.search(prefixes[0]))
    if first_is_not_a_name and trailing:
        names = prefixes[1:] + [trailing]
    else:
        names = []
        for (index, _, _), prefix in zip(rows, prefixes):
            if not re.search(r"[A-Za-z]{3}", prefix) and index - 1 > header_at:
                prefix = _clean_name(lines[index - 1])
            names.append(prefix)

    discount_is_percent = bool(_PERCENT_DISCOUNT.search(lines[header_at]))
    items: list[dict[str, Any]] = []
    includes_tax_votes = 0
    for (_, _, match), name in zip(rows, names):
        values = match.groupdict()
        qty = float(values.get("qty") or 0)
        free = float(values.get("free") or values.get("qty_free") or 0)
        rate = float(values.get("rate") or 0)
        amount = printed_amount = float(values.get("amount") or 0)
        gst = _gst(values.get("gst") or "") if values.get("gst") else None
        discounts = sum(float(v) for k, v in values.items() if k.startswith("disc") and v)
        gross = qty * rate
        if not name or gross <= 0 or amount <= 0:
            return [], False
        if discount_is_percent:
            discounts = gross * discounts / 100
        before_tax = gross - discounts
        with_tax = before_tax * (1 + (gst or 0) / 100)
        if discounts and abs(gross - amount) <= 0.05 and abs(before_tax - amount) > 0.05:
            # The bill prints qty x rate here and takes the discount off at the
            # bottom; keep what the shop pays for the line before GST.
            amount = round(before_tax, 2)
        if abs(with_tax - amount) < abs(before_tax - amount):
            includes_tax_votes += 1
        if min(abs(with_tax - amount), abs(before_tax - amount)) > max(1.0, amount * 0.03):
            return [], False  # this row does not add up, so the layout guess is wrong
        items.append(
            {
                "product_name": name,
                "raw_medicine_name": name,
                "hsn_code": values.get("hsn"),
                "batch_number": values.get("batch"),
                "expiry_date": _expiry(values.get("expiry") or ""),
                "received_quantity": qty,
                "free_quantity": free,
                "base_unit": "units",
                "mrp": float(values["mrp"]) if values.get("mrp") else None,
                "purchase_rate": rate,
                "discount_percent": round(discounts / gross * 100, 2) if discounts else 0.0,
                "tax_percentage": gst if gst is not None else 0.0,
                "line_total": amount,
                "printed_amount": printed_amount,
                "pack": values.get("pack"),
                "manufacturer": values.get("mfr"),
                "_gst_not_printed": gst is None,
            }
        )
    return items, includes_tax_votes > len(items) / 2
