from __future__ import annotations

from datetime import date, datetime, timezone
from decimal import Decimal
from typing import Any
from uuid import uuid4

from pymongo import ReturnDocument
from pymongo.errors import DuplicateKeyError

from app.modules.customers_refills_prescriptions.dependencies import ApiError
from app.modules.customers_refills_prescriptions.interfaces import LedgerEntry

OVERDUE_AFTER_DAYS = 30


def _paise(amount: Decimal | float | int) -> int:
    return int((Decimal(str(amount)) * 100).quantize(Decimal("1")))


def _rupees(paise: int | float | None) -> float:
    return round(int(paise or 0) / 100, 2)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _balance(account: dict[str, Any] | None) -> float:
    return _rupees(account.get("balance_paise", 0) if account else 0)


def _ordered_transactions(account: dict[str, Any]) -> list[dict[str, Any]]:
    return sorted(
        account.get("transactions", []),
        key=lambda row: (row.get("date", ""), row.get("created_at", "")),
    )


def transaction_out(customer_id: str, transaction: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": transaction["id"],
        "customer_id": customer_id,
        "amount": _rupees(transaction["amount_paise"]),
        "transaction_type": transaction["transaction_type"],
        "date": transaction["date"],
        "note": transaction.get("note"),
        "payment_mode": transaction.get("payment_mode"),
        "created_at": transaction["created_at"],
    }


def oldest_unpaid_credit_date(account: dict[str, Any]) -> date | None:
    credits = [row for row in _ordered_transactions(account) if row["transaction_type"] == "CREDIT"]
    remaining = [int(row["amount_paise"]) for row in credits]
    payments = sum(
        int(row["amount_paise"])
        for row in account.get("transactions", [])
        if row["transaction_type"] == "PAYMENT"
    )
    for index, amount in enumerate(remaining):
        applied = min(payments, amount)
        remaining[index] -= applied
        payments -= applied
    for row, amount in zip(credits, remaining):
        if amount > 0:
            return date.fromisoformat(row["date"])
    return None


