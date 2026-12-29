"""Supplier ledger business logic (PostgreSQL, asyncpg).

All money is Python Decimal / PostgreSQL NUMERIC(14,2). Nothing here changes
stock: receiving a purchase order adds the stock, then posts the bill here.
"""

from __future__ import annotations

from datetime import date, datetime, timezone
from decimal import Decimal, ROUND_HALF_UP
from typing import Any, Dict, List, Optional, Tuple
import uuid

import asyncpg
from fastapi import HTTPException, status

from app.core.search import matches_search
from app.modules.supplier_ledger.schemas import (
    AllocatePaymentRequest,
    AllocationSuggestionItem,
    AllocationSuggestionResponse,
    CentralSupplierLedgerResponse,
    FinancialAdjustmentCreate,
    LedgerEntryOut,
    OpeningBalanceCreate,
    OpeningBalanceOut,
    OpeningBalanceType,
    PaymentAllocationInput,
    PaymentAllocationOut,
    PaymentType,
    SupplierLedgerFilter,
    SupplierLedgerSummary,
    SupplierPayableInvoiceOut,
    SupplierPaymentCreate,
    SupplierPaymentOut,
    SupplierStatementResponse,
    quantize_money,
)

ZERO = Decimal("0.00")


def _dec(val: Any) -> Decimal:
    if val is None:
        return ZERO
    if isinstance(val, Decimal):
        return val.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return quantize_money(val)


def _new_id(prefix: str) -> str:
    return f"{prefix}-{uuid.uuid4().hex[:12]}"


async def _lock_supplier_ledger(conn: asyncpg.Connection, store_id: str, supplier_id: str) -> None:
    """Acquire a transaction-scoped advisory lock per (store_id, supplier_id)
    to serialize concurrent payments, allocations, and running-balance updates."""
    lock_key = f"supplier_ledger:{store_id}:{supplier_id}"
    await conn.execute("SELECT pg_advisory_xact_lock(hashtext($1))", lock_key)


async def _recalculate_running_balances(
    conn: asyncpg.Connection,
    store_id: str,
    supplier_id: str,
) -> Decimal:
    """Recompute chronological running_balance for a supplier from posted entries.

    Accounting convention (Supplier / Accounts Payable):
      - Credit (+) increases what the pharmacy owes the supplier (purchases, opening payable, payment reversal).
      - Debit  (-) reduces what the pharmacy owes the supplier / increases advance (payments, opening advance, credit note).
      - running_balance = previous + credit - debit
        > 0 => Net Payable owed to supplier
        < 0 => Net Advance credit available to pharmacy
    """
    rows = await conn.fetch(
        """
        SELECT id, debit_amount, credit_amount, running_balance
          FROM supplier_ledger_entries
         WHERE store_id = $1 AND supplier_id = $2
         ORDER BY entry_date ASC, seq_no ASC
        """,
        store_id,
        supplier_id,
    )
    running = ZERO
    for row in rows:
        running = (running + _dec(row["credit_amount"]) - _dec(row["debit_amount"])).quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
        if _dec(row["running_balance"]) != running:
            await conn.execute(
                "UPDATE supplier_ledger_entries SET running_balance = $1 WHERE id = $2",
                running,
                row["id"],
            )
    return running


async def _resolve_supplier_directory(
    conn: asyncpg.Connection,
    store_id: str,
) -> Dict[str, Dict[str, Optional[str]]]:
    """Build a store-scoped supplier map from the `suppliers` table and the
    ledger tables (so an archived supplier with a balance still shows)."""
    directory: Dict[str, Dict[str, Optional[str]]] = {}

    # 1. This shop's suppliers (the Suppliers screen's records).
    supplier_rows = await conn.fetch(
        """
        SELECT document_id AS id, payload->>'name' AS name,
               payload->>'phone' AS phone, payload->>'code' AS code
          FROM app_documents
         WHERE collection = 'suppliers'
           AND payload->>'store_id' = $1
           AND COALESCE(payload->>'is_deleted', 'false') <> 'true'
        """,
        store_id,
    )
    for r in supplier_rows:
        sid = str(r["id"])
        directory[sid] = {
            "supplier_id": sid,
            "supplier_name": str(r["name"] or sid),
            "phone": r["phone"],
            "supplier_code": r["code"],
        }

    # Suppliers kept in the relational table (other layouts of the app).
    try:
        table_rows = await conn.fetch(
            """
            SELECT id::text AS id, name, phone
              FROM suppliers
             WHERE store_id::text = $1 AND status = 'ACTIVE'
            """,
            store_id,
        )
    except asyncpg.PostgresError:
        table_rows = []
    for r in table_rows:
        sid = str(r["id"])
        directory.setdefault(sid, {
            "supplier_id": sid,
            "supplier_name": str(r["name"] or sid),
            "phone": r["phone"],
            "supplier_code": None,
        })

    # 2. Any supplier already present in ledger tables for this store
    for tbl in ("supplier_payable_invoices", "supplier_payments", "supplier_opening_balances"):
        rows = await conn.fetch(
            f"SELECT DISTINCT supplier_id, supplier_name FROM {tbl} WHERE store_id = $1",
            store_id,
        )
        for r in rows:
            sid = str(r["supplier_id"])
            if sid not in directory:
                directory[sid] = {
                    "supplier_id": sid,
                    "supplier_name": r["supplier_name"] or sid,
                    "phone": None,
                    "supplier_code": None,
                }

    return directory


async def _resolve_supplier_name(
    conn: asyncpg.Connection,
    store_id: str,
    supplier_id: str,
    fallback_name: Optional[str] = None,
) -> Tuple[str, Optional[str], Optional[str]]:
    directory = await _resolve_supplier_directory(conn, store_id)
    info = directory.get(supplier_id)
    if info:
        return (
            info.get("supplier_name") or fallback_name or supplier_id,
            info.get("phone"),
            info.get("supplier_code"),
        )
    return (fallback_name or supplier_id, None, None)


def _row_to_payable_out(row: Any, today: date) -> SupplierPayableInvoiceOut:
    payable = _dec(row["payable_amount"])
    allocated = _dec(row["allocated_amount"])
    outstanding = (payable - allocated).quantize(Decimal("0.01"))
    due_dt: Optional[date] = row["due_date"]
    is_open = row["status"] in ("UNPAID", "PARTIALLY_PAID") and outstanding > ZERO
    is_overdue = bool(is_open and due_dt is not None and due_dt < today)
    days_overdue = (today - due_dt).days if is_overdue and due_dt is not None else 0
    return SupplierPayableInvoiceOut(
        id=row["id"],
        store_id=row["store_id"],
        supplier_id=row["supplier_id"],
        supplier_name=row["supplier_name"],
        invoice_id=row["invoice_id"],
        inward_transaction_id=row["inward_transaction_id"],
        invoice_number=row["invoice_number"],
        invoice_date=row["invoice_date"],
        due_date=due_dt,
        payable_amount=payable,
        allocated_amount=allocated,
        outstanding_amount=outstanding,
        status=row["status"],
        is_overdue=is_overdue,
        days_overdue=days_overdue,
        notes=row["notes"],
        created_by=row["created_by"],
        created_at=row["created_at"],
    )


