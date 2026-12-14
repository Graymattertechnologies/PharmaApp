"""Which column of the owner's file holds which stock field.

Each pharmacy program names its columns differently ("Item Name", "Product",
"Cl. Stock", "Batch No"), so the import first guesses a match from known
names, and the owner corrects it before anything is checked further.
"""

from __future__ import annotations

import hashlib
import re
from typing import Any

# The stock fields an import fills, in the order the screen shows them.
FIELDS: tuple[str, ...] = (
    "medicineName",
    "barcode",
    "batchNumber",
    "expiryDate",
    "quantity",
    "sellingPrice",
    "purchaseRate",
    "reorderLevel",
)
REQUIRED_FIELDS: tuple[str, ...] = (
    "medicineName",
    "batchNumber",
    "expiryDate",
    "quantity",
    "sellingPrice",
)
FIELD_LABELS: dict[str, str] = {
    "medicineName": "Medicine name",
    "barcode": "Barcode",
    "batchNumber": "Batch number",
    "expiryDate": "Expiry date",
    "quantity": "Quantity",
    "sellingPrice": "Selling price / MRP",
    "purchaseRate": "Purchase rate",
    "reorderLevel": "Reorder level",
}

# Exact heading names (after normalising: lower case, letters and digits only).
_EXACT: dict[str, tuple[str, ...]] = {
    "medicineName": (
        "medicinename", "medicine", "name", "itemname", "item", "product",
        "productname", "drug", "drugname", "description", "itemdescription",
        "particulars", "brand", "brandname", "itemdesc", "productdescription",
    ),
    "barcode": ("barcode", "ean", "eancode", "upc", "gtin", "barcodeno", "itembarcode", "barcodenumber"),
    "batchNumber": ("batchnumber", "batch", "batchno", "batchcode", "lot", "lotno", "lotnumber", "bno", "bchno"),
    "expiryDate": (
        "expirydate", "expiry", "exp", "expdate", "expdt", "expirydt", "expiration",
        "expirationdate", "expiryon", "expon", "expirymonth",
    ),
    "quantity": (
        "quantity", "qty", "stock", "closingstock", "clstock", "clqty", "closingqty",
        "closingbalance", "balance", "balanceqty", "stockqty", "currentstock",
        "availableqty", "available", "onhand", "qtyonhand", "stockinhand", "units",
    ),
    "sellingPrice": (
        "sellingprice", "mrp", "saleprice", "salerate", "srate", "sellingrate",
        "retailprice", "mrprs", "unitmrp", "price", "mrpperunit",
    ),
    "purchaseRate": (
        "purchaserate", "prate", "purrate", "purchaseprice", "cost", "costprice",
        "costrate", "ptr", "landingcost", "purchasecost", "buyingprice",
    ),
    "reorderLevel": ("reorderlevel", "reorder", "reorderqty", "minstock", "minimumstock", "minqty", "rol"),
}

# Fallback: a heading that contains one of these words. Checked in this order
# so "MRP" wins over a generic "rate".
_CONTAINS: tuple[tuple[str, str], ...] = (
    ("barcode", "barcode"),
    ("ean", "barcode"),
    ("batch", "batchNumber"),
    ("expiry", "expiryDate"),
    ("exp", "expiryDate"),
    ("mrp", "sellingPrice"),
    ("sell", "sellingPrice"),
    ("sale", "sellingPrice"),
    ("purchase", "purchaseRate"),
    ("cost", "purchaseRate"),
    ("reorder", "reorderLevel"),
    ("qty", "quantity"),
    ("quantity", "quantity"),
    ("stock", "quantity"),
    ("medicine", "medicineName"),
    ("product", "medicineName"),
    ("item", "medicineName"),
    ("name", "medicineName"),
)


_NOT_A_FIELD: tuple[str, ...] = (
    "value", "amount", "amt", "total", "gst", "tax", "disc", "margin",
    "supplier", "company", "manufacturer", "mfg", "mfr", "vendor", "party",
)


def normalize_header(header: Any) -> str:
    return re.sub(r"[^a-z0-9]", "", str(header or "").lower())


def field_for_header(header: Any) -> str | None:
    key = normalize_header(header)
    if not key:
        return None
    for field, names in _EXACT.items():
        if key in names:
            return field
    # "Stock value", "MRP amount", "GST %" are totals or tax, never a field.
    if any(word in key for word in _NOT_A_FIELD):
        return None
    for word, field in _CONTAINS:
        if word in key:
            return field
    return None


def header_score(row: list[Any]) -> int:
    """How many cells of a row look like stock headings (finds the header row)."""
    fields = {field_for_header(cell) for cell in row if isinstance(cell, str)}
    fields.discard(None)
    return len(fields)


def guess_column_map(headers: list[str]) -> dict[str, str | None]:
    """field -> header. Exact names are matched first, then partial ones."""
    mapping: dict[str, str | None] = {field: None for field in FIELDS}
    used: set[str] = set()
    for header in headers:
        key = normalize_header(header)
        for field, names in _EXACT.items():
            if key in names and mapping[field] is None and header not in used:
                mapping[field] = header
                used.add(header)
                break
    for header in headers:
        if header in used:
            continue
        field = field_for_header(header)
        if field and mapping[field] is None:
            mapping[field] = header
            used.add(header)
    return mapping


def clean_column_map(column_map: dict[str, Any], headers: list[str]) -> dict[str, str | None]:
    """Keep only known fields and headers from this file; one header per field."""
    cleaned: dict[str, str | None] = {field: None for field in FIELDS}
    used: set[str] = set()
    for field in FIELDS:
        header = column_map.get(field)
        if isinstance(header, str) and header in headers and header not in used:
            cleaned[field] = header
            used.add(header)
    return cleaned


def missing_required(column_map: dict[str, str | None]) -> list[str]:
    return [field for field in REQUIRED_FIELDS if not column_map.get(field)]


def headers_key(headers: list[str]) -> str:
    """Same headings (in any order or case) give the same key."""
    names = sorted(normalize_header(h) for h in headers if normalize_header(h))
    return hashlib.sha256("|".join(names).encode("utf-8")).hexdigest()