class MongoUdhaarService:
    """Append-only credit/payment history with an atomic per-customer balance."""

    def __init__(self, db: Any) -> None:
        self._accounts = db["udhaar_accounts"]

    async def ensure_indexes(self) -> None:
        await self._accounts.create_index(
            [("store_id", 1), ("customer_id", 1)], unique=True,
            name="udhaar_store_customer_unique",
        )
        await self._accounts.create_index(
            [("store_id", 1), ("balance_paise", -1)],
            name="udhaar_store_balance",
        )

    async def _ensure_account(self, store_id: str, customer_id: str) -> dict[str, Any]:
        account = await self._accounts.find_one({"store_id": store_id, "customer_id": customer_id})
        if account is not None:
            return account
        now = _now()
        fresh = {
            "_id": f"{store_id}:{customer_id}",
            "store_id": store_id,
            "customer_id": customer_id,
            "balance_paise": 0,
            "transactions": [],
            "created_at": now,
            "updated_at": now,
        }
        try:
            await self._accounts.insert_one(fresh)
            return fresh
        except DuplicateKeyError:
            existing = await self._accounts.find_one({"store_id": store_id, "customer_id": customer_id})
            if existing is None:
                raise
            return existing

    async def _apply(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: Decimal | float,
        transaction_type: str,
        transaction_date: date,
        note: str | None,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry:
        amount_paise = _paise(amount)
        if amount_paise <= 0:
            raise ApiError(422, "Amount must be at least ₹0.01", "INVALID_AMOUNT")
        account = await self._ensure_account(store_id, customer_id)
        prior = next(
            (t for t in account.get("transactions", []) if t.get("idempotency_key") == idempotency_key),
            None,
        )
        if prior is not None:
            if (
                prior.get("transaction_type") != transaction_type
                or int(prior.get("amount_paise", 0)) != amount_paise
                or prior.get("date") != transaction_date.isoformat()
                or prior.get("note") != note
            ):
                raise ApiError(409, "Idempotency key reused with a different request", "IDEMPOTENCY_KEY_REUSED")
            return LedgerEntry(prior["id"], _rupees(amount_paise), _balance(account))

        now = _now()
        transaction = {
            "id": uuid4().hex,
            "amount_paise": amount_paise,
            "transaction_type": transaction_type,
            "date": transaction_date.isoformat(),
            "note": note,
            "created_at": now,
            "actor_id": actor_id,
            "idempotency_key": idempotency_key,
        }
        query: dict[str, Any] = {
            "store_id": store_id,
            "customer_id": customer_id,
            "transactions.idempotency_key": {"$ne": idempotency_key},
        }
        update: dict[str, Any] = {
            "$push": {"transactions": transaction},
            "$set": {"updated_at": now},
        }
        if transaction_type == "CREDIT":
            update["$inc"] = {"balance_paise": amount_paise}
        else:
            query["balance_paise"] = {"$gte": amount_paise}
            update["$inc"] = {"balance_paise": -amount_paise}

        updated = await self._accounts.find_one_and_update(
            query, update, return_document=ReturnDocument.AFTER
        )
        if updated is None:
            account = await self._accounts.find_one({"store_id": store_id, "customer_id": customer_id})
            if account is None:
                raise ApiError(404, "Customer Udhaar account not found", "UDHAAR_NOT_FOUND")
            prior = next(
                (t for t in account.get("transactions", []) if t.get("idempotency_key") == idempotency_key),
                None,
            )
            if prior is not None:
                if (
                    prior.get("transaction_type") != transaction_type
                    or int(prior.get("amount_paise", 0)) != amount_paise
                    or prior.get("date") != transaction_date.isoformat()
                    or prior.get("note") != note
                ):
                    raise ApiError(409, "Idempotency key reused with a different request", "IDEMPOTENCY_KEY_REUSED")
                return LedgerEntry(prior["id"], _rupees(amount_paise), _balance(account))
            if transaction_type == "PAYMENT" and int(account.get("balance_paise", 0)) < amount_paise:
                raise ApiError(409, "Payment cannot exceed the outstanding balance", "PAYMENT_EXCEEDS_BALANCE")
            raise ApiError(409, "This transaction was already recorded", "DUPLICATE_TRANSACTION")

        return LedgerEntry(transaction["id"], _rupees(amount_paise), _balance(updated))

    async def create_opening_balance(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: float,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry:
        return await self._apply(
            store_id=store_id,
            customer_id=customer_id,
            amount=amount,
            transaction_type="CREDIT",
            transaction_date=date.today(),
            note="Opening balance",
            actor_id=actor_id,
            idempotency_key=idempotency_key,
        )

    async def create_credit(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: Decimal,
        transaction_date: date,
        note: str | None,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry:
        return await self._apply(
            store_id=store_id,
            customer_id=customer_id,
            amount=amount,
            transaction_type="CREDIT",
            transaction_date=transaction_date,
            note=note,
            actor_id=actor_id,
            idempotency_key=idempotency_key,
        )

    async def record_payment(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: Decimal,
        transaction_date: date,
        note: str | None,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry:
        return await self._apply(
            store_id=store_id,
            customer_id=customer_id,
            amount=amount,
            transaction_type="PAYMENT",
            transaction_date=transaction_date,
            note=note,
            actor_id=actor_id,
            idempotency_key=idempotency_key,
        )

    async def get_outstanding_balance(self, store_id: str, customer_id: str) -> float:
        account = await self._accounts.find_one({"store_id": store_id, "customer_id": customer_id})
        return _balance(account)

    async def list_accounts(self, store_id: str, *, outstanding_only: bool = True) -> list[dict[str, Any]]:
        query: dict[str, Any] = {"store_id": store_id}
        if outstanding_only:
            query["balance_paise"] = {"$gt": 0}
        cursor = self._accounts.find(query)
        return [account async for account in cursor]

    async def get_account(self, store_id: str, customer_id: str) -> dict[str, Any] | None:
        return await self._accounts.find_one({"store_id": store_id, "customer_id": customer_id})
