"""Pydantic schemas for Module 4: Supplier Management, Purchase Orders & Goods Receipt.

Includes:
- Full audit fields: store_id, created_by, created_date, modified_by, modified_date, is_deleted
- Product & batch linking on purchase-order items
- Strict status validation
- Pagination and filter support
"""

from datetime import date, datetime, timezone
from enum import Enum
from typing import Any, Dict, List, Optional
from pydantic import BaseModel, Field, computed_field, field_validator, model_validator


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


class PurchaseOrderStatus(str, Enum):
    DRAFT = "Draft"
    SENT = "Sent"
    PARTIALLY_RECEIVED = "Partially Received"
    RECEIVED = "Received"
    CANCELLED = "Cancelled"


# --- AUDIT SCHEMAS ---

class AuditFieldsOut(BaseModel):
    store_id: str
    created_by: str = "system"
    created_date: datetime = Field(default_factory=_utc_now)
    modified_by: str = "system"
    modified_date: datetime = Field(default_factory=_utc_now)
    is_deleted: bool = False


# --- SUPPLIER SCHEMAS ---

class SupplierBase(BaseModel):
    name: str = Field(..., min_length=2, max_length=120, description="Supplier / distributor business name")
    contact_person: Optional[str] = Field(None, max_length=80, description="Primary representative")
    phone: str = Field(..., min_length=10, max_length=15, description="Contact phone number")
    email: Optional[str] = Field(None, max_length=120)
    address: Optional[str] = Field(None, max_length=255)
    city: Optional[str] = Field(None, max_length=100)
    gst_number: Optional[str] = Field(None, max_length=30)
    payment_terms: str = Field("Net 30", max_length=50, description="e.g. Net 15, Net 30, Immediate")
    notes: Optional[str] = Field(None, max_length=500)


class SupplierCreate(SupplierBase):
    code: Optional[str] = Field(None, description="Optional custom code; auto-generated if blank (SUP-000001)")
    created_by: Optional[str] = Field("pharmacist", description="User creating the record")


class SupplierUpdate(BaseModel):
    name: Optional[str] = Field(None, min_length=2, max_length=120)
    contact_person: Optional[str] = Field(None, max_length=80)
    phone: Optional[str] = Field(None, min_length=10, max_length=15)
    email: Optional[str] = None
    address: Optional[str] = None
    city: Optional[str] = None
    gst_number: Optional[str] = None
    payment_terms: Optional[str] = None
    notes: Optional[str] = None
    active: Optional[bool] = None
    modified_by: Optional[str] = Field("pharmacist", description="User updating the record")


class SupplierOut(SupplierBase):
    id: str
    store_id: str
    # Suppliers added from a bill have no phone yet; one blank phone must not
    # break the whole supplier list. New and edited suppliers still need one.
    phone: str = Field("", max_length=15)
    code: str
    active: bool = True
    created_by: str = "system"
    created_date: datetime = Field(default_factory=_utc_now)
    modified_by: str = "system"
    modified_date: datetime = Field(default_factory=_utc_now)
    is_deleted: bool = False

    @model_validator(mode="before")
    @classmethod
    def _sync_audit_dates(cls, data: Any) -> Any:
        if isinstance(data, dict):
            d = dict(data)
            if "created_date" not in d and "created_at" in d:
                d["created_date"] = d["created_at"]
            if "modified_date" not in d and "updated_at" in d:
                d["modified_date"] = d["updated_at"]
            return d
        return data

    @computed_field
    @property
    def created_at(self) -> datetime:
        return self.created_date

    @computed_field
    @property
    def updated_at(self) -> datetime:
        return self.modified_date


# --- PURCHASE ORDER SCHEMAS ---

class POLineItemInput(BaseModel):
    product_id: str = Field(..., min_length=1, description="Catalogue product ID (e.g. MED-000101)")
    product_name: str = Field(..., min_length=1, description="Trade name")
    ordered_quantity: int = Field(..., gt=0, description="Quantity in purchase units (packs/strips/units)")
    unit: str = Field("strip", description="Unit of measurement")
    unit_rate_paise: int = Field(..., ge=0, description="Rate per unit in paise (e.g. 3250 for Rs 32.50)")
    batch_id: Optional[str] = Field(None, description="Optional batch ID reference")


class POLineItemUpdate(BaseModel):
    product_name: Optional[str] = None
    ordered_quantity: Optional[int] = Field(None, gt=0)
    unit: Optional[str] = None
    unit_rate_paise: Optional[int] = Field(None, ge=0)
    batch_id: Optional[str] = None


class POLineItem(POLineItemInput):
    received_quantity: int = Field(0, ge=0)
    line_total_paise: int = Field(0, ge=0)


class PurchaseOrderCreate(BaseModel):
    supplier_id: str = Field(..., min_length=1, description="ID of active supplier")
    items: List[POLineItemInput] = Field(..., min_length=1, description="At least one medicine item required")
    notes: Optional[str] = Field(None, max_length=500)
    expected_delivery_date: Optional[date] = Field(None, description="When the supplier should deliver")
    created_by: Optional[str] = Field("pharmacist", description="User creating the PO")


