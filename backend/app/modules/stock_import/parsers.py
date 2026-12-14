"""Read an uploaded stock file into a header row and data rows.

Files come from other pharmacy software, so they are rarely tidy: title lines
above the headings, a ``Total`` line at the bottom, Excel dates, numbers stored
as floats (``8.90123E+12`` barcodes), semicolon CSVs and Windows-1252 text.
This module only reads cells; it never decides what a value means.
"""

from __future__ import annotations

import csv
import io
import json
from dataclasses import dataclass
from datetime import date, datetime, time
from pathlib import PurePath
from typing import Any

from app.core.errors import ApiError
from app.modules.stock_import.columns import header_score

MAX_FILE_BYTES = 10 * 1024 * 1024
MAX_DATA_ROWS = 50_000
# Title lines ("Stock report as on 31-03-2026", the shop name) often sit above
# the real headings; look this far down for them.
HEADER_SEARCH_ROWS = 15

FILE_TYPES = {".csv": "csv", ".txt": "csv", ".xlsx": "xlsx", ".xls": "xls", ".json": "json"}


@dataclass
class ParsedFile:
    file_type: str
    headers: list[str]
    # One dict per data row, keyed by header, plus the 1-based line/row number
    # in the original file so errors can point the owner back to it.
    rows: list[tuple[int, dict[str, Any]]]


def file_type_for(file_name: str) -> str:
    suffix = PurePath(file_name or "").suffix.lower()
    kind = FILE_TYPES.get(suffix)
    if kind is None:
        raise ApiError(
            400,
            "UNSUPPORTED_FILE",
            "Upload a CSV, Excel (.xlsx or .xls) or JSON file",
        )
    return kind


def parse_file(file_name: str, data: bytes) -> ParsedFile:
    kind = file_type_for(file_name)
    if not data:
        raise ApiError(400, "EMPTY_FILE", "The file is empty")
    if len(data) > MAX_FILE_BYTES:
        raise ApiError(400, "FILE_TOO_LARGE", "The file is larger than 10 MB")
    if kind == "csv":
        grid = _read_csv(data)
        headers, rows = _grid_to_rows(grid)
    elif kind in ("xlsx", "xls"):
        grid = _read_excel(data)
        headers, rows = _grid_to_rows(grid)
    else:
        headers, rows = _read_json(data)
    if not rows:
        raise ApiError(400, "NO_ROWS", "No stock rows were found under the column headings")
    if len(rows) > MAX_DATA_ROWS:
        raise ApiError(
            400,
            "TOO_MANY_ROWS",
            f"The file has {len(rows):,} rows; import at most {MAX_DATA_ROWS:,} at a time",
        )
    return ParsedFile(file_type=kind, headers=headers, rows=rows)


# --------------------------------------------------------------------------- #
# Cell values
# --------------------------------------------------------------------------- #


def clean_cell(value: Any) -> Any:
    """Turn a cell into a JSON-safe value without guessing its meaning."""
    if value is None:
        return None
    if isinstance(value, bool):
        return value
    if isinstance(value, datetime):
        return value.date().isoformat() if value.time() == time(0) else value.isoformat()
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, time):
        return value.isoformat()
    if isinstance(value, float):
        if value != value or value in (float("inf"), float("-inf")):
            return None
        return int(value) if value.is_integer() else value
    if isinstance(value, int):
        return value
    text = str(value).replace(" ", " ").strip()
    return text or None


def _is_blank(value: Any) -> bool:
    return value is None or (isinstance(value, str) and not value.strip())


# --------------------------------------------------------------------------- #
# CSV
# --------------------------------------------------------------------------- #


def _decode(data: bytes) -> str:
    for encoding in ("utf-8-sig", "cp1252"):
        try:
            return data.decode(encoding)
        except UnicodeDecodeError:
            continue
    return data.decode("latin-1")


def _read_csv(data: bytes) -> list[list[Any]]:
    text = _decode(data)
    sample = text[:20_000]
    try:
        dialect = csv.Sniffer().sniff(sample, delimiters=",;\t|")
        delimiter = dialect.delimiter
    except csv.Error:
        delimiter = ","
    reader = csv.reader(io.StringIO(text), delimiter=delimiter)
    try:
        return [[clean_cell(cell) for cell in row] for row in reader]
    except csv.Error as exc:
        raise ApiError(400, "UNREADABLE_FILE", f"The CSV file could not be read: {exc}") from None