def _row_to_opening_out(row: Any) -> OpeningBalanceOut:
    amt = _dec(row["amount"])
    alloc = _dec(row["allocated_amount"])
    rem = (amt - alloc).quantize(Decimal("0.01")) if row["status"] == "ACTIVE" else ZERO
    return OpeningBalanceOut(
        id=row["id"],
        store_id=row["store_id"],
        supplier_id=row["supplier_id"],
        supplier_name=row["supplier_name"],
        balance_type=row["balance_type"],
        amount=amt,
        allocated_amount=alloc,
        remaining_amount=rem,
        effective_date=row["effective_date"],
        reference_number=row["reference_number"],
        description=row["description"],
        notes=row["notes"],
        status=row["status"],
        reversed_at=row["reversed_at"],
        reversed_by=row["reversed_by"],
        reversal_reason=row["reversal_reason"],
        created_by=row["created_by"],
        created_at=row["created_at"],
    )


def _row_to_ledger_entry_out(row: Any) -> LedgerEntryOut:
    return LedgerEntryOut(
        id=row["id"],
        seq_no=int(row["seq_no"]),
        store_id=row["store_id"],
        supplier_id=row["supplier_id"],
        transaction_type=row["transaction_type"],
        entry_date=row["entry_date"],
        reference_number=row["reference_number"],
        debit_amount=_dec(row["debit_amount"]),
        credit_amount=_dec(row["credit_amount"]),
        running_balance=_dec(row["running_balance"]),
        description=row["description"],
        source_type=row["source_type"],
        source_id=row["source_id"],
        created_by=row["created_by"],
        created_at=row["created_at"],
    )


