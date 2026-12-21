"""Store scoped Udhaar credit and payment endpoints."""

from __future__ import annotations

from datetime import date
from datetime import datetime, timezone
import re
from typing import Any

from fastapi import APIRouter, Depends, Header

from app.modules.customers_refills_prescriptions.dependencies import (
    ApiError,
    ensure_read,
    ensure_write,
    get_repository,
    get_udhaar_service,
    require_store_access,
)
from app.modules.customers_refills_prescriptions.interfaces import AuthContext
from app.modules.customers_refills_prescriptions.repository import Repository
from app.modules.udhaar_credit_payments.schemas import (
    PaymentCreate,
    UdhaarCreate,
    UdhaarLedgerOut,
    UdhaarListOut,
    UdhaarMutationOut,
)
from app.modules.udhaar_credit_payments.reminder_schemas import (
    UdhaarReminderOut,
    UdhaarReminderStatusListOut,
)
from app.modules.udhaar_credit_payments import bill_sync
from app.modules.udhaar_credit_payments.reminder_storage import get_udhaar_reminder_storage
from app.modules.udhaar_credit_payments.service import (
    OVERDUE_AFTER_DAYS,
    _balance,
    oldest_unpaid_credit_date,
    transaction_out,
)

router = APIRouter(prefix="/stores/{store_id}/udhaar")


def _valid_reminder_phone(raw_phone: str | None) -> bool:
    digits = re.sub(r"[^0-9]", "", raw_phone or "")
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    return re.fullmatch(r"[6-9][0-9]{9}", digits) is not None


def _require_reminder_key(key: str | None) -> str:
    if not key:
        raise ApiError(400, "Idempotency-Key header is required for this operation", "IDEMPOTENCY_KEY_REQUIRED")
    return key


@router.get("/reminders/status", response_model=UdhaarReminderStatusListOut)
async def udhaar_reminder_status(
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_udhaar_reminder_storage),
) -> dict[str, Any]:
    ensure_read(context)
    rows = await storage.latest_by_customer(context.store_id)
    return {"items": rows}


