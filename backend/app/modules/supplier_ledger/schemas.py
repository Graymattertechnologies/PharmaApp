"""Pydantic schemas for the Supplier Ledger module.

All monetary values use Decimal (quantized to 2 decimal places) to avoid
floating-point rounding drift in financial accounting.
"""

from __future__ import annotations

from datetime import date, datetime
from decimal import Decimal, ROUND_HALF_UP
from enum import Enum
from typing import List, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator


TWO_PLACES = Decimal("0.01")


def quantize_money(value: Decimal | int | str | float) -> Decimal:
    """Convert any numeric input safely via string to Decimal(0.01)."""
    if isinstance(value, Decimal):
        d = value
    else:
        d = Decimal(str(value))
    return d.quantize(TWO_PLACES, rounding=ROUND_HALF_UP)


class PaymentType(str, Enum):
    INVOICE_PAYMENT = "INVOICE_PAYMENT"
    GENERAL_PAYMENT = "GENERAL_PAYMENT"
    ADVANCE_PAYMENT = "ADVANCE_PAYMENT"


class PaymentMode(str, Enum):
    CASH = "CASH"
    UPI = "UPI"
    BANK_TRANSFER = "BANK_TRANSFER"
    CHEQUE = "CHEQUE"
    CARD = "CARD"
    OTHER = "OTHER"


class OpeningBalanceType(str, Enum):
    OPENING_PAYABLE = "OPENING_PAYABLE"
    OPENING_ADVANCE = "OPENING_ADVANCE"


class PayableInvoiceStatus(str, Enum):
    UNPAID = "UNPAID"
    PARTIALLY_PAID = "PARTIALLY_PAID"
    PAID = "PAID"
    REVERSED = "REVERSED"


class SupplierLedgerFilter(str, Enum):
    ALL = "all"
    OUTSTANDING = "outstanding"
    ADVANCE = "advance"
    OVERDUE = "overdue"
    ZERO = "zero"


class SupplierPayableInvoiceOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    store_id: str
    supplier_id: str
    supplier_name: str
    invoice_id: str
    inward_transaction_id: Optional[str] = None
    invoice_number: str
    invoice_date: date
    due_date: Optional[date] = None
    payable_amount: Decimal
    allocated_amount: Decimal
    outstanding_amount: Decimal
    status: str
    is_overdue: bool = False
    days_overdue: int = 0
    notes: Optional[str] = None
    created_by: str
    created_at: datetime


class PaymentAllocationInput(BaseModel):
    payable_invoice_id: str = Field(..., min_length=1, max_length=64)
    allocated_amount: Decimal = Field(..., gt=Decimal("0"))

    @field_validator("allocated_amount", mode="before")
    @classmethod
    def _quantize(cls, v):
        return quantize_money(v)


class AllocationSuggestionItem(BaseModel):
    payable_invoice_id: str
    invoice_id: str
    invoice_number: str
    invoice_date: date
    due_date: Optional[date] = None
    payable_amount: Decimal
    already_allocated: Decimal
    outstanding_amount: Decimal
    suggested_allocation: Decimal
    is_overdue: bool = False


class AllocationSuggestionRequest(BaseModel):
    amount: Decimal = Field(..., gt=Decimal("0"))

    @field_validator("amount", mode="before")
    @classmethod
    def _quantize(cls, v):
        return quantize_money(v)


class AllocationSuggestionResponse(BaseModel):
    supplier_id: str
    payment_amount: Decimal
    total_suggested_allocation: Decimal
    remaining_unallocated: Decimal
    suggestions: List[AllocationSuggestionItem]


class SupplierPaymentCreate(BaseModel):
    payment_type: PaymentType = PaymentType.INVOICE_PAYMENT
    payment_date: date
    amount: Decimal = Field(..., gt=Decimal("0"))
    payment_mode: PaymentMode = PaymentMode.BANK_TRANSFER
    reference_number: Optional[str] = Field(default=None, max_length=128)
    notes: Optional[str] = Field(default=None, max_length=1000)
    allocations: List[PaymentAllocationInput] = Field(default_factory=list)
    retain_excess_as_advance: bool = True
    confirm_as_advance: bool = False
    idempotency_key: Optional[str] = Field(default=None, max_length=128)
    supplier_name: Optional[str] = Field(default=None, max_length=255)

    @field_validator("amount", mode="before")
    @classmethod
    def _quantize(cls, v):
        return quantize_money(v)


class PaymentAllocationOut(BaseModel):
    id: str
    payment_id: Optional[str] = None
    opening_balance_id: Optional[str] = None
    payable_invoice_id: str
    invoice_number: Optional[str] = None
    allocated_amount: Decimal
    allocation_date: date
    status: str
    created_by: str
    created_at: datetime


