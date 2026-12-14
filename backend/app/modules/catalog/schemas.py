from pydantic import BaseModel, Field, field_validator


def _blank_barcode_to_none(value: str | None) -> str | None:
    """Treat an empty barcode as "no barcode".

    Loose tablets, split strips and repackaged items have nothing to scan, so a
    blank field must not block the super admin from saving the product. A
    non-blank value still has to look like a real barcode.
    """
    if value is None:
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    if len(cleaned) < 4:
        raise ValueError("Barcode must be at least 4 characters when provided")
    return cleaned


class CatalogItemIn(BaseModel):
    """Body for creating a catalogue item (Super Admin only)."""

    category: str = Field(min_length=2, max_length=80)
    name: str = Field(min_length=2, max_length=160)
    # Optional: many medicines have no scannable barcode.
    barcode: str | None = Field(default=None, max_length=40)
    defaultPrice: float = Field(default=0, ge=0)
    reorderLevel: int = Field(default=10, ge=0)
    unit: str = Field(default="pack", max_length=20)
    prescriptionRequired: bool = False
    notes: str | None = Field(default=None, max_length=300)
    manufacturer: str | None = Field(default=None, max_length=160)
    composition: str | None = Field(default=None, max_length=400)
    dosageForm: str | None = Field(default=None, max_length=40)
    pack: str | None = Field(default=None, max_length=120)

    _normalise_barcode = field_validator("barcode")(_blank_barcode_to_none)


class CatalogItemPatch(BaseModel):
    category: str | None = Field(default=None, min_length=2, max_length=80)
    name: str | None = Field(default=None, min_length=2, max_length=160)
    barcode: str | None = Field(default=None, max_length=40)
    defaultPrice: float | None = Field(default=None, ge=0)
    reorderLevel: int | None = Field(default=None, ge=0)
    unit: str | None = Field(default=None, max_length=20)
    prescriptionRequired: bool | None = None
    notes: str | None = Field(default=None, max_length=300)
    manufacturer: str | None = Field(default=None, max_length=160)
    composition: str | None = Field(default=None, max_length=400)
    dosageForm: str | None = Field(default=None, max_length=40)
    pack: str | None = Field(default=None, max_length=120)
    active: bool | None = None

    _normalise_barcode = field_validator("barcode")(_blank_barcode_to_none)


class CatalogImportIn(BaseModel):
    """Body for POST /api/catalog/import."""

    itemIds: list[str] = Field(min_length=1, max_length=500)
    storeId: str | None = None
    # Real stock is recorded later; importing never invents quantities.
    quantity: int = Field(default=0, ge=0, le=100000)
    expiryMonthsAhead: int = Field(default=12, ge=1, le=60)