@router.post("/{customer_id}/reminder", response_model=UdhaarReminderOut, status_code=201)
async def record_udhaar_reminder(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
    storage=Depends(get_udhaar_reminder_storage),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_reminder_key(idempotency_key)
    prior = await storage.get_by_key(context.store_id, key)
    if prior is not None:
        if prior["customer_id"] != customer_id:
            raise ApiError(409, "Idempotency key reused for another reminder", "IDEMPOTENCY_KEY_REUSED")
        return prior

    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    if not bool(customer.get("whatsapp_consent", False)):
        raise ApiError(409, "Customer opted out of WhatsApp reminders", "REMINDER_OPTED_OUT")
    if not _valid_reminder_phone(customer.get("mobile")):
        raise ApiError(409, "Customer phone number is invalid", "REMINDER_INVALID_PHONE")

    # Read the live collection-module balance at confirmation time; never trust a
    # balance sent by the client or maintain a second balance projection here.
    amount = float(await udhaar.get_outstanding_balance(context.store_id, customer_id))
    if amount <= 0:
        raise ApiError(409, "Udhaar already collected", "UDHAAR_ALREADY_COLLECTED")
    return await storage.create(
        context.store_id,
        customer_id,
        amount,
        datetime.now(timezone.utc),
        key,
    )


def _account_totals(account: dict[str, Any] | None) -> tuple[float, float, float]:
    if not account:
        return 0.0, 0.0, 0.0
    txs = account.get("transactions", [])
    credit_paise = sum(int(t.get("amount_paise") or 0) for t in txs if t.get("transaction_type") == "CREDIT")
    paid_paise = sum(int(t.get("amount_paise") or 0) for t in txs if t.get("transaction_type") == "PAYMENT")
    rem = _balance(account)
    return round(credit_paise / 100.0, 2), round(paid_paise / 100.0, 2), rem


def _customer_summary(customer: dict[str, Any], account: dict[str, Any], today: date) -> dict[str, Any]:
    pending_since = oldest_unpaid_credit_date(account)
    if pending_since is None:
        pending_since = today
    original_total, total_paid, remaining = _account_totals(account)
    return {
        "customer_id": customer["_id"],
        "customer_name": customer["name"],
        "honorific": bool(customer.get("honorific", True)),
        "mobile": customer.get("mobile"),
        "address": customer.get("address"),
        "house_no": customer.get("house_no"),
        "street_area": customer.get("street_area"),
        "village_town": customer.get("village_town"),
        "city": customer.get("city"),
        "pin_code": customer.get("pin_code"),
        "reminder_language": customer.get("reminder_language", "te"),
        "whatsapp_consent": bool(customer.get("whatsapp_consent", False)),
        "archived": bool(customer.get("archived", False)),
        "outstanding_balance": remaining,
        "original_udhaar_total": original_total,
        "total_paid": total_paid,
        "remaining_balance": remaining,
        "pending_since": pending_since,
        "pending_days": max(0, (today - pending_since).days),
        "created_at": customer["created_at"],
    }


async def _outstanding_payload(store_id: str, repo: Repository, udhaar: Any) -> dict[str, Any]:
    ensure_accounts = getattr(udhaar, "list_accounts", None)
    if ensure_accounts is None:
        raise ApiError(503, "Udhaar module is not available", "UDHAAR_UNAVAILABLE")
    today = date.today()
    items = []
    for account in await ensure_accounts(store_id, outstanding_only=True):
        customer = await repo.get_customer(store_id, account["customer_id"])
        if customer is None or _balance(account) <= 0:
            continue
        items.append(_customer_summary(customer, account, today))
    items.sort(key=lambda item: (item["pending_since"], -item["outstanding_balance"], item["customer_name"].casefold()))
    total = round(sum(item["outstanding_balance"] for item in items), 2)
    overdue_count = sum(item["pending_days"] >= OVERDUE_AFTER_DAYS for item in items)
    return {
        "items": items,
        "total_outstanding": total,
        "customer_count": len(items),
        "overdue_count": overdue_count,
        "overdue_after_days": OVERDUE_AFTER_DAYS,
    }


def _require_key(key: str | None) -> str:
    if not key:
        raise ApiError(400, "Idempotency-Key header is required for this operation", "IDEMPOTENCY_KEY_REQUIRED")
    return key


@router.get("", response_model=UdhaarListOut)
@router.get("/summary", response_model=UdhaarListOut)
async def list_udhaar(
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict[str, Any]:
    ensure_read(context)
    return await _outstanding_payload(context.store_id, repo, udhaar)


@router.get("/payments")
async def collection_history(
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> list[dict[str, Any]]:
    ensure_read(context)
    list_accounts = getattr(udhaar, "list_accounts", None)
    if list_accounts is None:
        raise ApiError(503, "Udhaar module is not available", "UDHAAR_UNAVAILABLE")
    result = []
    for account in await list_accounts(context.store_id, outstanding_only=False):
        customer = await repo.get_customer(context.store_id, account["customer_id"])
        transactions = sorted(
            account.get("transactions", []),
            key=lambda row: (
                str(row.get("date", "")),
                row["created_at"].isoformat()
                if hasattr(row.get("created_at"), "isoformat")
                else str(row.get("created_at", "")),
            ),
        )
        balance_paise = 0
        for transaction in transactions:
            amount_paise = int(transaction["amount_paise"])
            if transaction.get("transaction_type") == "CREDIT":
                balance_paise += amount_paise
                continue
            if transaction.get("transaction_type") != "PAYMENT":
                continue
            result.append({
                **transaction_out(account["customer_id"], transaction),
                "customer_name": customer["name"] if customer else account["customer_id"],
                "payment_mode": transaction.get("payment_mode"),
                "payment_kind": "FULL_PAYMENT" if amount_paise >= balance_paise else "PART_PAYMENT",
            })
            balance_paise = max(0, balance_paise - amount_paise)
    result.sort(key=lambda row: (row["date"], row["created_at"]), reverse=True)
    return result


@router.get("/{customer_id}", response_model=UdhaarLedgerOut)
async def get_customer_ledger(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict[str, Any]:
    ensure_read(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    get_account = getattr(udhaar, "get_account", None)
    if get_account is None:
        raise ApiError(503, "Udhaar module is not available", "UDHAAR_UNAVAILABLE")
    account = await get_account(context.store_id, customer_id)
    original_total, total_paid, balance = _account_totals(account)
    transactions = [] if account is None else [
        transaction_out(customer_id, transaction)
        for transaction in sorted(
            account.get("transactions", []),
            key=lambda row: (row.get("date", ""), row.get("created_at", "")),
        )
    ]
    summary = None
    if account is not None and balance > 0:
        summary = _customer_summary(customer, account, date.today())
    elif account is not None:
        summary = {
            "customer_id": customer_id,
            "customer_name": customer["name"],
            "honorific": bool(customer.get("honorific", True)),
            "mobile": customer.get("mobile"),
            "address": customer.get("address"),
            "house_no": customer.get("house_no"),
            "street_area": customer.get("street_area"),
            "village_town": customer.get("village_town"),
            "city": customer.get("city"),
            "pin_code": customer.get("pin_code"),
            "reminder_language": customer.get("reminder_language", "te"),
            "whatsapp_consent": bool(customer.get("whatsapp_consent", False)),
            "archived": bool(customer.get("archived", False)),
            "outstanding_balance": balance,
            "original_udhaar_total": original_total,
            "total_paid": total_paid,
            "remaining_balance": balance,
            "pending_since": None,
            "pending_days": 0,
            "created_at": customer["created_at"],
        }
    return {
        "customer": summary,
        "outstanding_balance": balance,
        "original_udhaar_total": original_total,
        "total_paid": total_paid,
        "remaining_balance": balance,
        "transactions": transactions,
    }


@router.post("", response_model=UdhaarMutationOut, status_code=201)
async def create_udhaar(
    payload: UdhaarCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_key(idempotency_key)
    customer = await repo.get_customer(context.store_id, payload.customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    transaction = await udhaar.create_credit(
        store_id=context.store_id,
        customer_id=payload.customer_id,
        amount=payload.amount,
        transaction_date=payload.date,
        note=payload.note.strip() if payload.note else None,
        actor_id=context.user_id,
        idempotency_key=key,
    )
    account = await udhaar.get_account(context.store_id, payload.customer_id)
    record = next(row for row in account["transactions"] if row["id"] == transaction.entry_id)
    return {
        "transaction": transaction_out(payload.customer_id, record),
        "outstanding_balance": transaction.balance,
    }


@router.post("/{customer_id}/payments", response_model=UdhaarMutationOut, status_code=201)
async def record_payment(
    customer_id: str,
    payload: PaymentCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_key(idempotency_key)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    transaction = await udhaar.record_payment(
        store_id=context.store_id,
        customer_id=customer_id,
        amount=payload.amount,
        transaction_date=payload.date,
        note=payload.note.strip() if payload.note else None,
        payment_mode=payload.payment_mode,
        actor_id=context.user_id,
        idempotency_key=key,
    )
    session = getattr(udhaar, "_session", None)
    if session is not None:
        # Money paid in the Udhaar book also pays the customer's udhaar bills,
        # oldest first, in this same transaction, so Bills stops showing it as
        # money to collect.
        await bill_sync.apply_book_payment_to_bills(
            session,
            context.store_id,
            customer_id,
            transaction.entry_id,
            int(round(float(payload.amount) * 100)),
            payload.payment_mode,
            context.user_id,
        )
    account = await udhaar.get_account(context.store_id, customer_id)
    record = next(row for row in account["transactions"] if row["id"] == transaction.entry_id)
    return {
        "transaction": transaction_out(customer_id, record),
        "outstanding_balance": transaction.balance,
    }
