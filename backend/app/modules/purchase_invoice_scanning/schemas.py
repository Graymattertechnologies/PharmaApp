"""Request and Response Pydantic schemas for Module 4: Purchase Invoice Scanning & Inward."""

from datetime import date, datetime
from typing import Any, Optional

from pydantic import BaseModel, Field, field_validator

from app.modules.purchase_invoice_scanning.models import (
    InvoiceStatus,
    OCRFieldMetadata,
    PurchaseInvoiceLineItem,
)


class PurchaseInvoiceLineItemCreate(BaseModel):
    """Schema for adding/creating a line item."""
    raw_medicine_name: str = Field(..., min_length=1)
    product_id: Optional[str] = None
    product_name: Optional[str] = None
    hsn_code: Optional[str] = None
    batch_number: str = Field(..., min_length=1)
    expiry_date: str = Field(..., description="YYYY-MM or YYYY-MM-DD")
    quantity: float = Field(..., gt=0)
    free_quantity: float = Field(default=0.0, ge=0)
    unit: str = Field(default="units", min_length=1)
    pack_size: float = Field(default=1.0, gt=0)
    unit_cost_price: float = Field(default=0.0, ge=0)
    mrp: Optional[float] = Field(default=None, ge=0)
    discount_percent: float = Field(default=0.0, ge=0.0, le=100.0)
    discount_amount: float = Field(default=0.0, ge=0.0)
    tax_rate: float = Field(default=0.0, ge=0.0, le=100.0)
    tax_amount: float = Field(default=0.0, ge=0.0)
    line_total: Optional[float] = Field(default=None, ge=0.0)

    @field_validator("expiry_date")
    @classmethod
    def validate_create_expiry(cls, value: str) -> str:
        from app.modules.purchase_invoice_scanning.models import PurchaseInvoiceLineItem
        return PurchaseInvoiceLineItem.validate_expiry_format(value) or value

    @field_validator("raw_medicine_name", "batch_number", "unit")
    @classmethod
    def require_nonblank_line_text(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("This field cannot be blank")
        return cleaned

    @classmethod
    def model_validate(cls, obj: Any, *args: Any, **kwargs: Any) -> "PurchaseInvoiceLineItemCreate":
        if isinstance(obj, dict):
            obj = dict(obj)
            if "unit_cost_price" not in obj and "purchase_rate" in obj:
                obj["unit_cost_price"] = obj["purchase_rate"]
            if "raw_medicine_name" not in obj:
                if "medicine_name" in obj:
                    obj["raw_medicine_name"] = obj["medicine_name"]
                elif "product_name" in obj:
                    obj["raw_medicine_name"] = obj["product_name"]
            if "unit" not in obj or not obj["unit"]:
                obj["unit"] = "units"
            if "pack_size" not in obj or not obj["pack_size"]:
                obj["pack_size"] = 1.0
        return super().model_validate(obj, *args, **kwargs)


class PurchaseInvoiceManualCreate(BaseModel):
    """Validated user-entered invoice fields persisted as a reviewable draft."""
    supplier_name: str = Field(..., min_length=1)
    supplier_gstin: Optional[str] = None
    invoice_number: str = Field(..., min_length=1)
    invoice_date: Optional[date] = None
    po_id: Optional[str] = None
    subtotal: Optional[float] = Field(default=None, ge=0)
    total_discount: Optional[float] = Field(default=None, ge=0)
    total_tax: Optional[float] = Field(default=None, ge=0)
    round_off: Optional[float] = Field(default=None, ge=-0.99, le=0.99)
    total_amount: Optional[float] = Field(default=None, ge=0)
    items: list[PurchaseInvoiceLineItemCreate] = Field(..., min_length=1)
    notes: Optional[str] = None

    @field_validator("invoice_date", mode="before")
    @classmethod
    def normalize_invoice_date(cls, value: Any) -> Any:
        if value is None or isinstance(value, date):
            return value
        if isinstance(value, str):
            s = value.strip()
            if not s:
                return None
            import re
            m = re.match(r"^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$", s)
            if m:
                try:
                    return date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
                except ValueError:
                    pass
            m = re.match(r"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$", s)
            if m:
                try:
                    return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
                except ValueError:
                    pass
            try:
                return date.fromisoformat(s[:10])
            except ValueError:
                pass
        return value

    @field_validator("supplier_name", "invoice_number")
    @classmethod
    def require_nonblank_invoice_text(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("This field cannot be blank")
        return cleaned



class PurchaseInvoiceDraftUpdate(BaseModel):
    """Schema for updating a draft purchase invoice during pharmacist review."""
    supplier_id: Optional[str] = None
    supplier_name: Optional[str] = None
    supplier_gstin: Optional[str] = None
    invoice_number: Optional[str] = None
    invoice_date: Optional[date] = None
    po_id: Optional[str] = None
    round_off: Optional[float] = None
    total_amount: Optional[float] = Field(default=None, ge=0)
    items: Optional[list[PurchaseInvoiceLineItem]] = None
    notes: Optional[str] = None

    @field_validator("invoice_date", mode="before")
    @classmethod
    def normalize_draft_invoice_date(cls, value: Any) -> Any:
        if value is None or isinstance(value, date):
            return value
        if isinstance(value, str):
            s = value.strip()
            if not s:
                return None
            import re
            m = re.match(r"^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$", s)
            if m:
                try:
                    return date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
                except ValueError:
                    pass
            m = re.match(r"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$", s)
            if m:
                try:
                    return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
                except ValueError:
                    pass
            try:
                return date.fromisoformat(s[:10])
            except ValueError:
                pass
        return value


class PurchaseInvoiceConfirmRequest(BaseModel):
    """Schema for confirming a reviewed invoice and triggering stock inward."""
    idempotency_key: str = Field(..., min_length=8, description="Unique client UUID preventing duplicate inward requests")
    notes: Optional[str] = None


class ValidationErrorItem(BaseModel):
    """Specific error or warning found during draft validation."""
    field: str
    message: str
    line_id: Optional[str] = None
    is_blocking: bool = True


class PurchaseInvoiceValidationResult(BaseModel):
    """Comprehensive validation outcome before confirmation."""
    is_valid: bool
    can_confirm: bool
    errors: list[ValidationErrorItem] = Field(default_factory=list)
    warnings: list[ValidationErrorItem] = Field(default_factory=list)
    total_lines: int = 0
    matched_lines: int = 0
    unmatched_lines: int = 0


class PurchaseInvoiceResponse(BaseModel):
    """Full representation of a Purchase Invoice returned to client."""
    id: str
    store_id: str
    supplier_id: Optional[str] = None
    supplier_name: Optional[str] = None
    supplier_gstin: Optional[str] = None
    po_id: Optional[str] = None
    invoice_number: Optional[str] = None
    invoice_date: Optional[date] = None
    status: InvoiceStatus
    file_path: Optional[str] = None
    file_name: Optional[str] = None
    file_size_bytes: Optional[int] = None
    content_type: Optional[str] = None
    file_hash: Optional[str] = None
    subtotal: Optional[float] = None
    total_discount: Optional[float] = None
    total_tax: Optional[float] = None
    round_off: Optional[float] = None
    total_amount: Optional[float] = None
    items: list[PurchaseInvoiceLineItem] = Field(default_factory=list)
    notes: Optional[str] = None
    raw_ocr_text: Optional[str] = None
    raw_ocr_text_truncated: bool = False
    ocr_field_metadata: dict[str, OCRFieldMetadata] = Field(default_factory=dict)
    ocr_review_required_fields: list[str] = Field(default_factory=list)
    ocr_confidence_overall: Optional[float] = None
    error_message: Optional[str] = None
    ocr_cleanup_error: Optional[str] = None
    ocr_error_code: Optional[str] = None
    ocr_retryable: Optional[bool] = None
    ocr_provider_used: Optional[str] = None
    created_by: Optional[str] = None
    confirmed_by: Optional[str] = None
    confirmed_at: Optional[datetime] = None
    stock_posted_at: Optional[datetime] = None
    created_at: datetime
    updated_at: datetime


class PurchaseInvoiceUploadResponse(BaseModel):
    """Response returned upon successful file upload and record creation."""
    invoice_id: str
    store_id: str
    file_name: str
    file_size_bytes: int
    content_type: str
    file_hash: str
    status: InvoiceStatus
    preview_url: str
    is_duplicate: bool = False
    warning: Optional[str] = None
    created_at: datetime



class PurchaseInvoiceSummaryResponse(BaseModel):
    """Brief summary item for invoice history listing."""
    id: str
    store_id: str
    supplier_name: Optional[str] = None
    invoice_number: Optional[str] = None
    invoice_date: Optional[date] = None
    status: InvoiceStatus
    total_amount: Optional[float] = None
    total_items: int
    unmatched_items: int
    file_name: Optional[str] = None
    created_at: datetime
    confirmed_at: Optional[datetime] = None


class PurchaseInvoiceListResponse(BaseModel):
    """Paginated list of purchase invoices."""
    items: list[PurchaseInvoiceSummaryResponse]
    total_count: int
    page: int
    page_size: int


class PurchaseInvoiceParseTestRequest(BaseModel):
    """Request payload for testing invoice parse logic without database writes."""
    raw_text: str = Field(..., min_length=1, description="Raw OCR text to parse")
    fallback_only: bool = Field(default=False, description="Force use of local rule-based fallback parser")


class PurchaseInvoiceParseTestResponse(BaseModel):
    """Response returned from invoice parse logic test endpoint."""
    parsed_data: dict[str, Any]
    validation: PurchaseInvoiceValidationResult
