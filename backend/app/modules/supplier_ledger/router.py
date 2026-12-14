"""Supplier ledger API: balances, statements, payments, opening balances, reports.

Owners always work in their own shop; the super admin names one with
``storeId``, exactly like the suppliers and purchase-order routes.
"""

from __future__ import annotations

from datetime import date
from typing import Any, List, Optional

from fastapi import APIRouter, Depends, Header, Query, Response, status

from app.common.deps import get_db, require_roles
from app.common.store_scope import resolve_store_id
from app.db.postgres import get_pg_connection
from app.modules.supplier_ledger.schemas import (
    AllocatePaymentRequest,
    AllocationSuggestionRequest,
    AllocationSuggestionResponse,
    CentralSupplierLedgerResponse,
    FinancialAdjustmentCreate,
    LedgerEntryOut,
    OpeningBalanceCreate,
    OpeningBalanceOut,
    OpeningBalanceReversalRequest,
    PaymentReversalRequest,
    SupplierLedgerFilter,
    SupplierPayableInvoiceOut,
    SupplierPaymentCreate,
    SupplierPaymentOut,
    SupplierStatementResponse,
)
from app.modules.supplier_ledger.service import SupplierLedgerService
from app.core.errors import ApiError
from app.modules.supplier_ledger.tables import ensure_ledger_tables

router = APIRouter(prefix="/supplier-ledger", tags=["Supplier Ledger"])
owner_or_admin = require_roles("SUPER_ADMIN", "SHOP_OWNER")


async def _service(db: Any) -> SupplierLedgerService:
    pool = await get_pg_connection(db)
    await ensure_ledger_tables(pool)
    return SupplierLedgerService(pool)


async def _supplier_scope(
    db: Any, user: dict[str, Any], store_id: str | None, supplier_id: str
) -> str:
    """Resolve the shop and make sure the supplier belongs to it."""
    resolved = await resolve_store_id(db, user, store_id)
    pool = await get_pg_connection(db)
    found = await pool.fetchval(
        """SELECT 1 FROM app_documents
            WHERE collection = 'suppliers' AND document_id = $1
              AND payload->>'store_id' = $2""",
        supplier_id,
        resolved,
    )
    if not found:
        try:
            found = await pool.fetchval(
                "SELECT 1 FROM suppliers WHERE id::text = $1 AND store_id::text = $2",
                supplier_id,
                resolved,
            )
        except Exception:
            found = None
    if not found:
        raise ApiError(404, "SUPPLIER_NOT_FOUND", "Supplier not found")
    return resolved


def _actor(user: dict[str, Any]) -> str:
    return str(user.get("sub") or "owner")


