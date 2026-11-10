"""Domain models and audit entities for Module 8: Outward Sales Report Scanning."""

from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from typing import Any, List, Optional

from app.core.audit import AuditAction, now_utc_iso


@dataclass
class SalesLineModel:
    """Line item representation within a scanned sales report draft."""

    line_number: int
    raw_text: str
    medicine_name: str
    quantity_entered: int
    converted_base_quantity: int
    store_id: str = "main_store"
    generic_name: Optional[str] = None
    product_id: Optional[str] = None
    matched_brand_name: Optional[str] = None
    matched_strength: Optional[str] = None
    confidence: str = "UNMATCHED"
    match_type: str = "UNMATCHED"
    unit_entered: str = "tablet"
    base_unit: str = "tablet"
    batch_id: Optional[str] = None
    rate: Optional[float] = None
    is_manually_resolved: bool = False
    created_by: str = "ocr_scanner"
    created_date: str = field(default_factory=now_utc_iso)
    modified_by: Optional[str] = None
    modified_date: Optional[str] = None
    is_deleted: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class SalesReportModel:
    """Outward Sales Report document with mandatory audit and soft-delete fields."""

    id: str
    report_reference: str
    report_date: str
    file_name: str
    status: str
    total_lines: int
    resolved_lines: int
    unresolved_lines: int
    total_quantity_deducted: int
    lines: List[SalesLineModel]
    store_id: str = "main_store"
    created_by: str = "operator"
    created_date: str = field(default_factory=now_utc_iso)
    modified_by: Optional[str] = None
    modified_date: Optional[str] = None
    is_deleted: bool = False
    posted_at: Optional[str] = None
    posted_by: Optional[str] = None
    stock_movement_ids: List[str] = field(default_factory=list)
    deductions_preview: List[dict[str, Any]] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        d["lines"] = [line if isinstance(line, dict) else line.to_dict() for line in self.lines]
        return d


@dataclass
class SalesReportAuditLogModel:
    """Immutable audit trail log record."""

    audit_id: str
    report_id: str
    action: AuditAction
    performed_by: str
    performed_at: str = field(default_factory=now_utc_iso)
    store_id: str = "main_store"
    details: Optional[str] = None
    previous_state: Optional[dict[str, Any]] = None
    new_state: Optional[dict[str, Any]] = None

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        if isinstance(self.action, AuditAction):
            d["action"] = self.action.value
        return d