# --------------------------------------------------------------------------- #
# Excel (.xlsx and old .xls), read with calamine
# --------------------------------------------------------------------------- #


def _read_excel(data: bytes) -> list[list[Any]]:
    from python_calamine import CalamineWorkbook

    try:
        workbook = CalamineWorkbook.from_filelike(io.BytesIO(data))
    except Exception:  # noqa: BLE001 - calamine raises several error types
        raise ApiError(
            400,
            "UNREADABLE_FILE",
            "The Excel file could not be opened. Save it again as .xlsx and retry",
        ) from None
    best: list[list[Any]] = []
    best_score = -1
    # Exports sometimes put a cover sheet first; use the sheet that looks most
    # like a stock list.
    for name in workbook.sheet_names:
        try:
            grid = workbook.get_sheet_by_name(name).to_python(skip_empty_area=False)
        except Exception:  # noqa: BLE001
            continue
        grid = [[clean_cell(cell) for cell in row] for row in grid]
        if not grid:
            continue
        header_index = _find_header_row(grid)
        score = header_score(grid[header_index]) * 1000 + len(grid)
        if score > best_score:
            best, best_score = grid, score
    return best


# --------------------------------------------------------------------------- #
# JSON
# --------------------------------------------------------------------------- #

_JSON_LIST_KEYS = ("items", "rows", "data", "stock", "records", "medicines", "inventory")


def _read_json(data: bytes) -> tuple[list[str], list[tuple[int, dict[str, Any]]]]:
    try:
        document = json.loads(_decode(data))
    except json.JSONDecodeError as exc:
        raise ApiError(400, "UNREADABLE_FILE", f"The JSON file is not valid: {exc.msg}") from None
    records = document
    if isinstance(document, dict):
        records = next(
            (document[key] for key in _JSON_LIST_KEYS if isinstance(document.get(key), list)),
            None,
        )
    if not isinstance(records, list):
        raise ApiError(
            400,
            "UNREADABLE_FILE",
            'The JSON must be a list of stock records, or {"items": [...]}',
        )
    headers: list[str] = []
    rows: list[tuple[int, dict[str, Any]]] = []
    for index, record in enumerate(records, start=1):
        if not isinstance(record, dict):
            raise ApiError(400, "UNREADABLE_FILE", f"Record {index} is not an object")
        row: dict[str, Any] = {}
        for key, value in record.items():
            header = str(key).strip()
            if not header:
                continue
            if isinstance(value, (dict, list)):
                value = json.dumps(value, ensure_ascii=False)
            row[header] = clean_cell(value)
            if header not in headers:
                headers.append(header)
        if any(not _is_blank(v) for v in row.values()):
            rows.append((index, row))
    return headers, rows


# --------------------------------------------------------------------------- #
# Grid → header + rows
# --------------------------------------------------------------------------- #


def _find_header_row(grid: list[list[Any]]) -> int:
    best_index, best_score = 0, -1
    first_filled: int | None = None
    for index, row in enumerate(grid[:HEADER_SEARCH_ROWS]):
        filled = sum(1 for cell in row if not _is_blank(cell))
        if filled < 2:
            continue
        if first_filled is None:
            first_filled = index
        score = header_score(row)
        if score > best_score:
            best_index, best_score = index, score
    if best_score <= 0:
        return first_filled or 0
    return best_index


def _grid_to_rows(grid: list[list[Any]]) -> tuple[list[str], list[tuple[int, dict[str, Any]]]]:
    if not grid:
        return [], []
    header_index = _find_header_row(grid)
    raw_headers = grid[header_index]
    headers: list[str] = []
    positions: list[tuple[int, str]] = []
    seen: dict[str, int] = {}
    for position, cell in enumerate(raw_headers):
        if _is_blank(cell):
            continue
        header = str(cell).strip()
        # Two columns with the same heading ("Qty", "Qty") stay separate.
        if header in seen:
            seen[header] += 1
            header = f"{header} ({seen[header]})"
        else:
            seen[header] = 1
        headers.append(header)
        positions.append((position, header))

    rows: list[tuple[int, dict[str, Any]]] = []
    for index in range(header_index + 1, len(grid)):
        cells = grid[index]
        row = {
            header: (cells[position] if position < len(cells) else None)
            for position, header in positions
        }
        if all(_is_blank(value) for value in row.values()):
            continue
        rows.append((index + 1, row))
    return headers, rows