@router.get("", response_model=CentralSupplierLedgerResponse)
async def list_central_supplier_ledger(
    filter: SupplierLedgerFilter = Query(default=SupplierLedgerFilter.ALL),
    search: Optional[str] = Query(default=None, max_length=120),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> CentralSupplierLedgerResponse:
    """Every supplier's balance with shop totals, search and balance filters."""
    store_id = await resolve_store_id(db, user, storeId)
    svc = await _service(db)
    return await svc.list_central_ledger(store_id=store_id, filter_type=filter, search=search)


@router.get(
    "/suppliers/{supplier_id}/statement", response_model=SupplierStatementResponse
)
async def get_supplier_statement(
    supplier_id: str,
    from_date: Optional[date] = Query(default=None),
    to_date: Optional[date] = Query(default=None),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> SupplierStatementResponse:
    """One supplier's ledger: entries, bills, payments and opening balances."""
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    svc = await _service(db)
    return await svc.get_supplier_statement(
        store_id=store_id, supplier_id=supplier_id, from_date=from_date, to_date=to_date
    )


@router.post(
    "/suppliers/{supplier_id}/payments/suggest-allocation",
    response_model=AllocationSuggestionResponse,
)
async def suggest_payment_allocations(
    supplier_id: str,
    payload: AllocationSuggestionRequest,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> AllocationSuggestionResponse:
    """Suggest paying the oldest bills first."""
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    svc = await _service(db)
    return await svc.suggest_payment_allocations(
        store_id=store_id, supplier_id=supplier_id, amount=payload.amount
    )


@router.post(
    "/suppliers/{supplier_id}/payments",
    response_model=SupplierPaymentOut,
    status_code=status.HTTP_201_CREATED,
)
async def record_supplier_payment(
    supplier_id: str,
    payload: SupplierPaymentCreate,
    response: Response,
    idempotency_key: Optional[str] = Header(default=None, alias="Idempotency-Key"),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> SupplierPaymentOut:
    """Record a payment against bills, as a general payment, or as an advance."""
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    if idempotency_key and not payload.idempotency_key:
        payload = payload.model_copy(update={"idempotency_key": idempotency_key})
    svc = await _service(db)
    payment, created = await svc.record_payment(
        store_id=store_id, supplier_id=supplier_id, payload=payload, created_by=_actor(user)
    )
    if not created:
        response.status_code = status.HTTP_200_OK
    return payment


@router.post(
    "/suppliers/{supplier_id}/payments/{payment_id}/allocate",
    response_model=SupplierPaymentOut,
)
async def allocate_existing_payment(
    supplier_id: str,
    payment_id: str,
    payload: AllocatePaymentRequest,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> SupplierPaymentOut:
    """Apply the unused part of a payment or advance to bills."""
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    svc = await _service(db)
    return await svc.allocate_existing_payment(
        store_id=store_id,
        supplier_id=supplier_id,
        payment_id=payment_id,
        payload=payload,
        created_by=_actor(user),
    )


@router.post(
    "/suppliers/{supplier_id}/payments/{payment_id}/reverse",
    response_model=SupplierPaymentOut,
)
async def reverse_supplier_payment(
    supplier_id: str,
    payment_id: str,
    payload: PaymentReversalRequest,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> SupplierPaymentOut:
    """Reverse a payment and put the bills back to what they owed."""
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    svc = await _service(db)
    return await svc.reverse_payment(
        store_id=store_id,
        supplier_id=supplier_id,
        payment_id=payment_id,
        reason=payload.reason,
        reversed_by=_actor(user),
    )


@router.post(
    "/suppliers/{supplier_id}/opening-balances",
    response_model=OpeningBalanceOut,
    status_code=status.HTTP_201_CREATED,
)
async def create_supplier_opening_balance(
    supplier_id: str,
    payload: OpeningBalanceCreate,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> OpeningBalanceOut:
    """Carry over what was owed (or paid in advance) before using the app."""
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    svc = await _service(db)
    return await svc.create_opening_balance(
        store_id=store_id, supplier_id=supplier_id, payload=payload, created_by=_actor(user)
    )


@router.post(
    "/suppliers/{supplier_id}/opening-balances/{opening_balance_id}/reverse",
    response_model=OpeningBalanceOut,
)
async def reverse_supplier_opening_balance(
    supplier_id: str,
    opening_balance_id: str,
    payload: OpeningBalanceReversalRequest,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> OpeningBalanceOut:
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    svc = await _service(db)
    return await svc.reverse_opening_balance(
        store_id=store_id,
        supplier_id=supplier_id,
        opening_balance_id=opening_balance_id,
        reason=payload.reason,
        reversed_by=_actor(user),
    )


@router.post(
    "/suppliers/{supplier_id}/adjustments",
    response_model=LedgerEntryOut,
    status_code=status.HTTP_201_CREATED,
)
async def create_supplier_financial_adjustment(
    supplier_id: str,
    payload: FinancialAdjustmentCreate,
    idempotency_key: Optional[str] = Header(default=None, alias="Idempotency-Key"),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> LedgerEntryOut:
    store_id = await _supplier_scope(db, user, storeId, supplier_id)
    if idempotency_key and not payload.idempotency_key:
        payload = payload.model_copy(update={"idempotency_key": idempotency_key})
    svc = await _service(db)
    return await svc.create_financial_adjustment(
        store_id=store_id, supplier_id=supplier_id, payload=payload, created_by=_actor(user)
    )


@router.get(
    "/reports/outstanding-invoices", response_model=List[SupplierPayableInvoiceOut]
)
async def report_outstanding_invoices(
    supplier_id: Optional[str] = Query(default=None),
    overdue_only: bool = Query(default=False),
    from_date: Optional[date] = Query(default=None),
    to_date: Optional[date] = Query(default=None),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> List[SupplierPayableInvoiceOut]:
    store_id = await resolve_store_id(db, user, storeId)
    svc = await _service(db)
    return await svc.list_outstanding_invoices_report(
        store_id=store_id,
        supplier_id=supplier_id,
        overdue_only=overdue_only,
        from_date=from_date,
        to_date=to_date,
    )


@router.get("/reports/payments", response_model=List[SupplierPaymentOut])
async def report_payment_history(
    supplier_id: Optional[str] = Query(default=None),
    from_date: Optional[date] = Query(default=None),
    to_date: Optional[date] = Query(default=None),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> List[SupplierPaymentOut]:
    store_id = await resolve_store_id(db, user, storeId)
    svc = await _service(db)
    return await svc.list_payment_history_report(
        store_id=store_id, supplier_id=supplier_id, from_date=from_date, to_date=to_date
    )


@router.get("/reports/advances", response_model=CentralSupplierLedgerResponse)
async def report_supplier_advances(
    search: Optional[str] = Query(default=None, max_length=120),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> CentralSupplierLedgerResponse:
    store_id = await resolve_store_id(db, user, storeId)
    svc = await _service(db)
    return await svc.list_central_ledger(
        store_id=store_id, filter_type=SupplierLedgerFilter.ADVANCE, search=search
    )


@router.get("/reports/overdue", response_model=List[SupplierPayableInvoiceOut])
async def report_overdue_invoices(
    supplier_id: Optional[str] = Query(default=None),
    from_date: Optional[date] = Query(default=None),
    to_date: Optional[date] = Query(default=None),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> List[SupplierPayableInvoiceOut]:
    store_id = await resolve_store_id(db, user, storeId)
    svc = await _service(db)
    return await svc.list_outstanding_invoices_report(
        store_id=store_id,
        supplier_id=supplier_id,
        overdue_only=True,
        from_date=from_date,
        to_date=to_date,
    )
