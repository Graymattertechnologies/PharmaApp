"""The scanned supplier bill as staff see and correct it.

Holds only what is printed on the bill plus the physical count. Every total is
worked out from these values in tally.py.
"""

from __future__ import annotations

import uuid
from datetime import date
from typing import Any, Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

_MAX = 999_999_999


def _blank_to_none(value: Any) -> Any:
    return None if isinstance(value, str) and not value.strip() else value


class BillItem(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False, str_strip_whitespace=True)

    line_id: str = Field(default_factory=lambda: f"PITEM-{uuid.uuid4().hex[:10].upper()}", max_length=64)
    product_name: Optional[str] = Field(default=None, max_length=160)
    bill_text: Optional[str] = Field(default=None, max_length=255)
    pack: Optional[str] = Field(default=None, max_length=32)
    pack_size: Optional[float] = Field(default=None, gt=0, le=10_000)
    # strip: tablets/capsules; unit: bottle, tube, jar...; box: holds strips_per_box strips.
    unit: Literal["strip", "unit", "box"] = "strip"
    strips_per_box: Optional[float] = Field(default=None, gt=0, le=10_000)
    hsn_code: Optional[str] = Field(default=None, max_length=32)
    manufacturer: Optional[str] = Field(default=None, max_length=120)
    batch_number: Optional[str] = Field(default=None, max_length=64)
    expiry_date: Optional[str] = Field(default=None, max_length=10)
    quantity: Optional[float] = Field(default=None, ge=0, le=_MAX)
    free_quantity: Optional[float] = Field(default=None, ge=0, le=_MAX)
    # Strips or units staff actually counted; None until they do.
    count: Optional[int] = Field(default=None, ge=0, le=_MAX)
    mrp: Optional[float] = Field(default=None, ge=0, le=99_999_999)
    rate: Optional[float] = Field(default=None, ge=0, le=99_999_999)
    # The bill prints no rate column: the rate is amount / quantity.
    rate_from_amount: bool = False
    discount_percent: Optional[float] = Field(default=None, ge=0, le=100)
    gst_percent: Optional[float] = Field(default=None, ge=0, le=100)
    amount: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)

    _blank = field_validator("*", mode="before")(_blank_to_none)

    @field_validator("batch_number")
    @classmethod
    def _upper_batch(cls, value: Optional[str]) -> Optional[str]:
        return value.upper() if value else None

    @field_validator("expiry_date")
    @classmethod
    def _expiry(cls, value: Optional[str]) -> Optional[str]:
        """YYYY-MM or YYYY-MM-DD; MM/YY is accepted because packs print it."""
        if not value:
            return None
        parts = value.replace("/", "-").replace(".", "-").split("-")
        try:
            numbers = [int(part) for part in parts]
            if len(numbers) == 2 and len(parts[0]) <= 2:
                numbers = [numbers[1] + (2000 if numbers[1] < 100 else 0), numbers[0]]
            elif len(numbers) == 3 and len(parts[0]) <= 2:
                numbers = [numbers[2], numbers[1], numbers[0]]
            if len(numbers) not in (2, 3) or not 2000 <= numbers[0] <= 2100:
                raise ValueError
            date(numbers[0], numbers[1], numbers[2] if len(numbers) == 3 else 1)
        except (ValueError, IndexError):
            raise ValueError("Expiry must be MM/YY or YYYY-MM") from None
        return "-".join([f"{numbers[0]:04d}", *(f"{n:02d}" for n in numbers[1:])])


class PrintedTotals(BaseModel):
    """Figures as printed at the bottom of the bill; None when not printed."""

    model_config = ConfigDict(allow_inf_nan=False)

    subtotal: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    discount: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    taxable: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    cgst: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    sgst: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    igst: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    gst: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    # Credit (-), debit (+) and other charges, added before rounding.
    adjustments: Optional[float] = Field(default=None, ge=-9_999_999_999, le=9_999_999_999)
    rounding: Optional[float] = Field(default=None, ge=-999, le=999)
    grand_total: Optional[float] = Field(default=None, ge=0, le=9_999_999_999)
    total_products: Optional[int] = Field(default=None, ge=0, le=100_000)
    total_quantity: Optional[float] = Field(default=None, ge=0, le=_MAX)

    _blank = field_validator("*", mode="before")(_blank_to_none)


class BillForm(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)

    supplier_name: Optional[str] = Field(default=None, max_length=255)
    supplier_gstin: Optional[str] = Field(default=None, max_length=32)
    supplier_licence: Optional[str] = Field(default=None, max_length=160)
    invoice_number: Optional[str] = Field(default=None, max_length=64)
    invoice_date: Optional[date] = None
    buyer_name: Optional[str] = Field(default=None, max_length=255)
    buyer_gstin: Optional[str] = Field(default=None, max_length=32)
    po_id: Optional[str] = Field(default=None, max_length=64)
    # Retail-style bills print rates that already contain GST.
    prices_include_gst: bool = False
    printed: PrintedTotals = Field(default_factory=PrintedTotals)
    items: list[BillItem] = Field(default_factory=list, max_length=500)

    _blank = field_validator(
        "supplier_name", "supplier_gstin", "supplier_licence", "invoice_number", "invoice_date",
        "buyer_name", "buyer_gstin", "po_id", mode="before",
    )(_blank_to_none)

    @field_validator("supplier_gstin", "buyer_gstin")
    @classmethod
    def _gstin(cls, value: Optional[str]) -> Optional[str]:
        return "".join(value.split()).upper() if value else None


class CheckSettings(BaseModel):
    """Limits the shop can change; the defaults are the client's."""

    model_config = ConfigDict(allow_inf_nan=False)

    line_tolerance: float = Field(default=0.01, ge=0, le=10)
    total_tolerance: float = Field(default=0.05, ge=0, le=10)
    rounding_min: float = Field(default=-0.49, ge=-10, le=0)
    rounding_max: float = Field(default=0.50, ge=0, le=10)
    near_expiry_days: int = Field(default=90, ge=0, le=1000)


class Acceptance(BaseModel):
    key: str = Field(max_length=40)
    reason: str = Field(min_length=3, max_length=500)

    @field_validator("reason", mode="before")
    @classmethod
    def _trim(cls, value: Any) -> Any:
        return value.strip() if isinstance(value, str) else value
