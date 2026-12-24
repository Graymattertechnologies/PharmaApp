"""Read the printed totals, parties and pack sizes off a bill's text.

Only copies figures: a total that cannot be found stays None, so the check can
ask for it instead of comparing the bill with a number we worked out ourselves.
"""

from __future__ import annotations

import re
from typing import Any, Optional

_MONEY = r"(-?\s?\d[\d,]*\.\d{1,2}|-?\s?\.\d{2})"
_GAP = r"[\s:=₹#*%–]*(?:\(?\s*(?:rs|inr)\.?\)?\s*)?[\s:=₹]*"
_GSTIN = re.compile(r"(?<![A-Z0-9])\d{2}[A-Z]{5}\d{4}[A-Z][A-Z0-9]Z[A-Z0-9](?![A-Z0-9])")


def _amount(text: str) -> float:
    return float(text.replace(",", "").replace(" ", ""))


def _labelled(text: str, *labels: str) -> Optional[float]:
    """The figure printed right after the first of these labels that has one."""
    for label in labels:
        match = re.search(rf"(?im)(?<![a-z])(?:{label}){_GAP}{_MONEY}", text.replace("\n", " \n "))
        if match and "\n" not in match.group(0):
            return _amount(match.group(1))
    return None


def _grand_total(lines: list[str], text: str) -> Optional[float]:
    value = _labelled(
        text,
        r"to\s*pay", r"net\s*payable", r"(?:amount|amt)\s*payable", r"payable\s*(?:amount|amt)", r"grand\s*total",
        r"net\s*(?:bill\s*)?(?:amount|amt)", r"invoice\s*(?:amount|amt|value|total)", r"bill\s*(?:amount|amt|total)",
        r"total\s*(?:amount|amt)",
    )
    if value is not None:
        return value
    # The label can sit in a box whose figure is read a few lines further down.
    label = re.compile(r"(?i)\b(?:net|grand|invoice|bill)\s*(?:amount|amt|total|payable)\s*[:=]?\s*$")
    for index, line in enumerate(lines):
        if label.search(line):
            for later in lines[index + 1 : index + 5]:
                match = re.search(rf"(?<!\d){_MONEY}\s*$", later)
                if match:
                    return _amount(match.group(1))
    for line in reversed(lines):
        match = re.fullmatch(rf"(?i)\s*total{_GAP}{_MONEY}\s*", line)
        if match:
            return _amount(match.group(1))
    # "Total 40 245.00 2,469.60": quantity and price columns come before it.
    for line in lines:
        match = re.fullmatch(rf"(?i)\s*total\s+[\d.,\s]*?(?<![\d.,]){_MONEY}\s*", line)
        if match:
            return _amount(match.group(1))
    return None


def _table_totals(lines: list[str]) -> dict[str, float]:
    """Totals printed as a heading row with its figures on the row below."""
    kinds = [
        ("cgst", r"cgst\s*(?:amt|amount)"), ("sgst", r"sgst\s*(?:amt|amount)"), ("igst", r"igst\s*(?:amt|amount)"),
        ("discount", r"disc(?:ount)?\s*(?:amt|amount)"), ("taxable", r"taxable(?:\s*(?:value|amt|amount))?"),
        ("grand_total", r"total\s*(?:amt|amount)"), ("subtotal", r"(?<!\S)amount"),
        ("other", r"sch\s*(?:amt|amount)|g?cess|cgst\s*%?|sgst\s*%?|igst\s*%?"),
    ]
    for index, line in enumerate(lines[:-1]):
        found: list[tuple[int, int, str]] = []
        for kind, pattern in kinds:
            for match in re.finditer(rf"(?i)(?<![a-z]){pattern}(?![a-z])", line):
                if not any(start < match.end() and match.start() < end for start, end, _ in found):
                    found.append((match.start(), match.end(), kind))
        names = [kind for _, _, kind in sorted(found)]
        if len(names) < 5 or not {"taxable", "cgst"} <= set(names):
            continue
        # With the rate columns left empty the last row still lines up.
        without_rates = [
            kind for start, end, kind in sorted(found)
            if not (kind == "other" and re.fullmatch(r"(?i)[csi]gst\s*%?", line[start:end].strip()))
        ]
        for below in lines[index + 1 : index + 4]:
            figures = [_amount(f) for f in re.findall(r"\d[\d,]*\.\d{1,2}", below)]
            for wanted in (names, without_rates):
                if len(figures) == len(wanted):
                    return {kind: value for kind, value in zip(wanted, figures) if kind != "other"}
    return {}