class SupplierLedgerService:
    """PostgreSQL-backed Supplier Ledger Service."""

    def __init__(self, pool: asyncpg.Pool):
        if pool is None:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="PostgreSQL connection pool is not configured.",
            )
        self.pool = pool

    # -------------------------------------------------------------------------
    # 1. PURCHASE INVOICE PAYABLE POSTING (IDEMPOTENT & ATOMIC)
    # -------------------------------------------------------------------------
    async def post_purchase_invoice_payable(
        self,
        *,
        store_id: str,
        supplier_id: str,
        supplier_name: str,
        invoice_id: str,
        invoice_number: str,
        invoice_date: date,
        payable_amount: Decimal | str | float | int,
        due_date: Optional[date] = None,
        inward_transaction_id: Optional[str] = None,
        notes: Optional[str] = None,
        created_by: str = "pharmacist",
        conn: Optional[asyncpg.Connection] = None,
    ) -> Tuple[SupplierPayableInvoiceOut, bool]:
        """Idempotently record a confirmed/posted purchase invoice as a supplier payable.

        Returns `(payable_invoice, created)`. Never creates duplicate payables for
        the same `(store_id, invoice_id)`. Never modifies inventory or stock ledger.
        """
        amount = _dec(payable_amount)
        if amount <= ZERO:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "INVALID_PAYABLE_AMOUNT", "message": "Payable amount must be greater than zero."},
            )
        clean_supplier_id = (supplier_id or "").strip()
        if not clean_supplier_id:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "MISSING_SUPPLIER", "message": "Supplier ID is required to post a payable."},
            )

        if conn is not None:
            # The caller (receiving a purchase order) owns the transaction, so the
            # stock and the payable are saved together or not at all.
            return await self._post_payable_on(
                conn,
                store_id,
                clean_supplier_id,
                supplier_name,
                invoice_id,
                invoice_number,
                invoice_date,
                amount,
                due_date,
                inward_transaction_id,
                notes,
                created_by,
            )
        async with self.pool.acquire() as own_conn:
            async with own_conn.transaction():
                return await self._post_payable_on(
                    own_conn,
                    store_id,
                    clean_supplier_id,
                    supplier_name,
                    invoice_id,
                    invoice_number,
                    invoice_date,
                    amount,
                    due_date,
                    inward_transaction_id,
                    notes,
                    created_by,
                )

    async def _post_payable_on(
        self,
        conn: asyncpg.Connection,
        store_id: str,
        clean_supplier_id: str,
        supplier_name: str,
        invoice_id: str,
        invoice_number: str,
        invoice_date: date,
        amount: Decimal,
        due_date: Optional[date],
        inward_transaction_id: Optional[str],
        notes: Optional[str],
        created_by: str,
    ) -> Tuple[SupplierPayableInvoiceOut, bool]:
        today = date.today()
        await _lock_supplier_ledger(conn, store_id, clean_supplier_id)

        existing = await conn.fetchrow(
            """
            SELECT * FROM supplier_payable_invoices
             WHERE store_id = $1 AND invoice_id = $2
            """,
            store_id,
            invoice_id,
        )
        if existing:
            if inward_transaction_id and not existing["inward_transaction_id"]:
                existing = await conn.fetchrow(
                    """
                    UPDATE supplier_payable_invoices
                       SET inward_transaction_id = $1, updated_at = NOW()
                     WHERE id = $2
                 RETURNING *
                    """,
                    inward_transaction_id,
                    existing["id"],
                )
            return _row_to_payable_out(existing, today), False

        resolved_name, _, _ = await _resolve_supplier_name(
            conn, store_id, clean_supplier_id, supplier_name
        )
        payable_id = _new_id("spinv")
        row = await conn.fetchrow(
            """
            INSERT INTO supplier_payable_invoices (
                id, store_id, supplier_id, supplier_name, invoice_id,
                inward_transaction_id, invoice_number, invoice_date,
                due_date, payable_amount, allocated_amount, status,
                notes, created_by
            )
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, 0.00, 'UNPAID', $11, $12)
            RETURNING *
            """,
            payable_id,
            store_id,
            clean_supplier_id,
            resolved_name,
            invoice_id,
            inward_transaction_id,
            invoice_number,
            invoice_date,
            due_date,
            amount,
            notes,
            created_by,
        )

        await conn.execute(
            """
            INSERT INTO supplier_ledger_entries (
                id, store_id, supplier_id, transaction_type, entry_date,
                reference_number, debit_amount, credit_amount, running_balance,
                description, source_type, source_id, created_by
            )
            VALUES ($1, $2, $3, 'PURCHASE_INVOICE', $4, $5, 0.00, $6, 0.00, $7, 'PURCHASE_INVOICE', $8, $9)
            ON CONFLICT DO NOTHING
            """,
            _new_id("sled"),
            store_id,
            clean_supplier_id,
            invoice_date,
            invoice_number,
            amount,
            f"Purchase Invoice {invoice_number} posted",
            invoice_id,
            created_by,
        )

        await _recalculate_running_balances(conn, store_id, clean_supplier_id)
        return _row_to_payable_out(row, today), True


    # -------------------------------------------------------------------------
    # 2. AUTOMATIC PAYMENT ALLOCATION SUGGESTION (OLDEST-INVOICE-FIRST)
    # -------------------------------------------------------------------------
    async def suggest_payment_allocations(
        self,
        store_id: str,
        supplier_id: str,
        amount: Decimal,
    ) -> AllocationSuggestionResponse:
        pay_amt = _dec(amount)
        if pay_amt <= ZERO:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "INVALID_AMOUNT", "message": "Payment amount must be greater than zero."},
            )

        today = date.today()
        async with self.pool.acquire() as conn:
            rows = await conn.fetch(
                """
                SELECT *
                  FROM supplier_payable_invoices
                 WHERE store_id = $1
                   AND supplier_id = $2
                   AND status IN ('UNPAID', 'PARTIALLY_PAID')
                   AND payable_amount > allocated_amount
                 ORDER BY invoice_date ASC, created_at ASC, id ASC
                """,
                store_id,
                supplier_id,
            )

        remaining = pay_amt
        suggestions: List[AllocationSuggestionItem] = []
        total_suggested = ZERO

        for r in rows:
            payable = _dec(r["payable_amount"])
            already_alloc = _dec(r["allocated_amount"])
            outstanding = (payable - already_alloc).quantize(Decimal("0.01"))
            if outstanding <= ZERO:
                continue

            alloc = min(remaining, outstanding).quantize(Decimal("0.01")) if remaining > ZERO else ZERO
            remaining = (remaining - alloc).quantize(Decimal("0.01"))
            total_suggested = (total_suggested + alloc).quantize(Decimal("0.01"))
            due_dt: Optional[date] = r["due_date"]
            is_overdue = bool(due_dt is not None and due_dt < today)

            suggestions.append(
                AllocationSuggestionItem(
                    payable_invoice_id=r["id"],
                    invoice_id=r["invoice_id"],
                    invoice_number=r["invoice_number"],
                    invoice_date=r["invoice_date"],
                    due_date=due_dt,
                    payable_amount=payable,
                    already_allocated=already_alloc,
                    outstanding_amount=outstanding,
                    suggested_allocation=alloc,
                    is_overdue=is_overdue,
                )
            )

        return AllocationSuggestionResponse(
            supplier_id=supplier_id,
            payment_amount=pay_amt,
            total_suggested_allocation=total_suggested,
            remaining_unallocated=remaining,
            suggestions=suggestions,
        )

    # -------------------------------------------------------------------------
    # 3. RECORD SUPPLIER PAYMENT (INVOICE-WISE / GENERAL / ADVANCE)
    # -------------------------------------------------------------------------
    async def record_payment(
        self,
        store_id: str,
        supplier_id: str,
        payload: SupplierPaymentCreate,
        created_by: str = "pharmacist",
        header_idempotency_key: Optional[str] = None,
    ) -> Tuple[SupplierPaymentOut, bool]:
        """Atomically record a supplier payment and optional invoice allocations."""
        idem_key = (header_idempotency_key or payload.idempotency_key or "").strip() or None
        pay_amount = _dec(payload.amount)
        if pay_amount <= ZERO:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "INVALID_AMOUNT", "message": "Payment amount must be greater than zero."},
            )

        # Deduplicate & validate allocation inputs before locking
        alloc_by_invoice: Dict[str, Decimal] = {}
        for item in payload.allocations:
            alloc_amt = _dec(item.allocated_amount)
            if alloc_amt <= ZERO:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "INVALID_ALLOCATION", "message": "Allocation amount must be greater than zero."},
                )
            if item.payable_invoice_id in alloc_by_invoice:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={
                        "code": "DUPLICATE_INVOICE_ALLOCATION",
                        "message": f"Invoice '{item.payable_invoice_id}' appears more than once in allocations.",
                    },
                )
            alloc_by_invoice[item.payable_invoice_id] = alloc_amt

        total_alloc = sum(alloc_by_invoice.values(), ZERO).quantize(Decimal("0.01"))
        if total_alloc > pay_amount:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={
                    "code": "ALLOCATION_EXCEEDS_PAYMENT",
                    "message": f"Total allocations ({total_alloc}) cannot exceed payment amount ({pay_amount}).",
                },
            )

        if payload.payment_type == PaymentType.ADVANCE_PAYMENT and alloc_by_invoice:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={
                    "code": "ADVANCE_CANNOT_ALLOCATE_IMMEDIATELY",
                    "message": "Advance payments cannot include immediate invoice allocations; use INVOICE_PAYMENT instead.",
                },
            )

        if payload.payment_type == PaymentType.INVOICE_PAYMENT and not alloc_by_invoice:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={
                    "code": "INVOICE_ALLOCATION_REQUIRED",
                    "message": "Invoice-wise payment requires at least one invoice allocation.",
                },
            )

        remaining_after_alloc = (pay_amount - total_alloc).quantize(Decimal("0.01"))
        if (
            payload.payment_type == PaymentType.INVOICE_PAYMENT
            and remaining_after_alloc > ZERO
            and not payload.retain_excess_as_advance
        ):
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={
                    "code": "UNALLOCATED_EXCESS_NOT_CONFIRMED",
                    "message": "Total allocations must equal payment amount unless excess is confirmed to be retained as supplier advance.",
                },
            )

        # Determine advance_retained_amount:
        # - ADVANCE_PAYMENT: entire amount is advance.
        # - INVOICE_PAYMENT: any remaining excess (when retain_excess_as_advance=True) is retained as advance.
        # - GENERAL_PAYMENT: unallocated remainder stays general unallocated (or advance if confirm_as_advance=True).
        if payload.payment_type == PaymentType.ADVANCE_PAYMENT:
            advance_retained = pay_amount
        elif payload.payment_type == PaymentType.INVOICE_PAYMENT:
            advance_retained = remaining_after_alloc
        else:
            advance_retained = remaining_after_alloc if payload.confirm_as_advance else ZERO

        async with self.pool.acquire() as conn:
            async with conn.transaction():
                await _lock_supplier_ledger(conn, store_id, supplier_id)

                # Idempotency check under lock
                if idem_key:
                    existing = await conn.fetchrow(
                        "SELECT * FROM supplier_payments WHERE store_id = $1 AND idempotency_key = $2",
                        store_id,
                        idem_key,
                    )
                    if existing:
                        return await self._build_payment_out(conn, existing), False

                # Lock and validate all targeted invoices in deterministic order
                locked_invoices: Dict[str, Any] = {}
                for inv_pk in sorted(alloc_by_invoice.keys()):
                    inv_row = await conn.fetchrow(
                        """
                        SELECT * FROM supplier_payable_invoices
                         WHERE id = $1 AND store_id = $2
                         FOR UPDATE
                        """,
                        inv_pk,
                        store_id,
                    )
                    if not inv_row:
                        raise HTTPException(
                            status_code=status.HTTP_404_NOT_FOUND,
                            detail={
                                "code": "PAYABLE_INVOICE_NOT_FOUND",
                                "message": f"Payable invoice '{inv_pk}' not found in store '{store_id}'.",
                            },
                        )
                    if inv_row["supplier_id"] != supplier_id:
                        raise HTTPException(
                            status_code=status.HTTP_400_BAD_REQUEST,
                            detail={
                                "code": "INVOICE_SUPPLIER_MISMATCH",
                                "message": f"Invoice '{inv_row['invoice_number']}' does not belong to supplier '{supplier_id}'.",
                            },
                        )
                    if inv_row["status"] not in ("UNPAID", "PARTIALLY_PAID"):
                        raise HTTPException(
                            status_code=status.HTTP_400_BAD_REQUEST,
                            detail={
                                "code": "INVOICE_NOT_PAYABLE",
                                "message": f"Invoice '{inv_row['invoice_number']}' is already '{inv_row['status']}'.",
                            },
                        )
                    outstanding = (_dec(inv_row["payable_amount"]) - _dec(inv_row["allocated_amount"])).quantize(
                        Decimal("0.01")
                    )
                    req_alloc = alloc_by_invoice[inv_pk]
                    if req_alloc > outstanding:
                        raise HTTPException(
                            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                            detail={
                                "code": "ALLOCATION_EXCEEDS_INVOICE_OUTSTANDING",
                                "message": f"Allocation ({req_alloc}) exceeds outstanding balance ({outstanding}) for invoice '{inv_row['invoice_number']}'.",
                            },
                        )
                    locked_invoices[inv_pk] = inv_row

                resolved_name, _, _ = await _resolve_supplier_name(
                    conn, store_id, supplier_id, payload.supplier_name
                )
                payment_id = _new_id("spay")
                pay_row = await conn.fetchrow(
                    """
                    INSERT INTO supplier_payments (
                        id, store_id, supplier_id, supplier_name, payment_type,
                        payment_date, amount, allocated_amount, advance_retained_amount,
                        payment_mode, reference_number, notes, status,
                        idempotency_key, created_by
                    )
                    VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, 'POSTED', $13, $14)
                    RETURNING *
                    """,
                    payment_id,
                    store_id,
                    supplier_id,
                    resolved_name,
                    payload.payment_type.value,
                    payload.payment_date,
                    pay_amount,
                    total_alloc,
                    advance_retained,
                    payload.payment_mode.value,
                    payload.reference_number,
                    payload.notes,
                    idem_key,
                    created_by,
                )

                # Ledger Debit entry for the payment
                desc_prefix = {
                    PaymentType.INVOICE_PAYMENT: "Supplier invoice payment",
                    PaymentType.GENERAL_PAYMENT: "General supplier payment (unallocated)",
                    PaymentType.ADVANCE_PAYMENT: "Supplier advance payment",
                }[payload.payment_type]
                ref_note = f" (Ref: {payload.reference_number})" if payload.reference_number else ""
                await conn.execute(
                    """
                    INSERT INTO supplier_ledger_entries (
                        id, store_id, supplier_id, transaction_type, entry_date,
                        reference_number, debit_amount, credit_amount, running_balance,
                        description, source_type, source_id, idempotency_key, created_by
                    )
                    VALUES ($1, $2, $3, $4, $5, $6, $7, 0.00, 0.00, $8, 'SUPPLIER_PAYMENT', $9, $10, $11)
                    """,
                    _new_id("sled"),
                    store_id,
                    supplier_id,
                    payload.payment_type.value,
                    payload.payment_date,
                    payload.reference_number,
                    pay_amount,
                    f"{desc_prefix} via {payload.payment_mode.value}{ref_note}",
                    payment_id,
                    f"pay:{idem_key}" if idem_key else None,
                    created_by,
                )

                # Apply invoice allocations
                for inv_pk, req_alloc in alloc_by_invoice.items():
                    inv_row = locked_invoices[inv_pk]
                    new_alloc = (_dec(inv_row["allocated_amount"]) + req_alloc).quantize(Decimal("0.01"))
                    payable_amt = _dec(inv_row["payable_amount"])
                    new_status = "PAID" if new_alloc >= payable_amt else "PARTIALLY_PAID"

                    await conn.execute(
                        """
                        UPDATE supplier_payable_invoices
                           SET allocated_amount = $1, status = $2, updated_at = NOW()
                         WHERE id = $3
                        """,
                        new_alloc,
                        new_status,
                        inv_pk,
                    )

                    alloc_id = _new_id("salloc")
                    await conn.execute(
                        """
                        INSERT INTO supplier_payment_allocations (
                            id, store_id, supplier_id, payment_id, payable_invoice_id,
                            allocated_amount, allocation_date, status, created_by
                        )
                        VALUES ($1, $2, $3, $4, $5, $6, $7, 'ACTIVE', $8)
                        """,
                        alloc_id,
                        store_id,
                        supplier_id,
                        payment_id,
                        inv_pk,
                        req_alloc,
                        payload.payment_date,
                        created_by,
                    )

                    # Auditable allocation entry (0 debit / 0 credit so total balance is not double-counted)
                    await conn.execute(
                        """
                        INSERT INTO supplier_ledger_entries (
                            id, store_id, supplier_id, transaction_type, entry_date,
                            reference_number, debit_amount, credit_amount, running_balance,
                            description, source_type, source_id, created_by
                        )
                        VALUES ($1, $2, $3, 'PAYMENT_ALLOCATION', $4, $5, 0.00, 0.00, 0.00, $6, 'PAYMENT_ALLOCATION', $7, $8)
                        """,
                        _new_id("sled"),
                        store_id,
                        supplier_id,
                        payload.payment_date,
                        inv_row["invoice_number"],
                        f"Allocated Rs. {req_alloc:.2f} from payment {payment_id} to invoice {inv_row['invoice_number']}",
                        alloc_id,
                        created_by,
                    )

                await _recalculate_running_balances(conn, store_id, supplier_id)
                return await self._build_payment_out(conn, pay_row), True

    # -------------------------------------------------------------------------
    # 4. ALLOCATE UNALLOCATED / ADVANCE PAYMENT TO INVOICES
    # -------------------------------------------------------------------------
    async def allocate_existing_payment(
        self,
        store_id: str,
        supplier_id: str,
        payment_id: str,
        payload: AllocatePaymentRequest,
        created_by: str = "pharmacist",
    ) -> SupplierPaymentOut:
        """Allocate remaining unallocated or advance balance from a posted payment to invoices."""
        alloc_date = payload.allocation_date or date.today()
        alloc_by_invoice: Dict[str, Decimal] = {}
        for item in payload.allocations:
            amt = _dec(item.allocated_amount)
            if amt <= ZERO:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "INVALID_ALLOCATION", "message": "Allocation must be greater than zero."},
                )
            if item.payable_invoice_id in alloc_by_invoice:
                raise HTTPException(
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "DUPLICATE_INVOICE_ALLOCATION", "message": "Duplicate invoice in allocation list."},
                )
            alloc_by_invoice[item.payable_invoice_id] = amt

        total_new_alloc = sum(alloc_by_invoice.values(), ZERO).quantize(Decimal("0.01"))

        async with self.pool.acquire() as conn:
            async with conn.transaction():
                await _lock_supplier_ledger(conn, store_id, supplier_id)

                pay_row = await conn.fetchrow(
                    """
                    SELECT * FROM supplier_payments
                     WHERE id = $1 AND store_id = $2 AND supplier_id = $3
                     FOR UPDATE
                    """,
                    payment_id,
                    store_id,
                    supplier_id,
                )
                if not pay_row:
                    raise HTTPException(
                        status_code=status.HTTP_404_NOT_FOUND,
                        detail={"code": "PAYMENT_NOT_FOUND", "message": f"Payment '{payment_id}' not found."},
                    )
                if pay_row["status"] != "POSTED":
                    raise HTTPException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        detail={"code": "PAYMENT_NOT_POSTED", "message": "Cannot allocate a reversed payment."},
                    )

                available = (_dec(pay_row["amount"]) - _dec(pay_row["allocated_amount"])).quantize(Decimal("0.01"))
                if total_new_alloc > available:
                    raise HTTPException(
                        status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                        detail={
                            "code": "ALLOCATION_EXCEEDS_AVAILABLE",
                            "message": f"Requested allocation ({total_new_alloc}) exceeds unallocated payment balance ({available}).",
                        },
                    )

                for inv_pk in sorted(alloc_by_invoice.keys()):
                    inv_row = await conn.fetchrow(
                        """
                        SELECT * FROM supplier_payable_invoices
                         WHERE id = $1 AND store_id = $2
                         FOR UPDATE
                        """,
                        inv_pk,
                        store_id,
                    )
                    if not inv_row or inv_row["supplier_id"] != supplier_id:
                        raise HTTPException(
                            status_code=status.HTTP_400_BAD_REQUEST,
                            detail={"code": "INVALID_INVOICE", "message": f"Invoice '{inv_pk}' does not belong to supplier '{supplier_id}'."},
                        )
                    outstanding = (_dec(inv_row["payable_amount"]) - _dec(inv_row["allocated_amount"])).quantize(
                        Decimal("0.01")
                    )
                    req_alloc = alloc_by_invoice[inv_pk]
                    if req_alloc > outstanding:
                        raise HTTPException(
                            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                            detail={
                                "code": "ALLOCATION_EXCEEDS_INVOICE_OUTSTANDING",
                                "message": f"Allocation ({req_alloc}) exceeds outstanding ({outstanding}) on invoice {inv_row['invoice_number']}.",
                            },
                        )

                    new_inv_alloc = (_dec(inv_row["allocated_amount"]) + req_alloc).quantize(Decimal("0.01"))
                    new_inv_status = "PAID" if new_inv_alloc >= _dec(inv_row["payable_amount"]) else "PARTIALLY_PAID"
                    await conn.execute(
                        """
                        UPDATE supplier_payable_invoices
                           SET allocated_amount = $1, status = $2, updated_at = NOW()
                         WHERE id = $3
                        """,
                        new_inv_alloc,
                        new_inv_status,
                        inv_pk,
                    )

                    alloc_id = _new_id("salloc")
                    await conn.execute(
                        """
                        INSERT INTO supplier_payment_allocations (
                            id, store_id, supplier_id, payment_id, payable_invoice_id,
                            allocated_amount, allocation_date, status, created_by
                        )
                        VALUES ($1, $2, $3, $4, $5, $6, $7, 'ACTIVE', $8)
                        """,
                        alloc_id,
                        store_id,
                        supplier_id,
                        payment_id,
                        inv_pk,
                        req_alloc,
                        alloc_date,
                        created_by,
                    )

                    await conn.execute(
                        """
                        INSERT INTO supplier_ledger_entries (
                            id, store_id, supplier_id, transaction_type, entry_date,
                            reference_number, debit_amount, credit_amount, running_balance,
                            description, source_type, source_id, created_by
                        )
                        VALUES ($1, $2, $3, 'PAYMENT_ALLOCATION', $4, $5, 0.00, 0.00, 0.00, $6, 'PAYMENT_ALLOCATION', $7, $8)
                        """,
                        _new_id("sled"),
                        store_id,
                        supplier_id,
                        alloc_date,
                        inv_row["invoice_number"],
                        f"Allocated Rs. {req_alloc:.2f} from advance/payment {payment_id} to invoice {inv_row['invoice_number']}",
                        alloc_id,
                        created_by,
                    )

                new_pay_alloc = (_dec(pay_row["allocated_amount"]) + total_new_alloc).quantize(Decimal("0.01"))
                new_adv_retained = max(
                    ZERO, (_dec(pay_row["advance_retained_amount"]) - total_new_alloc).quantize(Decimal("0.01"))
                )
                updated_pay = await conn.fetchrow(
                    """
                    UPDATE supplier_payments
                       SET allocated_amount = $1, advance_retained_amount = $2
                     WHERE id = $3
                 RETURNING *
                    """,
                    new_pay_alloc,
                    new_adv_retained,
                    payment_id,
                )

                await _recalculate_running_balances(conn, store_id, supplier_id)
                return await self._build_payment_out(conn, updated_pay)

    # -------------------------------------------------------------------------
    # 5. PAYMENT REVERSAL (AUDITABLE — NEVER DELETES ORIGINAL POSTED ENTRY)
    # -------------------------------------------------------------------------
    async def reverse_payment(
        self,
        store_id: str,
        supplier_id: str,
        payment_id: str,
        reason: str,
        reversed_by: str = "pharmacist",
    ) -> SupplierPaymentOut:
        clean_reason = (reason or "").strip()
        if len(clean_reason) < 3:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "REVERSAL_REASON_REQUIRED", "message": "A reversal reason is required."},
            )

        async with self.pool.acquire() as conn:
            async with conn.transaction():
                await _lock_supplier_ledger(conn, store_id, supplier_id)

                pay_row = await conn.fetchrow(
                    """
                    SELECT * FROM supplier_payments
                     WHERE id = $1 AND store_id = $2 AND supplier_id = $3
                     FOR UPDATE
                    """,
                    payment_id,
                    store_id,
                    supplier_id,
                )
                if not pay_row:
                    raise HTTPException(
                        status_code=status.HTTP_404_NOT_FOUND,
                        detail={"code": "PAYMENT_NOT_FOUND", "message": f"Payment '{payment_id}' not found."},
                    )
                if pay_row["status"] == "REVERSED":
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail={"code": "PAYMENT_ALREADY_REVERSED", "message": "This payment has already been reversed."},
                    )

                # Reverse all active allocations & restore invoice outstanding balances
                alloc_rows = await conn.fetch(
                    """
                    SELECT * FROM supplier_payment_allocations
                     WHERE payment_id = $1 AND status = 'ACTIVE'
                     ORDER BY payable_invoice_id ASC
                    """,
                    payment_id,
                )
                for alloc in alloc_rows:
                    inv_row = await conn.fetchrow(
                        "SELECT * FROM supplier_payable_invoices WHERE id = $1 FOR UPDATE",
                        alloc["payable_invoice_id"],
                    )
                    if inv_row:
                        restored_alloc = max(
                            ZERO,
                            (_dec(inv_row["allocated_amount"]) - _dec(alloc["allocated_amount"])).quantize(
                                Decimal("0.01")
                            ),
                        )
                        restored_status = "UNPAID" if restored_alloc == ZERO else "PARTIALLY_PAID"
                        await conn.execute(
                            """
                            UPDATE supplier_payable_invoices
                               SET allocated_amount = $1, status = $2, updated_at = NOW()
                             WHERE id = $3
                            """,
                            restored_alloc,
                            restored_status,
                            inv_row["id"],
                        )
                    await conn.execute(
                        """
                        UPDATE supplier_payment_allocations
                           SET status = 'REVERSED', reversed_at = NOW()
                         WHERE id = $1
                        """,
                        alloc["id"],
                    )

                now_utc = datetime.now(timezone.utc)
                updated_pay = await conn.fetchrow(
                    """
                    UPDATE supplier_payments
                       SET status = 'REVERSED',
                           allocated_amount = 0.00,
                           advance_retained_amount = 0.00,
                           reversed_at = $1,
                           reversed_by = $2,
                           reversal_reason = $3
                     WHERE id = $4
                 RETURNING *
                    """,
                    now_utc,
                    reversed_by,
                    clean_reason,
                    payment_id,
                )

                # Append auditable Credit reversal entry (reverses original Debit)
                await conn.execute(
                    """
                    INSERT INTO supplier_ledger_entries (
                        id, store_id, supplier_id, transaction_type, entry_date,
                        reference_number, debit_amount, credit_amount, running_balance,
                        description, source_type, source_id, created_by
                    )
                    VALUES ($1, $2, $3, 'PAYMENT_REVERSAL', $4, $5, 0.00, $6, 0.00, $7, 'SUPPLIER_PAYMENT', $8, $9)
                    """,
                    _new_id("sled"),
                    store_id,
                    supplier_id,
                    date.today(),
                    pay_row["reference_number"] or payment_id,
                    _dec(pay_row["amount"]),
                    f"Reversal of payment {payment_id}: {clean_reason}",
                    payment_id,
                    reversed_by,
                )

                await _recalculate_running_balances(conn, store_id, supplier_id)
                return await self._build_payment_out(conn, updated_pay)

    # -------------------------------------------------------------------------
    # 6. OPENING BALANCES (PAYABLE OR ADVANCE) & AUTHORIZED REVERSAL
    # -------------------------------------------------------------------------
    async def create_opening_balance(
        self,
        store_id: str,
        supplier_id: str,
        payload: OpeningBalanceCreate,
        created_by: str = "pharmacist",
    ) -> OpeningBalanceOut:
        amt = _dec(payload.amount)
        if amt <= ZERO:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "INVALID_AMOUNT", "message": "Opening balance amount must be greater than zero."},
            )

        async with self.pool.acquire() as conn:
            async with conn.transaction():
                await _lock_supplier_ledger(conn, store_id, supplier_id)

                dup = await conn.fetchrow(
                    """
                    SELECT id FROM supplier_opening_balances
                     WHERE store_id = $1 AND supplier_id = $2
                       AND balance_type = $3 AND status = 'ACTIVE'
                    """,
                    store_id,
                    supplier_id,
                    payload.balance_type.value,
                )
                if dup:
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail={
                            "code": "DUPLICATE_OPENING_BALANCE",
                            "message": f"An active {payload.balance_type.value} entry already exists for this supplier. Reverse it first to correct.",
                        },
                    )

                resolved_name, _, _ = await _resolve_supplier_name(
                    conn, store_id, supplier_id, payload.supplier_name
                )
                opening_id = _new_id("sopen")
                row = await conn.fetchrow(
                    """
                    INSERT INTO supplier_opening_balances (
                        id, store_id, supplier_id, supplier_name, balance_type,
                        amount, allocated_amount, effective_date, reference_number,
                        description, notes, status, created_by
                    )
                    VALUES ($1, $2, $3, $4, $5, $6, 0.00, $7, $8, $9, $10, 'ACTIVE', $11)
                    RETURNING *
                    """,
                    opening_id,
                    store_id,
                    supplier_id,
                    resolved_name,
                    payload.balance_type.value,
                    amt,
                    payload.effective_date,
                    payload.reference_number,
                    payload.description,
                    payload.notes,
                    created_by,
                )

                is_payable = payload.balance_type == OpeningBalanceType.OPENING_PAYABLE
                debit = ZERO if is_payable else amt
                credit = amt if is_payable else ZERO
                desc = (
                    payload.description
                    or ("Opening payable balance" if is_payable else "Opening supplier advance balance")
                )

                await conn.execute(
                    """
                    INSERT INTO supplier_ledger_entries (
                        id, store_id, supplier_id, transaction_type, entry_date,
                        reference_number, debit_amount, credit_amount, running_balance,
                        description, source_type, source_id, created_by
                    )
                    VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 0.00, $9, 'OPENING_BALANCE', $10, $11)
                    """,
                    _new_id("sled"),
                    store_id,
                    supplier_id,
                    payload.balance_type.value,
                    payload.effective_date,
                    payload.reference_number or opening_id,
                    debit,
                    credit,
                    desc,
                    opening_id,
                    created_by,
                )

                await _recalculate_running_balances(conn, store_id, supplier_id)
                return _row_to_opening_out(row)

    async def reverse_opening_balance(
        self,
        store_id: str,
        supplier_id: str,
        opening_balance_id: str,
        reason: str,
        reversed_by: str = "pharmacist",
    ) -> OpeningBalanceOut:
        clean_reason = (reason or "").strip()
        if len(clean_reason) < 3:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail={"code": "REVERSAL_REASON_REQUIRED", "message": "Reversal reason is required."},
            )

        async with self.pool.acquire() as conn:
            async with conn.transaction():
                await _lock_supplier_ledger(conn, store_id, supplier_id)

                row = await conn.fetchrow(
                    """
                    SELECT * FROM supplier_opening_balances
                     WHERE id = $1 AND store_id = $2 AND supplier_id = $3
                     FOR UPDATE
                    """,
                    opening_balance_id,
                    store_id,
                    supplier_id,
                )
                if not row:
                    raise HTTPException(
                        status_code=status.HTTP_404_NOT_FOUND,
                        detail={"code": "OPENING_BALANCE_NOT_FOUND", "message": "Opening balance entry not found."},
                    )
                if row["status"] == "REVERSED":
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail={"code": "ALREADY_REVERSED", "message": "Opening balance already reversed."},
                    )

                updated = await conn.fetchrow(
                    """
                    UPDATE supplier_opening_balances
                       SET status = 'REVERSED',
                           reversed_at = NOW(),
                           reversed_by = $1,
                           reversal_reason = $2
                     WHERE id = $3
                 RETURNING *
                    """,
                    reversed_by,
                    clean_reason,
                    opening_balance_id,
                )

                amt = _dec(row["amount"])
                was_payable = row["balance_type"] == OpeningBalanceType.OPENING_PAYABLE.value
                # Reverse payable with Debit; reverse advance with Credit
                debit = amt if was_payable else ZERO
                credit = ZERO if was_payable else amt

                await conn.execute(
                    """
                    INSERT INTO supplier_ledger_entries (
                        id, store_id, supplier_id, transaction_type, entry_date,
                        reference_number, debit_amount, credit_amount, running_balance,
                        description, source_type, source_id, created_by
                    )
                    VALUES ($1, $2, $3, 'OPENING_REVERSAL', $4, $5, $6, $7, 0.00, $8, 'OPENING_BALANCE', $9, $10)
                    """,
                    _new_id("sled"),
                    store_id,
                    supplier_id,
                    date.today(),
                    row["reference_number"] or opening_balance_id,
                    debit,
                    credit,
                    f"Reversal of {row['balance_type']} ({opening_balance_id}): {clean_reason}",
                    opening_balance_id,
                    reversed_by,
                )

                await _recalculate_running_balances(conn, store_id, supplier_id)
                return _row_to_opening_out(updated)

    async def create_financial_adjustment(
        self,
        store_id: str,
        supplier_id: str,
        payload: FinancialAdjustmentCreate,
        created_by: str = "pharmacist",
    ) -> LedgerEntryOut:
        amt = _dec(payload.amount)
        debit = amt if payload.direction == "DEBIT" else ZERO
        credit = amt if payload.direction == "CREDIT" else ZERO

        async with self.pool.acquire() as conn:
            async with conn.transaction():
                await _lock_supplier_ledger(conn, store_id, supplier_id)

                if payload.idempotency_key:
                    existing = await conn.fetchrow(
                        "SELECT * FROM supplier_ledger_entries WHERE store_id = $1 AND idempotency_key = $2",
                        store_id,
                        payload.idempotency_key,
                    )
                    if existing:
                        return _row_to_ledger_entry_out(existing)

                entry_id = _new_id("sled")
                await conn.execute(
                    """
                    INSERT INTO supplier_ledger_entries (
                        id, store_id, supplier_id, transaction_type, entry_date,
                        reference_number, debit_amount, credit_amount, running_balance,
                        description, source_type, source_id, idempotency_key, created_by
                    )
                    VALUES ($1, $2, $3, 'FINANCIAL_ADJUSTMENT', $4, $5, $6, $7, 0.00, $8, 'ADJUSTMENT', $1, $9, $10)
                    """,
                    entry_id,
                    store_id,
                    supplier_id,
                    payload.entry_date,
                    payload.reference_number,
                    debit,
                    credit,
                    payload.description,
                    payload.idempotency_key,
                    created_by,
                )

                await _recalculate_running_balances(conn, store_id, supplier_id)
                row = await conn.fetchrow("SELECT * FROM supplier_ledger_entries WHERE id = $1", entry_id)
                return _row_to_ledger_entry_out(row)

    # -------------------------------------------------------------------------
    # 7. SUMMARY, CENTRAL LEDGER, STATEMENT & REPORTS
    # -------------------------------------------------------------------------
    async def _compute_supplier_summary(
        self,
        conn: asyncpg.Connection,
        store_id: str,
        supplier_id: str,
        supplier_name: str,
        phone: Optional[str],
        supplier_code: Optional[str],
        today: date,
    ) -> SupplierLedgerSummary:
        # Active opening balances
        open_rows = await conn.fetch(
            """
            SELECT balance_type, amount, allocated_amount
              FROM supplier_opening_balances
             WHERE store_id = $1 AND supplier_id = $2 AND status = 'ACTIVE'
            """,
            store_id,
            supplier_id,
        )
        opening_payable = ZERO
        opening_payable_remaining = ZERO
        opening_advance = ZERO
        opening_advance_remaining = ZERO
        for r in open_rows:
            amt = _dec(r["amount"])
            rem = (amt - _dec(r["allocated_amount"])).quantize(Decimal("0.01"))
            if r["balance_type"] == "OPENING_PAYABLE":
                opening_payable += amt
                opening_payable_remaining += rem
            elif r["balance_type"] == "OPENING_ADVANCE":
                opening_advance += amt
                opening_advance_remaining += rem

        # Active payable invoices
        inv_rows = await conn.fetch(
            """
            SELECT payable_amount, allocated_amount, due_date, status
              FROM supplier_payable_invoices
             WHERE store_id = $1 AND supplier_id = $2 AND status <> 'REVERSED'
            """,
            store_id,
            supplier_id,
        )
        total_purchases = ZERO
        invoice_outstanding = ZERO
        overdue_amount = ZERO
        unpaid_count = 0
        overdue_count = 0
        for r in inv_rows:
            pay_amt = _dec(r["payable_amount"])
            alloc_amt = _dec(r["allocated_amount"])
            out_amt = (pay_amt - alloc_amt).quantize(Decimal("0.01"))
            total_purchases += pay_amt
            if out_amt > ZERO and r["status"] in ("UNPAID", "PARTIALLY_PAID"):
                invoice_outstanding += out_amt
                unpaid_count += 1
                if r["due_date"] is not None and r["due_date"] < today:
                    overdue_amount += out_amt
                    overdue_count += 1

        # Posted payments
        pay_rows = await conn.fetch(
            """
            SELECT amount, allocated_amount
              FROM supplier_payments
             WHERE store_id = $1 AND supplier_id = $2 AND status = 'POSTED'
            """,
            store_id,
            supplier_id,
        )
        total_payments = ZERO
        payment_unallocated = ZERO
        for r in pay_rows:
            amt = _dec(r["amount"])
            alloc = _dec(r["allocated_amount"])
            total_payments += amt
            unalloc = (amt - alloc).quantize(Decimal("0.01"))
            if unalloc > ZERO:
                payment_unallocated += unalloc

        # Adjustments / credit notes net impact (separate from invoices/payments)
        adj_row = await conn.fetchrow(
            """
            SELECT COALESCE(SUM(credit_amount - debit_amount), 0) AS adj_net
              FROM supplier_ledger_entries
             WHERE store_id = $1 AND supplier_id = $2
               AND transaction_type IN ('CREDIT_NOTE', 'FINANCIAL_ADJUSTMENT')
            """,
            store_id,
            supplier_id,
        )
        adj_net = _dec(adj_row["adj_net"] if adj_row else ZERO)

        gross_outstanding = (invoice_outstanding + opening_payable_remaining).quantize(Decimal("0.01"))
        if adj_net > ZERO:
            gross_outstanding = (gross_outstanding + adj_net).quantize(Decimal("0.01"))
        available_advance = (payment_unallocated + opening_advance_remaining).quantize(Decimal("0.01"))
        if adj_net < ZERO:
            available_advance = (available_advance + abs(adj_net)).quantize(Decimal("0.01"))
        net_position = (gross_outstanding - available_advance).quantize(Decimal("0.01"))

        return SupplierLedgerSummary(
            supplier_id=supplier_id,
            supplier_name=supplier_name,
            phone=phone,
            supplier_code=supplier_code,
            opening_payable=opening_payable.quantize(Decimal("0.01")),
            opening_advance=opening_advance.quantize(Decimal("0.01")),
            total_purchases=total_purchases.quantize(Decimal("0.01")),
            total_payments=total_payments.quantize(Decimal("0.01")),
            gross_outstanding_payable=gross_outstanding,
            available_advance=available_advance,
            net_supplier_position=net_position,
            overdue_amount=overdue_amount.quantize(Decimal("0.01")),
            unpaid_invoice_count=unpaid_count,
            overdue_invoice_count=overdue_count,
        )

    async def list_central_ledger(
        self,
        store_id: str,
        filter_type: SupplierLedgerFilter = SupplierLedgerFilter.ALL,
        search: Optional[str] = None,
    ) -> CentralSupplierLedgerResponse:
        today = date.today()
        q = (search or "").strip()

        async with self.pool.acquire() as conn:
            directory = await _resolve_supplier_directory(conn, store_id)
            summaries: List[SupplierLedgerSummary] = []

            for sid, info in sorted(
                directory.items(), key=lambda kv: (kv[1].get("supplier_name") or "").lower()
            ):
                name = info.get("supplier_name") or sid
                phone = info.get("phone")
                if q and not matches_search(q, name, phone):
                    continue
                summary = await self._compute_supplier_summary(
                    conn,
                    store_id,
                    sid,
                    name,
                    phone,
                    info.get("supplier_code"),
                    today,
                )
                if filter_type == SupplierLedgerFilter.OUTSTANDING and summary.gross_outstanding_payable <= ZERO:
                    continue
                if filter_type == SupplierLedgerFilter.ADVANCE and summary.available_advance <= ZERO:
                    continue
                if filter_type == SupplierLedgerFilter.OVERDUE and summary.overdue_amount <= ZERO:
                    continue
                if filter_type == SupplierLedgerFilter.ZERO and not (
                    summary.gross_outstanding_payable == ZERO and summary.available_advance == ZERO
                ):
                    continue
                summaries.append(summary)

        return CentralSupplierLedgerResponse(
            store_id=store_id,
            filter=filter_type.value,
            search=search,
            supplier_count=len(summaries),
            total_purchases=sum((s.total_purchases for s in summaries), ZERO).quantize(Decimal("0.01")),
            total_payments=sum((s.total_payments for s in summaries), ZERO).quantize(Decimal("0.01")),
            total_gross_outstanding=sum((s.gross_outstanding_payable for s in summaries), ZERO).quantize(
                Decimal("0.01")
            ),
            total_available_advance=sum((s.available_advance for s in summaries), ZERO).quantize(Decimal("0.01")),
            total_net_payable=sum((s.net_supplier_position for s in summaries), ZERO).quantize(Decimal("0.01")),
            total_overdue=sum((s.overdue_amount for s in summaries), ZERO).quantize(Decimal("0.01")),
            suppliers=summaries,
        )

    async def get_supplier_statement(
        self,
        store_id: str,
        supplier_id: str,
        from_date: Optional[date] = None,
        to_date: Optional[date] = None,
    ) -> SupplierStatementResponse:
        today = date.today()
        async with self.pool.acquire() as conn:
            supplier_name, phone, supplier_code = await _resolve_supplier_name(conn, store_id, supplier_id)
            summary = await self._compute_supplier_summary(
                conn, store_id, supplier_id, supplier_name, phone, supplier_code, today
            )

            # Opening balance before from_date (or 0 if no from_date)
            opening_balance = ZERO
            if from_date is not None:
                prior = await conn.fetchrow(
                    """
                    SELECT COALESCE(SUM(credit_amount - debit_amount), 0) AS prior_bal
                      FROM supplier_ledger_entries
                     WHERE store_id = $1 AND supplier_id = $2 AND entry_date < $3
                    """,
                    store_id,
                    supplier_id,
                    from_date,
                )
                opening_balance = _dec(prior["prior_bal"] if prior else ZERO)

            # Filtered chronological entries
            conditions = ["store_id = $1", "supplier_id = $2"]
            params: List[Any] = [store_id, supplier_id]
            if from_date is not None:
                params.append(from_date)
                conditions.append(f"entry_date >= ${len(params)}")
            if to_date is not None:
                params.append(to_date)
                conditions.append(f"entry_date <= ${len(params)}")

            entry_rows = await conn.fetch(
                f"""
                SELECT * FROM supplier_ledger_entries
                 WHERE {' AND '.join(conditions)}
                 ORDER BY entry_date ASC, seq_no ASC
                """,
                *params,
            )
            entries = [_row_to_ledger_entry_out(r) for r in entry_rows]
            closing_balance = entries[-1].running_balance if entries else opening_balance

            inv_rows = await conn.fetch(
                """
                SELECT * FROM supplier_payable_invoices
                 WHERE store_id = $1 AND supplier_id = $2 AND status <> 'REVERSED'
                 ORDER BY invoice_date ASC, created_at ASC
                """,
                store_id,
                supplier_id,
            )
            outstanding_invoices = [_row_to_payable_out(r, today) for r in inv_rows]

            pay_rows = await conn.fetch(
                """
                SELECT * FROM supplier_payments
                 WHERE store_id = $1 AND supplier_id = $2
                 ORDER BY payment_date DESC, created_at DESC
                """,
                store_id,
                supplier_id,
            )
            payments = [await self._build_payment_out(conn, r) for r in pay_rows]

            open_rows = await conn.fetch(
                """
                SELECT * FROM supplier_opening_balances
                 WHERE store_id = $1 AND supplier_id = $2
                 ORDER BY effective_date ASC, created_at ASC
                """,
                store_id,
                supplier_id,
            )
            opening_balances = [_row_to_opening_out(r) for r in open_rows]

        return SupplierStatementResponse(
            store_id=store_id,
            supplier_id=supplier_id,
            supplier_name=supplier_name,
            phone=phone,
            from_date=from_date,
            to_date=to_date,
            opening_balance=opening_balance,
            closing_balance=closing_balance,
            summary=summary,
            entries=entries,
            outstanding_invoices=outstanding_invoices,
            payments=payments,
            opening_balances=opening_balances,
        )

    async def list_outstanding_invoices_report(
        self,
        store_id: str,
        supplier_id: Optional[str] = None,
        overdue_only: bool = False,
        from_date: Optional[date] = None,
        to_date: Optional[date] = None,
    ) -> List[SupplierPayableInvoiceOut]:
        today = date.today()
        conditions = ["store_id = $1", "status IN ('UNPAID', 'PARTIALLY_PAID')", "payable_amount > allocated_amount"]
        params: List[Any] = [store_id]
        if supplier_id:
            params.append(supplier_id)
            conditions.append(f"supplier_id = ${len(params)}")
        if overdue_only:
            params.append(today)
            conditions.append(f"due_date IS NOT NULL AND due_date < ${len(params)}")
        if from_date:
            params.append(from_date)
            conditions.append(f"invoice_date >= ${len(params)}")
        if to_date:
            params.append(to_date)
            conditions.append(f"invoice_date <= ${len(params)}")

        async with self.pool.acquire() as conn:
            rows = await conn.fetch(
                f"""
                SELECT * FROM supplier_payable_invoices
                 WHERE {' AND '.join(conditions)}
                 ORDER BY invoice_date ASC, created_at ASC
                """,
                *params,
            )
        return [_row_to_payable_out(r, today) for r in rows]

    async def list_payment_history_report(
        self,
        store_id: str,
        supplier_id: Optional[str] = None,
        from_date: Optional[date] = None,
        to_date: Optional[date] = None,
    ) -> List[SupplierPaymentOut]:
        conditions = ["store_id = $1"]
        params: List[Any] = [store_id]
        if supplier_id:
            params.append(supplier_id)
            conditions.append(f"supplier_id = ${len(params)}")
        if from_date:
            params.append(from_date)
            conditions.append(f"payment_date >= ${len(params)}")
        if to_date:
            params.append(to_date)
            conditions.append(f"payment_date <= ${len(params)}")

        async with self.pool.acquire() as conn:
            rows = await conn.fetch(
                f"""
                SELECT * FROM supplier_payments
                 WHERE {' AND '.join(conditions)}
                 ORDER BY payment_date DESC, created_at DESC
                """,
                *params,
            )
            return [await self._build_payment_out(conn, r) for r in rows]

    async def _build_payment_out(self, conn: asyncpg.Connection, row: Any) -> SupplierPaymentOut:
        alloc_rows = await conn.fetch(
            """
            SELECT a.*, i.invoice_number
              FROM supplier_payment_allocations a
              JOIN supplier_payable_invoices i ON i.id = a.payable_invoice_id
             WHERE a.payment_id = $1
             ORDER BY a.created_at ASC
            """,
            row["id"],
        )
        allocations = [
            PaymentAllocationOut(
                id=a["id"],
                payment_id=a["payment_id"],
                opening_balance_id=a["opening_balance_id"],
                payable_invoice_id=a["payable_invoice_id"],
                invoice_number=a["invoice_number"],
                allocated_amount=_dec(a["allocated_amount"]),
                allocation_date=a["allocation_date"],
                status=a["status"],
                created_by=a["created_by"],
                created_at=a["created_at"],
            )
            for a in alloc_rows
        ]
        amt = _dec(row["amount"])
        alloc = _dec(row["allocated_amount"])
        unalloc = (amt - alloc).quantize(Decimal("0.01")) if row["status"] == "POSTED" else ZERO
        return SupplierPaymentOut(
            id=row["id"],
            store_id=row["store_id"],
            supplier_id=row["supplier_id"],
            supplier_name=row["supplier_name"],
            payment_type=row["payment_type"],
            payment_date=row["payment_date"],
            amount=amt,
            allocated_amount=alloc,
            unallocated_amount=unalloc,
            advance_retained_amount=_dec(row["advance_retained_amount"]),
            payment_mode=row["payment_mode"],
            reference_number=row["reference_number"],
            notes=row["notes"],
            status=row["status"],
            reversed_at=row["reversed_at"],
            reversed_by=row["reversed_by"],
            reversal_reason=row["reversal_reason"],
            idempotency_key=row["idempotency_key"],
            created_by=row["created_by"],
            created_at=row["created_at"],
            allocations=allocations,
        )
