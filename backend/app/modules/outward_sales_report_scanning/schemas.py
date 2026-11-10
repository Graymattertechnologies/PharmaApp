"""Pydantic schemas for Module 8: Outward Sales Report Scanning."""

from enum import Enum
from typing import Any, List, Optional
from pydantic import BaseModel, Field

from app.core.audit import now_utc_iso


class MatchConfidence(str, Enum):
    HIGH = "HIGH"
    MEDIUM = "MEDIUM"
    LOW = "LOW"
    UNMATCHED = "UNMATCHED"


class MatchType(str, Enum):
    EXACT_ID = "EXACT_ID"
    EXACT_NAME = "EXACT_NAME"
    FUZZY_NAME = "FUZZY_NAME"
    MANUAL = "MANUAL"
    UNMATCHED = "UNMATCHED"


class ReportStatus(str, Enum):
    PENDING_REVIEW = "PENDING_REVIEW"
    POSTED = "POSTED"
    REJECTED = "REJECTED"


class SalesLineExtracted(BaseModel):
    line_number: int
    raw_text: str
    medicine_name: str
    quantity: int
    unit: str = "tablet"
    batch_number: Optional[str] = None
    rate: Optional[float] = None


class SalesLineResolved(BaseModel):
    line_number: int
    raw_text: str
    medicine_name: str
    generic_name: Optional[str] = None
    matched_product_id: Optional[str] = None
    product_id: Optional[str] = None
    matched_brand_name: Optional[str] = None
    matched_strength: Optional[str] = None
    confidence: MatchConfidence = MatchConfidence.UNMATCHED
    match_type: MatchType = MatchType.UNMATCHED
    quantity_entered: int
    unit_entered: str = "tablet"
    base_unit: str = "tablet"
    converted_base_quantity: int
    batch_number: Optional[str] = None
    batch_id: Optional[str] = None
    rate: Optional[float] = None
    is_manually_resolved: bool = False
    store_id: str = "main_store"
    created_by: str = "ocr_scanner"
    created_date: str = Field(default_factory=now_utc_iso)
    modified_by: Optional[str] = None
    modified_date: Optional[str] = None
    is_deleted: bool = False

    def model_post_init(self, __context: Any) -> None:
        if self.matched_product_id and not self.product_id:
            self.product_id = self.matched_product_id
        elif self.product_id and not self.matched_product_id:
            self.matched_product_id = self.product_id
        if self.batch_number and not self.batch_id:
            self.batch_id = self.batch_number
        elif self.batch_id and not self.batch_number:
            self.batch_number = self.batch_id


class StockDeductionPreview(BaseModel):
    product_id: str
    medicine_name: str
    total_deduction_base_units: int
    batch_allocated: Optional[str] = None
    current_stock: int
    remaining_stock: int
    is_sufficient: bool = True


class SalesReportUploadRequest(BaseModel):
    file_name: str
    file_size_bytes: Optional[int] = None
    report_reference: str = Field(description="Unique reference, e.g. REPORT-2026-10-13")
    report_date: str = Field(description="YYYY-MM-DD")
    scenario: Optional[str] = Field(default="standard", description="OCR scenario simulation: standard, messy, loose_units")
    store_id: str = Field(default="main_store", description="Store ID")
    created_by: str = Field(default="operator", description="Author identifier")


class SalesReportUpdateLinesRequest(BaseModel):
    lines: List[SalesLineResolved]
    modified_by: str = Field(default="pharmacist", description="Editor identity for audit logging")


class SalesReportOut(BaseModel):
    id: str
    store_id: str = "main_store"
    report_reference: str
    report_date: str
    file_name: str
    status: ReportStatus
    total_lines: int
    resolved_lines: int
    unresolved_lines: int
    total_quantity_deducted: int
    lines: List[SalesLineResolved]
    deductions_preview: List[StockDeductionPreview] = Field(default_factory=list)
    created_at: str
    created_by: str = "operator"
    created_date: Optional[str] = None
    modified_by: Optional[str] = None
    modified_date: Optional[str] = None
    is_deleted: bool = False
    posted_at: Optional[str] = None
    posted_by: Optional[str] = None

    def model_post_init(self, __context: Any) -> None:
        if not self.created_date:
            self.created_date = self.created_at


class ConfirmAndPostResponse(BaseModel):
    report_id: str
    status: ReportStatus
    receipt_reference: Optional[str] = "SR-1012"
    items_deducted: Optional[int] = 12
    total_items_posted: int
    total_stock_deducted: int
    stock_movement_ids: List[str]
    posted_at: Optional[str] = None
    message: str


class AuditLogOut(BaseModel):
    audit_id: str
    report_id: str
    action: str
    performed_by: str
    performed_at: str
    store_id: str = "main_store"
    details: Optional[str] = None
    previous_state: Optional[dict[str, Any]] = None
    new_state: Optional[dict[str, Any]] = None


class SoftDeleteResponse(BaseModel):
    report_id: str
    is_deleted: bool
    modified_by: str
    modified_date: str
    message: str
