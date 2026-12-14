from typing import Any

from pydantic import BaseModel, Field


class ColumnMapIn(BaseModel):
    """Body for PUT /api/stock-imports/{id}/columns: field -> file heading."""

    columnMap: dict[str, str | None]


class EditRowIn(BaseModel):
    """Body for PATCH /api/stock-imports/{id}/rows/{rowNo}."""

    # Corrected values by field (medicineName, batchNumber, expiryDate, ...).
    values: dict[str, Any] | None = None
    addToExisting: bool | None = None


class SkipRowsIn(BaseModel):
    """Body for POST /api/stock-imports/{id}/rows/skip.

    Give ``rowNos``, or ``status`` (e.g. ERROR) to skip every row with it.
    """

    rowNos: list[int] | None = Field(default=None, max_length=50_000)
    status: str | None = Field(default=None, max_length=16)
    skipped: bool = True


class EditRowsIn(BaseModel):
    """Body for PATCH /api/stock-imports/{id}/rows: one value set on many rows."""

    rowNos: list[int] = Field(min_length=1, max_length=50_000)
    values: dict[str, Any] = Field(min_length=1)
