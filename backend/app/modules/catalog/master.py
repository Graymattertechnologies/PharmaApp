"""Read the single merged catalogue file produced by build_master_catalog.py.

The file is the one source of truth for real product data: no product list is
hardcoded in Python. ``scripts/build_master_catalog.py`` regenerates it from
the supplied exports, and ``scripts/seed_catalog.py`` loads it into PostgreSQL.
"""

from __future__ import annotations

import csv
import logging
from functools import lru_cache
from pathlib import Path
from typing import Iterator

from app.core.config import BACKEND_DIR

logger = logging.getLogger("pharmacy.catalog.master")

MASTER_CSV = BACKEND_DIR / "data" / "master_catalog.csv"
REPORT_JSON = BACKEND_DIR / "data" / "master_catalog.json"

SOURCE_COLUMNS = [
    "barcode",
    "category",
    "name",
    "manufacturer",
    "composition",
    "dosage_form",
    "pack",
    "unit",
    "mrp_inr",
    "prescription_required",
    "source",
    "description",
]


def available() -> bool:
    return MASTER_CSV.exists() and MASTER_CSV.stat().st_size > 0


@lru_cache(maxsize=1)
def total() -> int:
    if not available():
        return 0
    with MASTER_CSV.open(encoding="utf-8", newline="") as handle:
        return max(0, sum(1 for _ in handle) - 1)


def _notes(row: dict[str, str]) -> str:
    parts = [
        row.get("composition", ""),
        row.get("dosage_form", ""),
        row.get("pack", ""),
        row.get("manufacturer", ""),
    ]
    return " · ".join(part for part in parts if part)[:500]


def iter_rows() -> Iterator[dict[str, str]]:
    """Yield catalogue rows, normalised to the catalogue table's columns."""
    if not available():
        logger.warning("master catalogue file is missing: %s", MASTER_CSV)
        return
    with MASTER_CSV.open(encoding="utf-8", newline="") as handle:
        for raw in csv.DictReader(handle):
            name = (raw.get("name") or "").strip()
            barcode = (raw.get("barcode") or "").strip()
            category = (raw.get("category") or "").strip()
            if len(name) < 2 or not barcode or not category:
                continue
            try:
                price = float(raw.get("mrp_inr") or 0)
            except ValueError:
                price = 0.0
            yield {
                "category": category,
                "name": name,
                "barcode": barcode,
                "default_price": max(0.0, price),
                "reorder_level": 10,
                "unit": (raw.get("unit") or "pack").strip() or "pack",
                "prescription_required": (raw.get("prescription_required") or "").strip().lower()
                == "true",
                "notes": _notes(raw),
                "manufacturer": (raw.get("manufacturer") or "").strip(),
                "composition": (raw.get("composition") or "").strip(),
                "dosage_form": (raw.get("dosage_form") or "").strip(),
                "pack": (raw.get("pack") or "").strip(),
                "source": (raw.get("source") or "").strip(),
            }


def record_batches(size: int = 5_000):
    """Yield tuples ready for ``COPY catalog_items`` in fixed-size batches."""
    batch: list[tuple] = []
    for row in iter_rows():
        batch.append(
            (
                row["category"],
                row["name"],
                row["barcode"],
                row["default_price"],
                row["reorder_level"],
                row["unit"],
                row["prescription_required"],
                row["notes"],
                row["manufacturer"],
                row["composition"],
                row["dosage_form"],
                row["pack"],
                row["source"],
            )
        )
        if len(batch) >= size:
            yield batch
            batch = []
    if batch:
        yield batch


COPY_COLUMNS = [
    "category",
    "name",
    "barcode",
    "default_price",
    "reorder_level",
    "unit",
    "prescription_required",
    "notes",
    "manufacturer",
    "composition",
    "dosage_form",
    "pack",
    "source",
]


SOURCE_DIR_NAME = "source"


def source_dir() -> Path:
    """Where the raw exports live: ``data/source`` if present, else the root."""
    root = BACKEND_DIR.parent
    candidate = root / "data" / SOURCE_DIR_NAME
    return candidate if candidate.is_dir() else root


def source_files() -> list[Path]:
    """The raw exports this repository was merged from (for the admin report)."""
    base = source_dir()
    names = [
        "indian_pharmaceutical_products_clean.csv",
        "indian_medicine_data.csv",
        "id,name,price(₹),Is_discontinued,ma.txt",
        "product-leaflets.parquet",
        "0000.parquet",
        "Apollo_Category_and_Visible_Product_Extract.xlsx",
        "Product List.pdf",
    ]
    found = [base / name for name in names if (base / name).exists()]
    found.extend(sorted(base.glob("jan-aushadhi-medicine-list-*.csv")))
    return found