class PurchaseOrderUpdate(BaseModel):
    supplier_id: Optional[str] = None
    items: Optional[List[POLineItemInput]] = None
    notes: Optional[str] = None
    expected_delivery_date: Optional[date] = None
    modified_by: Optional[str] = Field("pharmacist", description="User modifying the PO")


class PurchaseOrderStatusUpdate(BaseModel):
    status: PurchaseOrderStatus
    notes: Optional[str] = None
    modified_by: Optional[str] = Field("pharmacist", description="User modifying the status")


class PurchaseOrderOut(BaseModel):
    id: str
    store_id: str
    po_number: str
    supplier_id: str
    supplier_name: str
    status: PurchaseOrderStatus
    items: List[POLineItem]
    total_ordered_units: int
    total_received_units: int
    estimated_total_paise: int
    notes: Optional[str] = None
    expected_delivery_date: Optional[date] = None
    sent_at: Optional[datetime] = None
    created_by: str = "system"
    created_date: datetime = Field(default_factory=_utc_now)
    modified_by: str = "system"
    modified_date: datetime = Field(default_factory=_utc_now)
    is_deleted: bool = False

    @model_validator(mode="before")
    @classmethod
    def _sync_audit_dates(cls, data: Any) -> Any:
        if isinstance(data, dict):
            d = dict(data)
            if "created_date" not in d and "created_at" in d:
                d["created_date"] = d["created_at"]
            if "modified_date" not in d and "updated_at" in d:
                d["modified_date"] = d["updated_at"]
            return d
        return data

    @computed_field
    @property
    def created_at(self) -> datetime:
        return self.created_date

    @computed_field
    @property
    def updated_at(self) -> datetime:
        return self.modified_date


class PurchaseOrderListResponse(BaseModel):
    items: List[PurchaseOrderOut]
    total: int
    page: int
    page_size: int


# --- PO AUDIT HISTORY SCHEMAS ---

class POAuditRecordOut(BaseModel):
    id: str
    po_id: str
    store_id: str
    action: str
    previous_state: Optional[Dict[str, Any]] = None
    new_state: Optional[Dict[str, Any]] = None
    performed_by: str
    timestamp: datetime
    notes: Optional[str] = None


# --- GOODS RECEIPT SCHEMAS ---

class ReceiptLineItemInput(BaseModel):
    product_id: str = Field(..., min_length=1)
    product_name: str = Field(..., min_length=1)
    received_now: int = Field(..., ge=0, description="Physical count delivered in this shipment")
    damaged_or_short: int = Field(0, ge=0, description="Damaged or missing units")
    batch_number: str = Field(..., min_length=1, description="Physical batch printed on strip/box")
    expiry_date: str = Field(..., min_length=4, description="Expiry date YYYY-MM or YYYY-MM-DD")
    unit: Optional[str] = Field(None, description="When missing, the unit on the purchase order line")
    damage_reason: Optional[str] = None
    batch_id: Optional[str] = None

    @field_validator("damaged_or_short")
    @classmethod
    def validate_damage_less_than_received(cls, v: int, info) -> int:
        received = info.data.get("received_now", 0)
        if v > received:
            raise ValueError("Damaged/short quantity cannot exceed total received quantity")
        return v


class GoodsReceiptCreate(BaseModel):
    invoice_number: Optional[str] = Field(None, description="Supplier tax invoice number")
    invoice_date: Optional[date] = None
    items: List[ReceiptLineItemInput] = Field(..., min_length=1)
    verified_by: str = Field(..., min_length=2, description="Mandatory name of pharmacist who physically counted")
    notes: Optional[str] = None
    created_by: Optional[str] = Field("pharmacist", description="User recording receipt")


class StockTransactionRecord(BaseModel):
    transaction_id: str
    product_id: str
    product_name: str
    batch_number: str
    expiry_date: str
    quantity: int
    unit: str
    movement_type: str = "GOODS_RECEIPT_IN"


class GoodsReceiptOut(BaseModel):
    id: str
    store_id: str
    receipt_number: str
    po_id: str
    po_number: str
    invoice_number: Optional[str] = None
    invoice_date: Optional[date] = None
    verified_by: str
    items_received: List[ReceiptLineItemInput]
    stock_movements: List[StockTransactionRecord]
    po_status_after_receipt: PurchaseOrderStatus
    created_by: str = "system"
    created_date: datetime = Field(default_factory=_utc_now)
    modified_by: str = "system"
    modified_date: datetime = Field(default_factory=_utc_now)
    is_deleted: bool = False

    @model_validator(mode="before")
    @classmethod
    def _sync_audit_dates(cls, data: Any) -> Any:
        if isinstance(data, dict):
            d = dict(data)
            if "created_date" not in d and "created_at" in d:
                d["created_date"] = d["created_at"]
            if "modified_date" not in d and "updated_at" in d:
                d["modified_date"] = d["updated_at"]
            return d
        return data

    @computed_field
    @property
    def created_at(self) -> datetime:
        return self.created_date