def read_printed_totals(raw_text: str) -> dict[str, Any]:
    """The printed totals found in the text, in PrintedTotals' fields."""
    lines = [line.strip() for line in raw_text.splitlines() if line.strip()]
    text = "\n".join(lines)
    totals: dict[str, Any] = dict(_table_totals(lines))

    def fill(field: str, value: Optional[float]) -> None:
        if value is not None and totals.get(field) is None:
            totals[field] = value

    grand = _grand_total(lines, text)
    if grand is not None:
        totals["grand_total"] = grand
    fill("subtotal", _labelled(text, r"gross\s*(?:amt|amount|total|value)", r"sub\s?-?\s?total"))
    fill("discount", _labelled(text, r"(?:less|total|trade)\s*disc(?:ount)?", r"discount\s*(?:amt|amount)?", r"disc\.?\s*\d+(?:\.\d+)?\s*%"))
    fill("taxable", _labelled(text, r"(?:total\s*)?taxable\s*(?:value|amt|amount)"))
    fill("gst", _labelled(text, r"(?:total\s*)?gst\s*(?:amt|amount)", r"total\s*(?:tax|gst)(?:\s*(?:amt|amount))?", r"tax\s*(?:amt|amount)", r"(?<!\S)gst"))
    percent = r"(?:\s*\(?\s*\d+(?:\.\d+)?\s*%\s*\)?)?"
    for tax in ("cgst", "sgst", "igst"):
        fill(tax, _labelled(text, rf"(?:total\s*)?{tax}{percent}\s*(?:amt|amount)?"))
    by_rate = _halves_by_rate(lines)
    if by_rate and not totals.get("cgst"):
        totals["cgst"], totals["sgst"] = by_rate
    fill("rounding", _labelled(text, r"round(?:ing|ed)?\s*-?\s*(?:off)?(?:\s*\([-+/ ]+\))?", r"r\.?\s*/?\s*off"))
    count = re.search(r"(?i)\btotal\s*(?:products|items)\s*[:=]\s*(\d{1,4})\b(?!\.\d)", text)
    if count:
        totals["total_products"] = int(count.group(1))
    quantity = re.search(r"(?i)\btotal\s*(?:quantity|qty)\s*[:=]\s*(\d{1,6}(?:\.\d+)?)", text)
    if quantity:
        totals["total_quantity"] = float(quantity.group(1))

    # Credits come off the bill, debits and other charges go on.
    signed = [
        (-1, _labelled(text, r"cr(?:edit)?\.?\s*(?:note\s*)?(?:amt|amount)", r"less\s*:?\s*credit\s*note")),
        (1, _labelled(text, r"dr\.?\s*(?:note\s*)?(?:amt|amount)", r"debit\s*(?:note\s*)?(?:amt|amount)")),
        (1, _labelled(text, r"adjust(?:ment)?\s*(?:\([-+/ ]+\))?", r"(?:other|delivery|freight)\s*charges?", r"freight")),
    ]
    values = [sign * value for sign, value in signed if value]
    if values:
        totals["adjustments"] = round(sum(values), 2)
    return totals


def _halves_by_rate(lines: list[str]) -> Optional[tuple[float, float]]:
    """CGST and SGST added up from "5% Value : 1620.74 40.52 40.52" rows."""
    rows = [
        re.search(rf"(?i)^\d+(?:\.\d+)?\s*%\s*(?:value|taxable)\s*[:=]?\s*{_MONEY}\s+{_MONEY}\s+{_MONEY}", line)
        for line in lines
    ]
    found = [match for match in rows if match]
    if not found or not any(re.search(r"(?i)cgst.*sgst", line) for line in lines):
        return None
    return tuple(round(sum(_amount(m.group(n)) for m in found), 2) for n in (2, 3))  # type: ignore[return-value]