class SupplierPaymentOut(BaseModel):
    id: str
    store_id: str
    supplier_id: str
    supplier_name: str
    payment_type: str
    payment_date: date
    amount: Decimal
    allocated_amount: Decimal
    unallocated_amount: Decimal
    advance_retained_amount: Decimal
    payment_mode: str
    reference_number: Optional[str] = None
    notes: Optional[str] = None
    status: str
    reversed_at: Optional[datetime] = None
    reversed_by: Optional[str] = None
    reversal_reason: Optional[str] = None
    idempotency_key: Optional[str] = None
    created_by: str
    created_at: datetime
    allocations: List[PaymentAllocationOut] = Field(default_factory=list)


class AllocatePaymentRequest(BaseModel):
    allocation_date: Optional[date] = None
    allocations: List[PaymentAllocationInput] = Field(..., min_length=1)


class PaymentReversalRequest(BaseModel):
    reason: str = Field(..., min_length=3, max_length=500)


class OpeningBalanceCreate(BaseModel):
    balance_type: OpeningBalanceType
    amount: Decimal = Field(..., gt=Decimal("0"))
    effective_date: date
    reference_number: Optional[str] = Field(default=None, max_length=128)
    description: Optional[str] = Field(default=None, max_length=500)
    notes: Optional[str] = Field(default=None, max_length=1000)
    supplier_name: Optional[str] = Field(default=None, max_length=255)

    @field_validator("amount", mode="before")
    @classmethod
    def _quantize(cls, v):
        return quantize_money(v)


class OpeningBalanceOut(BaseModel):
    id: str
    store_id: str
    supplier_id: str
    supplier_name: str
    balance_type: str
    amount: Decimal
    allocated_amount: Decimal
    remaining_amount: Decimal
    effective_date: date
    reference_number: Optional[str] = None
    description: Optional[str] = None
    notes: Optional[str] = None
    status: str
    reversed_at: Optional[datetime] = None
    reversed_by: Optional[str] = None
    reversal_reason: Optional[str] = None
    created_by: str
    created_at: datetime


class OpeningBalanceReversalRequest(BaseModel):
    reason: str = Field(..., min_length=3, max_length=500)


class FinancialAdjustmentCreate(BaseModel):
    entry_date: date
    direction: str = Field(..., pattern="^(DEBIT|CREDIT)$")
    amount: Decimal = Field(..., gt=Decimal("0"))
    reference_number: Optional[str] = Field(default=None, max_length=128)
    description: str = Field(..., min_length=3, max_length=500)
    idempotency_key: Optional[str] = Field(default=None, max_length=128)

    @field_validator("amount", mode="before")
    @classmethod
    def _quantize(cls, v):
        return quantize_money(v)


class LedgerEntryOut(BaseModel):
    id: str
    seq_no: int
    store_id: str
    supplier_id: str
    transaction_type: str
    entry_date: date
    reference_number: Optional[str] = None
    debit_amount: Decimal
    credit_amount: Decimal
    running_balance: Decimal
    description: str
    source_type: Optional[str] = None
    source_id: Optional[str] = None
    created_by: str
    created_at: datetime


class SupplierLedgerSummary(BaseModel):
    supplier_id: str
    supplier_name: str
    phone: Optional[str] = None
    supplier_code: Optional[str] = None
    opening_payable: Decimal = Decimal("0.00")
    opening_advance: Decimal = Decimal("0.00")
    total_purchases: Decimal = Decimal("0.00")
    total_payments: Decimal = Decimal("0.00")
    gross_outstanding_payable: Decimal = Decimal("0.00")
    available_advance: Decimal = Decimal("0.00")
    net_supplier_position: Decimal = Decimal("0.00")
    overdue_amount: Decimal = Decimal("0.00")
    unpaid_invoice_count: int = 0
    overdue_invoice_count: int = 0


class CentralSupplierLedgerResponse(BaseModel):
    store_id: str
    filter: str
    search: Optional[str] = None
    supplier_count: int
    total_purchases: Decimal
    total_payments: Decimal
    total_gross_outstanding: Decimal
    total_available_advance: Decimal
    total_net_payable: Decimal
    total_overdue: Decimal
    suppliers: List[SupplierLedgerSummary]


class SupplierStatementResponse(BaseModel):
    store_id: str
    supplier_id: str
    supplier_name: str
    phone: Optional[str] = None
    from_date: Optional[date] = None
    to_date: Optional[date] = None
    opening_balance: Decimal
    closing_balance: Decimal
    summary: SupplierLedgerSummary
    entries: List[LedgerEntryOut]
    outstanding_invoices: List[SupplierPayableInvoiceOut]
    payments: List[SupplierPaymentOut]
    opening_balances: List[OpeningBalanceOut]
