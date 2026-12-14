"""Creates the bulk stock import tables on first use.

This branch has no Alembic migrations, so the statements of the upstream
migration 0019 run once per process (all ``IF NOT EXISTS``).
"""

from __future__ import annotations

import asyncio
from typing import Any

_STATEMENTS = (
    """
    CREATE TABLE IF NOT EXISTS stock_import_jobs (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        store_id UUID NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
        created_by UUID,
        file_name TEXT NOT NULL,
        file_type VARCHAR(8) NOT NULL CHECK (file_type IN ('csv', 'xlsx', 'xls', 'json')),
        file_sha256 CHAR(64) NOT NULL,
        status VARCHAR(16) NOT NULL DEFAULT 'REVIEW'
            CHECK (status IN ('REVIEW', 'CONFIRMED', 'CANCELLED')),
        headers JSONB NOT NULL DEFAULT '[]'::jsonb,
        column_map JSONB NOT NULL DEFAULT '{}'::jsonb,
        total_rows INTEGER NOT NULL DEFAULT 0,
        result JSONB,
        confirmed_by UUID,
        confirmed_at TIMESTAMPTZ,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_stock_import_jobs_store_created
        ON stock_import_jobs (store_id, created_at DESC)
    """,
    # The same file can be uploaded again for review, but only confirmed once.
    """
    CREATE UNIQUE INDEX IF NOT EXISTS uq_stock_import_jobs_confirmed_file
        ON stock_import_jobs (store_id, file_sha256)
        WHERE status = 'CONFIRMED'
    """,
    """
    CREATE TABLE IF NOT EXISTS stock_import_rows (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        job_id UUID NOT NULL REFERENCES stock_import_jobs(id) ON DELETE CASCADE,
        row_no INTEGER NOT NULL,
        raw JSONB NOT NULL,
        edits JSONB NOT NULL DEFAULT '{}'::jsonb,
        skipped BOOLEAN NOT NULL DEFAULT FALSE,
        add_to_existing BOOLEAN NOT NULL DEFAULT FALSE,
        status VARCHAR(16) NOT NULL DEFAULT 'READY'
            CHECK (status IN ('READY', 'WARNING', 'ERROR', 'SKIPPED')),
        check_result JSONB NOT NULL DEFAULT '{}'::jsonb,
        CONSTRAINT uq_stock_import_rows_job_row UNIQUE (job_id, row_no)
    )
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_stock_import_rows_job_status
        ON stock_import_rows (job_id, status, row_no)
    """,
    # The owner matches their file's columns once; the next file with the same
    # headings reuses it.
    """
    CREATE TABLE IF NOT EXISTS stock_import_column_maps (
        store_id UUID NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
        headers_key CHAR(64) NOT NULL,
        column_map JSONB NOT NULL,
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        PRIMARY KEY (store_id, headers_key)
    )
    """,
)

_lock = asyncio.Lock()
_ready = False


async def ensure_import_tables(pool: Any) -> None:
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
