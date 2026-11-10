"""Domain models and data definitions for Module 3: Medicine Catalogue, Search and Units."""

from datetime import datetime, timezone
from typing import List, Optional
from pydantic import BaseModel, Field


class UnitConversion(BaseModel):
    pack_unit: str = Field(..., description="e.g. strip, bottle, box")
    factor: int = Field(..., ge=1, description="Number of base units in one pack unit")


class MedicineRecord(BaseModel):
    id: str
    productId: Optional[str] = None
    catalogue_scope: str = "shared"
    brand_name: str
    generic_name: Optional[str] = None
    strength_value: Optional[float] = None
    strength_unit: Optional[str] = None
    form: str = "tablet"
    category: str = "medicine"
    base_unit: str = "tablet"
    status: str = "active"
    manufacturer: Optional[str] = None
    unit_conversions: List[UnitConversion] = Field(default_factory=list)
    created_at: Optional[str] = None
    updated_at: Optional[str] = None
    is_deleted: bool = False

