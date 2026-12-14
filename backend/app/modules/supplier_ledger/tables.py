"""Supplier ledger tables, created on first use.

Same tables as the supplier-ledger migration (0018) of the main app. This
branch provisions PostgreSQL from schema.sql rather than Alembic, so the
ledger creates its own tables (idempotently) the first time it is used.
"""

import asyncio
from typing import Any

_STATEMENTS = (
    """
    CREATE TABLE IF NOT EXISTS supplier_payable_invoices (
        id VARCHAR(64) PRIMARY KEY,
        store_id VARCHAR(128) NOT NULL,
        supplier_id VARCHAR(64) NOT NULL,
        supplier_name TEXT NOT NULL,
        invoice_id VARCHAR(64) NOT NULL,
        inward_transaction_id VARCHAR(128),
        invoice_number VARCHAR(128) NOT NULL,
        invoice_date DATE NOT NULL,
        due_date DATE,
        payable_amount NUMERIC(14, 2) NOT NULL CHECK (payable_amount > 0),
        allocated_amount NUMERIC(14, 2) NOT NULL DEFAULT 0.00
            CHECK (allocated_amount >= 0 AND allocated_amount <= payable_amount),
        status VARCHAR(32) NOT NULL DEFAULT 'UNPAID'
            CHECK (status IN ('UNPAID', 'PARTIALLY_PAID', 'PAID', 'REVERSED')),
        notes TEXT,
        created_by VARCHAR(128) NOT NULL DEFAULT 'system',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        CONSTRAINT uq_supplier_payable_store_invoice UNIQUE (store_id, invoice_id)
    )
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_payables_store_supplier_date
        ON supplier_payable_invoices (store_id, supplier_id, invoice_date ASC, created_at ASC)
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_payables_store_due_date
        ON supplier_payable_invoices (store_id, due_date)
        WHERE status IN ('UNPAID', 'PARTIALLY_PAID')
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_payables_store_inv_num
        ON supplier_payable_invoices (store_id, invoice_number)
    """,
    """
    CREATE TABLE IF NOT EXISTS supplier_payments (
        id VARCHAR(64) PRIMARY KEY,
        store_id VARCHAR(128) NOT NULL,
        supplier_id VARCHAR(64) NOT NULL,
        supplier_name TEXT NOT NULL,
        payment_type VARCHAR(32) NOT NULL
            CHECK (payment_type IN ('INVOICE_PAYMENT', 'GENERAL_PAYMENT', 'ADVANCE_PAYMENT')),
        payment_date DATE NOT NULL,
        amount NUMERIC(14, 2) NOT NULL CHECK (amount > 0),
        allocated_amount NUMERIC(14, 2) NOT NULL DEFAULT 0.00
            CHECK (allocated_amount >= 0 AND allocated_amount <= amount),
        advance_retained_amount NUMERIC(14, 2) NOT NULL DEFAULT 0.00
            CHECK (advance_retained_amount >= 0 AND advance_retained_amount <= amount),
        payment_mode VARCHAR(32) NOT NULL
            CHECK (payment_mode IN ('CASH', 'UPI', 'BANK_TRANSFER', 'CHEQUE', 'CARD', 'OTHER')),
        reference_number VARCHAR(128),
        notes TEXT,
        status VARCHAR(32) NOT NULL DEFAULT 'POSTED'
            CHECK (status IN ('POSTED', 'REVERSED')),
        reversed_at TIMESTAMPTZ,
        reversed_by VARCHAR(128),
        reversal_reason TEXT,
        idempotency_key VARCHAR(128),
        created_by VARCHAR(128) NOT NULL DEFAULT 'system',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
    """
    CREATE UNIQUE INDEX IF NOT EXISTS uq_supplier_payments_idempotency
        ON supplier_payments (store_id, idempotency_key)
        WHERE idempotency_key IS NOT NULL
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_payments_store_supplier_date
        ON supplier_payments (store_id, supplier_id, payment_date DESC, created_at DESC)
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_payments_store_ref
        ON supplier_payments (store_id, reference_number)
        WHERE reference_number IS NOT NULL
    """,
    """
    CREATE TABLE IF NOT EXISTS supplier_opening_balances (
        id VARCHAR(64) PRIMARY KEY,
        store_id VARCHAR(128) NOT NULL,
        supplier_id VARCHAR(64) NOT NULL,
        supplier_name TEXT NOT NULL,
        balance_type VARCHAR(32) NOT NULL
            CHECK (balance_type IN ('OPENING_PAYABLE', 'OPENING_ADVANCE')),
        amount NUMERIC(14, 2) NOT NULL CHECK (amount > 0),
        allocated_amount NUMERIC(14, 2) NOT NULL DEFAULT 0.00
            CHECK (allocated_amount >= 0 AND allocated_amount <= amount),
        effective_date DATE NOT NULL,
        reference_number VARCHAR(128),
        description TEXT,
        notes TEXT,
        status VARCHAR(32) NOT NULL DEFAULT 'ACTIVE'
            CHECK (status IN ('ACTIVE', 'REVERSED')),
        reversed_at TIMESTAMPTZ,
        reversed_by VARCHAR(128),
        reversal_reason TEXT,
        created_by VARCHAR(128) NOT NULL DEFAULT 'system',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
    """
    CREATE UNIQUE INDEX IF NOT EXISTS uq_supplier_opening_active
        ON supplier_opening_balances (store_id, supplier_id, balance_type)
        WHERE status = 'ACTIVE'
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_opening_store_supplier
        ON supplier_opening_balances (store_id, supplier_id, effective_date ASC)
    """,
    """
    CREATE TABLE IF NOT EXISTS supplier_payment_allocations (
        id VARCHAR(64) PRIMARY KEY,
        store_id VARCHAR(128) NOT NULL,
        supplier_id VARCHAR(64) NOT NULL,
        payment_id VARCHAR(64) REFERENCES supplier_payments(id) ON DELETE RESTRICT,
        opening_balance_id VARCHAR(64) REFERENCES supplier_opening_balances(id) ON DELETE RESTRICT,
        payable_invoice_id VARCHAR(64) NOT NULL REFERENCES supplier_payable_invoices(id) ON DELETE RESTRICT,
        allocated_amount NUMERIC(14, 2) NOT NULL CHECK (allocated_amount > 0),
        allocation_date DATE NOT NULL,
        status VARCHAR(32) NOT NULL DEFAULT 'ACTIVE'
            CHECK (status IN ('ACTIVE', 'REVERSED')),
        reversed_at TIMESTAMPTZ,
        created_by VARCHAR(128) NOT NULL DEFAULT 'system',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        CONSTRAINT chk_allocation_source CHECK (
            (payment_id IS NOT NULL AND opening_balance_id IS NULL)
            OR (payment_id IS NULL AND opening_balance_id IS NOT NULL)
        )
    )
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_alloc_store_supplier
        ON supplier_payment_allocations (store_id, supplier_id)
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_alloc_payment
        ON supplier_payment_allocations (payment_id)
        WHERE payment_id IS NOT NULL
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_alloc_opening
        ON supplier_payment_allocations (opening_balance_id)
        WHERE opening_balance_id IS NOT NULL
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_alloc_payable
        ON supplier_payment_allocations (payable_invoice_id)
    """,
    """
    CREATE TABLE IF NOT EXISTS supplier_ledger_entries (
        id VARCHAR(64) PRIMARY KEY,
        seq_no BIGSERIAL NOT NULL,
        store_id VARCHAR(128) NOT NULL,
        supplier_id VARCHAR(64) NOT NULL,
        transaction_type VARCHAR(40) NOT NULL CHECK (
            transaction_type IN (
                'OPENING_PAYABLE',
                'OPENING_ADVANCE',
                'OPENING_REVERSAL',
                'PURCHASE_INVOICE',
                'CREDIT_NOTE',
                'INVOICE_PAYMENT',
                'GENERAL_PAYMENT',
                'ADVANCE_PAYMENT',
                'PAYMENT_ALLOCATION',
                'PAYMENT_REVERSAL',
                'FINANCIAL_ADJUSTMENT'
            )
        ),
        entry_date DATE NOT NULL,
        reference_number VARCHAR(128),
        debit_amount NUMERIC(14, 2) NOT NULL DEFAULT 0.00 CHECK (debit_amount >= 0),
        credit_amount NUMERIC(14, 2) NOT NULL DEFAULT 0.00 CHECK (credit_amount >= 0),
        running_balance NUMERIC(14, 2) NOT NULL DEFAULT 0.00,
        description TEXT NOT NULL,
        source_type VARCHAR(40),
        source_id VARCHAR(64),
        idempotency_key VARCHAR(128),
        created_by VARCHAR(128) NOT NULL DEFAULT 'system',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
    """
    CREATE UNIQUE INDEX IF NOT EXISTS uq_supplier_ledger_purchase_invoice
        ON supplier_ledger_entries (store_id, source_type, source_id)
        WHERE source_type = 'PURCHASE_INVOICE' AND source_id IS NOT NULL
    """,
    """
    CREATE UNIQUE INDEX IF NOT EXISTS uq_supplier_ledger_idempotency
        ON supplier_ledger_entries (store_id, idempotency_key)
        WHERE idempotency_key IS NOT NULL
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_ledger_store_supplier_chrono
        ON supplier_ledger_entries (store_id, supplier_id, entry_date ASC, seq_no ASC)
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_supplier_ledger_store_date
        ON supplier_ledger_entries (store_id, entry_date DESC)
    """,
)


_ready = False
_lock = asyncio.Lock()


async def ensure_ledger_tables(pool: Any) -> None:
    global _ready
    if _ready:
        return
    async with _lock:
        if _ready:
            return
        async with pool.acquire() as conn:
            for statement in _STATEMENTS:
                await conn.execute(statement)
        _ready = True
