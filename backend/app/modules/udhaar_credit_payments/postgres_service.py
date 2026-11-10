"""Relational, append-only Udhaar ledger backed by PostgreSQL."""

from __future__ import annotations

from datetime import date
from decimal import Decimal
from typing import Any
from uuid import uuid4

from sqlalchemy import case, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import UdhaarAccount, UdhaarTransaction
from app.modules.customers_refills_prescriptions.dependencies import ApiError
from app.modules.customers_refills_prescriptions.interfaces import LedgerEntry
from app.modules.udhaar_credit_payments.service import _paise, _rupees, _now


def _balance_expr():
    return func.coalesce(func.sum(case(
        (UdhaarTransaction.transaction_type == "CREDIT", UdhaarTransaction.amount_paise),
        else_=-UdhaarTransaction.amount_paise,
    )), 0)


def _transaction_out(row: UdhaarTransaction) -> dict[str, Any]:
    return {
        "id": row.id,
        "amount_paise": row.amount_paise,
        "transaction_type": row.transaction_type,
        "date": row.transaction_date.isoformat(),
        "note": row.note,
        "payment_mode": row.payment_mode,
        "created_at": row.created_at,
        "actor_id": row.actor_id,
        "idempotency_key": row.idempotency_key,
    }


class PostgresUdhaarService:
    """Same service contract as MongoUdhaarService, with row-locked writes."""

    def __init__(self, session: AsyncSession) -> None:
        self._session = session

    async def _ensure_locked_account(self, store_id: str, customer_id: str) -> UdhaarAccount:
        statement = insert(UdhaarAccount).values(
            id=uuid4().hex,
            store_id=store_id,
            customer_id=customer_id,
            balance_paise=0,
            created_at=_now(),
            updated_at=_now(),
        ).on_conflict_do_nothing(constraint="uq_udhaar_accounts_store_customer")
        await self._session.execute(statement)
        account = await self._session.scalar(
            select(UdhaarAccount)
            .where(UdhaarAccount.store_id == store_id, UdhaarAccount.customer_id == customer_id)
            .with_for_update()
        )
        if account is None:
            raise ApiError(404, "Customer Udhaar account not found", "UDHAAR_NOT_FOUND")
        return account

    async def _balance_paise(self, account_id: str) -> int:
        value = await self._session.scalar(
            select(_balance_expr()).where(UdhaarTransaction.account_id == account_id)
        )
        return int(value or 0)

    async def _apply(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: Decimal | float,
        transaction_type: str,
        transaction_date: date,
        note: str | None,
        payment_mode: str | None = None,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry:
        amount_paise = _paise(amount)
        if amount_paise <= 0:
            raise ApiError(422, "Amount must be at least ₹0.01", "INVALID_AMOUNT")

        account = await self._ensure_locked_account(store_id, customer_id)
        prior = await self._session.scalar(select(UdhaarTransaction).where(
            UdhaarTransaction.account_id == account.id,
            UdhaarTransaction.idempotency_key == idempotency_key,
        ))
        if prior is not None:
            if (
                prior.transaction_type != transaction_type
                or prior.amount_paise != amount_paise
                or prior.transaction_date != transaction_date
                or prior.note != note
                or prior.payment_mode != payment_mode
            ):
                raise ApiError(409, "Idempotency key reused with a different request", "IDEMPOTENCY_KEY_REUSED")
            return LedgerEntry(prior.id, _rupees(amount_paise), _rupees(await self._balance_paise(account.id)))

        current = await self._balance_paise(account.id)
        if transaction_type == "PAYMENT" and amount_paise > current:
            raise ApiError(409, "Payment cannot exceed the outstanding balance", "PAYMENT_EXCEEDS_BALANCE")

        now = _now()
        transaction = UdhaarTransaction(
            id=uuid4().hex,
            account_id=account.id,
            store_id=store_id,
            customer_id=customer_id,
            transaction_type=transaction_type,
            amount_paise=amount_paise,
            transaction_date=transaction_date,
            note=note,
            payment_mode=payment_mode,
            created_at=now,
            actor_id=actor_id,
            idempotency_key=idempotency_key,
        )
        balance_paise = current + amount_paise if transaction_type == "CREDIT" else current - amount_paise
        self._session.add(transaction)
        account.balance_paise = balance_paise
        account.updated_at = now
        await self._session.flush()
        return LedgerEntry(transaction.id, _rupees(amount_paise), _rupees(balance_paise))

    async def create_opening_balance(
        self, *, store_id: str, customer_id: str, amount: float, actor_id: str, idempotency_key: str
    ) -> LedgerEntry:
        return await self._apply(
            store_id=store_id, customer_id=customer_id, amount=amount,
            transaction_type="CREDIT", transaction_date=date.today(), note="Opening balance",
            actor_id=actor_id, idempotency_key=idempotency_key,
        )

    async def create_credit(
        self, *, store_id: str, customer_id: str, amount: Decimal,
        transaction_date: date, note: str | None, actor_id: str, idempotency_key: str,
    ) -> LedgerEntry:
        return await self._apply(
            store_id=store_id, customer_id=customer_id, amount=amount,
            transaction_type="CREDIT", transaction_date=transaction_date, note=note,
            actor_id=actor_id, idempotency_key=idempotency_key,
        )

    async def record_payment(
        self, *, store_id: str, customer_id: str, amount: Decimal,
        transaction_date: date, note: str | None, payment_mode: str, actor_id: str, idempotency_key: str,
    ) -> LedgerEntry:
        return await self._apply(
            store_id=store_id, customer_id=customer_id, amount=amount,
            transaction_type="PAYMENT", transaction_date=transaction_date, note=note,
            payment_mode=payment_mode,
            actor_id=actor_id, idempotency_key=idempotency_key,
        )

    async def get_outstanding_balance(self, store_id: str, customer_id: str) -> float:
        account_id = await self._session.scalar(select(UdhaarAccount.id).where(
            UdhaarAccount.store_id == store_id, UdhaarAccount.customer_id == customer_id
        ))
        if account_id is None:
            return 0.0
        return _rupees(await self._balance_paise(account_id))

    async def _accounts(self, store_id: str, customer_id: str | None = None, *, outstanding_only: bool = False):
        balance = _balance_expr()
        statement = (
            select(UdhaarAccount, balance.label("balance_paise"))
            .outerjoin(UdhaarTransaction, UdhaarTransaction.account_id == UdhaarAccount.id)
            .where(UdhaarAccount.store_id == store_id)
            .group_by(UdhaarAccount.id)
        )
        if customer_id is not None:
            statement = statement.where(UdhaarAccount.customer_id == customer_id)
        if outstanding_only:
            statement = statement.having(balance > 0)
        rows = (await self._session.execute(statement)).all()
        accounts = [
            {"_id": account.id, "store_id": account.store_id, "customer_id": account.customer_id,
             "balance_paise": int(balance_paise or 0), "transactions": []}
            for account, balance_paise in rows
        ]
        if not accounts:
            return accounts
        ids = [account["_id"] for account in accounts]
        tx_rows = (await self._session.scalars(
            select(UdhaarTransaction)
            .where(UdhaarTransaction.account_id.in_(ids))
            .order_by(UdhaarTransaction.transaction_date, UdhaarTransaction.created_at)
        )).all()
        by_id = {account["_id"]: account for account in accounts}
        for row in tx_rows:
            by_id[row.account_id]["transactions"].append(_transaction_out(row))
        return accounts

    async def list_accounts(self, store_id: str, *, outstanding_only: bool = True) -> list[dict[str, Any]]:
        return await self._accounts(store_id, outstanding_only=outstanding_only)

    async def get_account(self, store_id: str, customer_id: str) -> dict[str, Any] | None:
        accounts = await self._accounts(store_id, customer_id)
        return accounts[0] if accounts else None
