"""Domain models and enums for Module 4: Purchase Invoice Scanning & Inward."""

from datetime import date, datetime
from enum import Enum
from typing import Any, Optional
import uuid

from pydantic import BaseModel, Field, field_validator, model_validator


class InvoiceStatus(str, Enum):
    """Lifecycle statuses for a purchase invoice."""
    UPLOADED = "UPLOADED"                          # Invoice file uploaded, awaiting OCR
    PROCESSING = "PROCESSING"                      # OCR extraction in progress
    REVIEW_REQUIRED = "REVIEW_REQUIRED"            # OCR draft generated, awaiting user review
    READY_FOR_CONFIRMATION = "READY_FOR_CONFIRMATION"  # Reviewed and validated, ready to confirm
    CONFIRMED = "CONFIRMED"                        # Purchase confirmed, stock movements posted
    FAILED = "FAILED"                              # Processing or OCR failed; can be retried


class OCRFieldMetadata(BaseModel):
    """Metadata tracking OCR extraction confidence and user adjustments."""
    raw_value: Optional[str] = None
    confidence: Optional[float] = Field(default=None, ge=0.0, le=1.0)
    is_user_modified: bool = False


class PurchaseInvoiceLineItem(BaseModel):
    """Represents a single medicine/item line in the purchase invoice."""
    line_id: str = Field(default_factory=lambda: f"PITEM-{uuid.uuid4().hex[:10].upper()}")
    raw_medicine_name: Optional[str] = Field(default=None, description="Raw medicine text extracted by OCR")
    product_id: Optional[str] = Field(default=None, description="Matched Catalogue product ID (Module 2)")
    product_name: Optional[str] = Field(default=None, description="Verified medicine name")

    batch_number: Optional[str] = Field(default=None, description="Batch or Lot number")
    expiry_date: Optional[str] = Field(default=None, description="Expiry date in YYYY-MM or YYYY-MM-DD format")

    quantity: Optional[float] = Field(default=None, gt=0, description="Purchased package quantity")
    free_quantity: Optional[float] = Field(default=0.0, ge=0.0, description="Free / promotional quantity")
    unit: Optional[str] = Field(default=None, description="Packaging unit (e.g., box, strip, vial, bottle)")
    pack_size: Optional[float] = Field(default=None, gt=0, description="Conversion multiplier to base units (e.g. 10 tablets/strip)")
    base_quantity: Optional[float] = Field(default=None, ge=0, description="Calculated base units (quantity * pack_size)")

    unit_cost_price: Optional[float] = Field(default=None, ge=0, description="Purchase price per unit before tax and discount")
    purchase_rate: Optional[float] = Field(default=None, ge=0, description="Purchase rate per unit (alias for unit_cost_price)")
    mrp: Optional[float] = Field(default=None, ge=0, description="Maximum Retail Price printed on package")
    discount_percent: Optional[float] = Field(default=None, ge=0.0, le=100.0, description="Line discount percentage")
    discount_amount: Optional[float] = Field(default=None, ge=0, description="Monetary discount on line")

    tax_rate: Optional[float] = Field(default=None, ge=0.0, le=100.0, description="GST rate percentage (e.g. 0, 5, 12, 18)")
    tax_amount: Optional[float] = Field(default=None, ge=0, description="GST monetary amount on line")
    line_total: Optional[float] = Field(default=None, ge=0, description="Net line total after discount and tax")

    hsn_code: Optional[str] = Field(default=None, description="HSN code as printed on the invoice")
    is_matched: bool = Field(default=False, description="True if linked to a valid catalogue product")
    is_user_modified: bool = Field(default=False, description="True if edited by pharmacist during review")
    ocr_confidence: Optional[float] = Field(default=None, ge=0.0, le=1.0)
    ocr_field_metadata: dict[str, OCRFieldMetadata] = Field(default_factory=dict)

    @model_validator(mode="before")
    @classmethod
    def sync_rate_and_qty_aliases(cls, data: Any) -> Any:
        if isinstance(data, dict):
            rate = data.get("purchase_rate") if data.get("purchase_rate") is not None else data.get("unit_cost_price")
            if rate is not None:
                data["unit_cost_price"] = rate
                data["purchase_rate"] = rate
            qty = data.get("quantity") if data.get("quantity") is not None else data.get("received_quantity")
            if qty is not None:
                data["quantity"] = qty
                data["received_quantity"] = qty
        return data

    @field_validator("batch_number", mode="before")
    @classmethod
    def clean_batch(cls, v: Any) -> Optional[str]:
        if v is None:
            return None
        cleaned = str(v).strip().upper()
        if not cleaned:
            return None
        return cleaned

    @field_validator("raw_medicine_name", "unit", mode="before")
    @classmethod
    def clean_text_fields(cls, v: Any) -> Optional[str]:
        if v is None:
            return None
        cleaned = str(v).strip()
        if not cleaned:
            return None
        return cleaned

    @field_validator("expiry_date")
    @classmethod
    def validate_expiry_format(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            return None

        import re
        # 1. YYYY-MM or YYYY-MM-DD (e.g., 2027-05 or 2027-05-31)
        m = re.match(r"^(\d{4})[-/.](\d{1,2})(?:[-/.](\d{1,2}))?$", cleaned)
        if m:
            year = int(m.group(1))
            month = int(m.group(2))
            day = int(m.group(3)) if m.group(3) else None
        else:
            # 2. DD-MM-YYYY or DD/MM/YYYY (e.g. 31/05/2027)
            m = re.match(r"^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$", cleaned)
            if m:
                day = int(m.group(1))
                month = int(m.group(2))
                year = int(m.group(3))
            else:
                # 3. MM/YYYY or MM-YYYY or MM/YY or MM-YY (e.g. 05/27 or 05/2027)
                m = re.match(r"^(\d{1,2})[-/.](\d{2,4})$", cleaned)
                if m:
                    month = int(m.group(1))
                    y_raw = int(m.group(2))
                    year = (2000 + y_raw) if y_raw < 100 else y_raw
                    day = None
                else:
                    raise ValueError("Expiry date must be in YYYY-MM or YYYY-MM-DD format (or MM/YY)")

        if year < 2000 or year > 2100:
            raise ValueError(f"Expiry year {year} out of valid range (2000-2100)")
        if month < 1 or month > 12:
            raise ValueError(f"Expiry month {month} must be between 01 and 12")
        if day is not None and (day < 1 or day > 31):
            raise ValueError(f"Expiry day {day} must be between 01 and 31")

        if day is not None:
            return f"{year:04d}-{month:02d}-{day:02d}"
        return f"{year:04d}-{month:02d}"

    @model_validator(mode="after")
    def calculate_totals_and_base_qty(self) -> "PurchaseInvoiceLineItem":
        if self.ocr_field_metadata or self.is_user_modified:
            return self

        if (
            self.base_quantity is None or self.base_quantity <= 0
        ) and self.quantity is not None and self.pack_size is not None:
            self.base_quantity = round(self.quantity * self.pack_size, 2)

        gross = (
            self.quantity * self.unit_cost_price
            if self.quantity is not None and self.unit_cost_price is not None
            else None
        )
        if gross is not None and self.discount_amount is None:
            self.discount_amount = 0.0
        if (
            gross is not None
            and self.discount_percent is not None
            and self.discount_percent > 0
            and self.discount_amount in (None, 0.0)
        ):
            self.discount_amount = round(gross * (self.discount_percent / 100.0), 2)

        taxable = (
            max(0.0, gross - self.discount_amount)
            if gross is not None and self.discount_amount is not None
            else None
        )
        if taxable is not None and self.tax_amount is None and not self.tax_rate:
            self.tax_amount = 0.0
        if (
            taxable is not None
            and self.tax_rate is not None
            and self.tax_rate > 0
            and self.tax_amount in (None, 0.0)
        ):
            self.tax_amount = round(taxable * (self.tax_rate / 100.0), 2)

        if (
            taxable is not None
            and self.tax_amount is not None
            and self.line_total in (None, 0.0)
        ):
            self.line_total = round(taxable + self.tax_amount, 2)

        if (
            self.mrp is not None
            and self.mrp > 0
            and self.unit_cost_price is not None
            and self.unit_cost_price > 0
            and self.mrp < self.unit_cost_price
        ):
            raise ValueError(f"MRP ({self.mrp}) cannot be less than purchase cost price ({self.unit_cost_price})")

        return self


class PurchaseInvoice(BaseModel):
    """Authoritative document schema for a Purchase Invoice."""
    id: str = Field(default_factory=lambda: f"PINV-{datetime.now().year}-{uuid.uuid4().hex[:6].upper()}")
    store_id: str = Field(..., min_length=1, description="Store tenant identifier")
    
    # Supplier metadata
    supplier_id: Optional[str] = Field(default=None, description="Linked Supplier ID (Module 3)")
    supplier_name: Optional[str] = Field(default=None, description="Supplier or distributor business name")
    supplier_gstin: Optional[str] = Field(default=None, description="Supplier GSTIN")
    po_id: Optional[str] = Field(default=None, description="Purchase order reference foreign key")
    
    # Invoice metadata
    invoice_number: Optional[str] = Field(default=None, description="Supplier's invoice or bill number")
    invoice_date: Optional[date] = Field(
        default=None,
        description="Date printed on the invoice; remains unset until confirmed from the document",
    )
    status: InvoiceStatus = Field(default=InvoiceStatus.UPLOADED)
    
    # File tracking
    file_path: Optional[str] = Field(default=None, description="Relative storage path of invoice document")
    file_name: Optional[str] = Field(default=None, description="Original uploaded filename")
    file_size_bytes: Optional[int] = Field(default=None, ge=0)
    content_type: Optional[str] = Field(default=None, description="MIME type of document (pdf/jpeg/png)")
    file_hash: Optional[str] = Field(default=None, description="SHA-256 hash of invoice file for duplicate detection")
    
    # Financial totals
    subtotal: Optional[float] = Field(default=None, ge=0, description="Gross subtotal before tax and discount")
    total_discount: Optional[float] = Field(default=None, ge=0, description="Total discount across all lines")
    total_tax: Optional[float] = Field(default=None, ge=0, description="Total GST across all lines")
    round_off: Optional[float] = Field(
        default=None,
        ge=-0.99,
        le=0.99,
        description="Rounding adjustment (-0.99 to +0.99)",
    )
    total_amount: Optional[float] = Field(default=None, ge=0, description="Net payable invoice total")
    
    # Line items
    items: list[PurchaseInvoiceLineItem] = Field(default_factory=list)
    
    # Audit & Lifecycle metadata
    notes: Optional[str] = None
    raw_ocr_payload: Optional[dict[str, Any]] = None
    raw_ocr_text: Optional[str] = None
    raw_ocr_text_truncated: bool = False
    ocr_field_metadata: dict[str, OCRFieldMetadata] = Field(default_factory=dict)
    ocr_review_required_fields: list[str] = Field(default_factory=list)
    ocr_confidence_overall: Optional[float] = Field(default=None, ge=0.0, le=1.0)
    error_message: Optional[str] = None
    ocr_processing_token: Optional[str] = None
    ocr_cleanup_error: Optional[str] = None
    ocr_error_code: Optional[str] = None
    ocr_retryable: Optional[bool] = None
    processing_started_at: Optional[datetime] = None
    processing_attempts: int = 0
    
    # Confirmation details
    idempotency_key: Optional[str] = Field(default=None, description="Key preventing duplicate confirmations")
    created_by: Optional[str] = Field(default=None, description="User ID who uploaded document")
    confirmed_by: Optional[str] = Field(default=None, description="User ID who reviewed and confirmed purchase")
    confirmed_at: Optional[datetime] = None
    stock_posted_at: Optional[datetime] = None
    
    created_at: datetime = Field(default_factory=lambda: datetime.now().astimezone())
    updated_at: datetime = Field(default_factory=lambda: datetime.now().astimezone())

    @field_validator("invoice_number")
    @classmethod
    def clean_invoice_number(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned or None

    @field_validator("supplier_name")
    @classmethod
    def clean_supplier_name(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned or None

    @model_validator(mode="after")
    def validate_totals_consistency(self) -> "PurchaseInvoice":
        if self.raw_ocr_payload is not None:
            return self

        if self.items:
            complete_item_amounts: list[tuple[float, float, float, float]] = []
            for item in self.items:
                if (
                    item.quantity is None
                    or item.unit_cost_price is None
                    or item.discount_amount is None
                    or item.tax_amount is None
                ):
                    return self
                complete_item_amounts.append(
                    (
                        item.quantity,
                        item.unit_cost_price,
                        item.discount_amount,
                        item.tax_amount,
                    )
                )

            if not complete_item_amounts:
                return self

            computed_subtotal = round(sum(quantity * cost for quantity, cost, _, _ in complete_item_amounts), 2)
            computed_discount = round(sum(discount for _, _, discount, _ in complete_item_amounts), 2)
            computed_tax = round(sum(tax for _, _, _, tax in complete_item_amounts), 2)
            computed_net = round(
                computed_subtotal
                - computed_discount
                + computed_tax
                + (self.round_off or 0.0),
                2,
            )
            
            if self.subtotal is None:
                self.subtotal = computed_subtotal
            if self.total_discount is None:
                self.total_discount = computed_discount
            if self.total_tax is None:
                self.total_tax = computed_tax
                
            # Floating point tolerance check (allow up to ₹1.00 discrepancy for vendor rounding)
            if self.total_amount is not None and abs(computed_net - self.total_amount) > 1.00:
                raise ValueError(
                    f"Document total_amount ({self.total_amount}) does not match computed line sum ({computed_net}) "
                    f"[Subtotal: {computed_subtotal}, Discount: {computed_discount}, Tax: {computed_tax}, RoundOff: {self.round_off}]"
                )
        return self
