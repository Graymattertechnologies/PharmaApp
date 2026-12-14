from typing import Any

from fastapi import APIRouter, Depends, Query, Header
from fastapi.responses import HTMLResponse

from app.common.deps import get_current_user, get_db
from app.common.store_scope import resolve_store_id
from app.db.serialize import serialize
from app.modules.bills import service
from app.modules.bills.schemas import BillPaymentIn, CreateBillIn, ReversalIn

router = APIRouter(prefix="/bills", tags=["Billing"])


@router.get("")
async def list_bills(
    storeId: str | None = Query(default=None),
    customerId: str | None = Query(default=None),
    date: str | None = Query(default=None),
    status: str | None = Query(default=None, max_length=40),
    search: str | None = Query(default=None, max_length=80),
    offset: int = Query(default=0, ge=0),
    limit: int = Query(default=100, ge=1, le=200),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    filters = {"customer_id": customerId, "date": date, "status": status, "search": search}
    items = await service.list_bills(db, store_id, limit=limit, offset=offset, **filters)
    totals = await service.bill_totals(db, store_id, **filters)
    return serialize(
        {
            "items": items,
            "total": totals["count"],
            "totals": totals,
            "limit": limit,
            "offset": offset,
        }
    )


@router.post("", status_code=201)
async def create_bill(
    payload: CreateBillIn,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> Any:
    store_id = await resolve_store_id(db, user, payload.storeId)
    bill = await service.create_bill(
        db, store_id, str(user["sub"]), payload.model_dump(), idempotency_key=idempotency_key
    )
    return serialize({"bill": bill})


@router.get("/{bill_id}")
async def get_bill(
    bill_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return serialize({"bill": await service.find_bill(db, store_id, bill_id)})


@router.get("/{bill_id}/payments")
async def list_payments(
    bill_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return serialize({"items": await service.list_bill_payments(db, store_id, bill_id)})


@router.post("/{bill_id}/payments", status_code=201)
async def record_payment(
    bill_id: str,
    payload: BillPaymentIn,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return serialize(
        await service.record_payment(db, store_id, bill_id, str(user["sub"]), payload.model_dump())
    )


@router.post("/{bill_id}/payments/{payment_id}/reverse")
async def reverse_payment(
    bill_id: str,
    payment_id: str,
    payload: ReversalIn,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    bill = await service.reverse_payment(
        db, store_id, bill_id, payment_id, str(user["sub"]), payload.reason
    )
    return serialize({"bill": bill})


@router.get("/{bill_id}/invoice", response_class=HTMLResponse)
async def get_invoice(
    bill_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> HTMLResponse:
    store_id = await resolve_store_id(db, user, storeId)
    return HTMLResponse(await service.invoice_html(db, store_id, bill_id))