def note_adjustment(raw_text: str) -> Optional[float]:
    """A credit/debit note printed without saying which ("CN/DN Amt:56.00")."""
    return _labelled(raw_text, r"cn\s*/\s*dn\s*(?:amt|amount)?", r"dn\s*/\s*cn\s*(?:amt|amount)?") or None


def read_parties(raw_text: str) -> dict[str, Optional[str]]:
    """GSTINs in the order printed (the seller's comes first), buyer, licences."""
    text = raw_text.upper()
    gstins = list(dict.fromkeys(_GSTIN.findall(text)))
    buyer = re.search(r"(?im)^\s*(?:to\s*[:,]|m/s\.?|bill(?:ed)?\s*to\s*:?|buyer\s*:?|sold\s*to\s*:?)\s*([A-Z][^\n]*?)(?=\s+(?:inv|bill|date|gst|dl)\b|\s{2,}|$)", raw_text)
    licence = re.search(r"(?i)\bD\.?\s?L\.?\s?(?:NO\.?)?[\s:0-9,B-]*?[:.]\s*([A-Z0-9][A-Z0-9/,\- ]*\d{3,}[A-Z0-9/,\-]*)", raw_text)
    return {
        "supplier_gstin": gstins[0] if gstins else None,
        "buyer_gstin": gstins[1] if len(gstins) > 1 else None,
        "buyer_name": buyer.group(1).strip(" .,-") if buyer else None,
        "supplier_licence": licence.group(1).strip(" ,-")[:160] if licence else None,
    }


_SOLID = re.compile(r"(?i)\b(?:tab(?:let)?s?|cap(?:sule)?s?|softgels?|lozenges?|pastilles?)\b")
_COUNTED = re.compile(
    r"(?i)(?<![\d.])(?:1\s*[x*]\s*)?(\d{1,3})\s*(?:'?\s*s\b|\s*(?:tab(?:let)?s?|cap(?:sule)?s?|t|c)\b)"
)
# In a name, "25 TAB" can be the strength, so only "(15 TAB)" and "20S" count.
_COUNTED_IN_NAME = re.compile(r"(?i)\(\s*(?=\d{1,3}\s*(?:tab|cap|'?\s*s\b))(\d{1,3})[^)]*\)|(?<![\d.])(\d{1,3})\s?'?s\b")
_MEASURED = re.compile(r"(?i)(?<![\d.])\d+(?:\.\d+)?\s*(?:ml|ltr|gms?|g|kg)\b")
_SINGLE = re.compile(
    r"(?i)\b(?:syp|syrup|susp(?:ension)?|drops?|inj(?:ection)?|vials?|amp(?:oule)?s?|cream|crm|oint(?:ment)?|oin|gel|"
    r"lotion|powder|pdr|sachets?|respules?|inhalers?|soap|shampoo|spray|oil|jar|tube|bottle|btl|dispovan|syringes?|needles?)\b"
)


def read_pack(pack: Optional[str], name: str) -> dict[str, Any]:
    """How one billed pack is counted: tablets in a strip, or a single unit.

    ``pack`` is the bill's pack column. When it has none, the name is used,
    because many bills print "PARACETAMOL 650 (15 TAB)" there.
    """
    column = (pack or "").strip()
    text = column or name
    counted = (_COUNTED if column else _COUNTED_IN_NAME).search(text)
    size = int(next(g for g in counted.groups() if g)) if counted else 0
    if counted and 1 <= size <= 500:
        return {"pack": column or counted.group(0).strip(" ()"), "pack_size": float(size), "unit": "strip"}
    single = bool(_SINGLE.search(name)) and not _SOLID.search(name)
    if column and not single and re.fullmatch(r"(?:1\s*[xX*]\s*)?\d{1,3}", column):
        return {"pack": column, "pack_size": float(re.split(r"[xX*]", column)[-1]), "unit": "strip"}
    measured = _MEASURED.search(text)
    if measured or single:
        return {"pack": column or (measured.group(0).strip() if measured else None), "pack_size": None, "unit": "unit"}
    return {"pack": column or None, "pack_size": None, "unit": "strip"}
