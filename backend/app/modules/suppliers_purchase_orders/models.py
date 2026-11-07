"""Domain models and audit structure for Module 4: Suppliers, Purchase Orders & Goods Receipt.

Follows modular-monolith architecture rules:
- Soft deletion only (is_deleted: bool = False).
- Full audit tracking (store_id, created_by, created_date, modified_by, modified_date, is_deleted).
- Product and batch linking on purchase-order items.
"""

from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


@dataclass
class AuditFields:
    store_id: str
    created_by: str = "system"
    created_date: datetime = field(default_factory=now_utc)
    modified_by: str = "system"
    modified_date: datetime = field(default_factory=now_utc)
    is_deleted: bool = False

    def to_dict(self) -> Dict[str, Any]:
        return {
            "store_id": self.store_id,
            "created_by": self.created_by,
            "created_date": self.created_date.isoformat() if isinstance(self.created_date, datetime) else self.created_date,
            "modified_by": self.modified_by,
            "modified_date": self.modified_date.isoformat() if isinstance(self.modified_date, datetime) else self.modified_date,
            "is_deleted": self.is_deleted,
        }


@dataclass
class SupplierModel:
    id: str
    code: str
    name: str
    phone: str
    contact_person: Optional[str] = None
    email: Optional[str] = None
    address: Optional[str] = None
    city: Optional[str] = None
    gst_number: Optional[str] = None
    payment_terms: str = "Net 30"
    notes: Optional[str] = None
    active: bool = True
    audit: AuditFields = field(default_factory=lambda: AuditFields(store_id="default"))


@dataclass
class POLineItemModel:
    product_id: str
    product_name: str
    ordered_quantity: int
    unit_rate_paise: int
    unit: str = "strip"
    received_quantity: int = 0
    line_total_paise: int = 0
    batch_id: Optional[str] = None

    def recalculate(self) -> None:
        self.line_total_paise = self.ordered_quantity * self.unit_rate_paise

    def to_dict(self) -> Dict[str, Any]:
        return {
            "product_id": self.product_id,
            "product_name": self.product_name,
            "ordered_quantity": self.ordered_quantity,
            "received_quantity": self.received_quantity,
            "unit": self.unit,
            "unit_rate_paise": self.unit_rate_paise,
            "line_total_paise": self.line_total_paise,
            "batch_id": self.batch_id,
        }


@dataclass
class PurchaseOrderModel:
    id: str
    po_number: str
    supplier_id: str
    supplier_name: str
    status: str  # Draft, Sent, Partially Received, Received, Cancelled
    items: List[POLineItemModel]
    total_ordered_units: int
    total_received_units: int
    estimated_total_paise: int
    notes: Optional[str] = None
    sent_at: Optional[datetime] = None
    audit: AuditFields = field(default_factory=lambda: AuditFields(store_id="default"))


@dataclass
class POAuditHistoryModel:
    id: str
    po_id: str
    store_id: str
    action: str  # CREATED, UPDATED, STATUS_CHANGED, ITEM_ADDED, ITEM_UPDATED, ITEM_REMOVED, RECEIPT_RECORDED, CANCELLED
    previous_state: Optional[Dict[str, Any]]
    new_state: Optional[Dict[str, Any]]
    performed_by: str
    timestamp: datetime = field(default_factory=now_utc)
    notes: Optional[str] = None

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "po_id": self.po_id,
            "store_id": self.store_id,
            "action": self.action,
            "previous_state": self.previous_state,
            "new_state": self.new_state,
            "performed_by": self.performed_by,
            "timestamp": self.timestamp.isoformat() if isinstance(self.timestamp, datetime) else self.timestamp,
            "notes": self.notes,
        }


@dataclass
class ReceiptLineItemModel:
    product_id: str
    product_name: str
    received_now: int
    damaged_or_short: int
    batch_number: str
    expiry_date: str
    unit: str = "strip"
    damage_reason: Optional[str] = None
    batch_id: Optional[str] = None


@dataclass
class GoodsReceiptModel:
    id: str
    receipt_number: str
    po_id: str
    po_number: str
    verified_by: str
    items_received: List[ReceiptLineItemModel]
    stock_movements: List[Dict[str, Any]]
    po_status_after_receipt: str
    invoice_number: Optional[str] = None
    invoice_date: Optional[str] = None
    notes: Optional[str] = None
    audit: AuditFields = field(default_factory=lambda: AuditFields(store_id="default"))

