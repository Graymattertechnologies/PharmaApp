"""Best-effort synchronization between app_documents (InventoryService) and SQL tables (M5).

Active only when running against live PostgreSQL (`PgCompatDatabase`), keeping isolated
unit tests with in-memory or fake DBs completely untouched.
"""

from __future__ import annotations

import calendar
from datetime import date, datetime, timezone
import logging
from typing import Any, Iterable
import uuid

from sqlalchemy import select

from app.core.database import get_session_factory
from app.modules.inventory_batches_stock_ledger.models import (
    BatchTable,
    StockBalanceTable,
    StockTransactionTable,
)

logger = logging.getLogger("inventory_sql_sync")


def is_live_pg_compat(db: Any) -> bool:
    """Return True only when backed by live PgCompatDatabase."""
    return db is not None and type(db).__name__ == "PgCompatDatabase"


def parse_expiry_date(raw: Any) -> date:
    """Parse YYYY-MM-DD or YYYY-MM into a valid SQL Date."""
    if isinstance(raw, datetime):
        return raw.date()
    if isinstance(raw, date):
        return raw
    text = str(raw or "").strip()
    if not text:
        return date(2099, 12, 31)
    parts = text[:10].split("-")
    try:
        year = int(parts[0])
        month = int(parts[1]) if len(parts) > 1 else 12
        if len(parts) >= 3 and parts[2].isdigit():
            day = int(parts[2])
        else:
            day = calendar.monthrange(year, month)[1]
        return date(year, month, day)
    except Exception:
        return date(2099, 12, 31)


def _target_sql_stores(store_id: str) -> list[str]:
    clean = (store_id or "default_store").strip()[:32] or "default_store"
    if clean == "main_store":
        return ["default_store", "main_store"]
    return [clean]


async def mirror_inward_to_sql(
    *,
    db: Any,
    store_id: str,
    prepared_lines: list[dict[str, Any]],
    source_type: str,
    source_id: str,
    source_number: str | None,
    posted_by: str | None,
    movements: list[Any],
) -> None:
    """Mirror document-based inward stock into relational M5 SQL tables."""
    if not is_live_pg_compat(db) or not prepared_lines:
        return

    try:
        session_factory = get_session_factory()
    except Exception:
        return

    now = datetime.now(timezone.utc)
    try:
        async with session_factory() as session:
            async with session.begin():
                for target_store in _target_sql_stores(store_id):
                    for idx, line in enumerate(prepared_lines):
                        pid = str(line["product_id"]).strip()[:32]
                        batch_no = str(line["batch_number"]).strip().upper()[:64]
                        base_qty = float(line["base_units"])
                        base_unit = str(line.get("base_unit") or "TABLET").strip().upper()[:32]
                        exp_date = parse_expiry_date(line.get("expiry_date"))
                        rate = float(line.get("purchase_rate_paise") or 0) / 100.0
                        mrp = float(line.get("mrp") or max(rate * 1.25, 1.0))

                        mv_id = movements[idx].movement_id if idx < len(movements) else f"MOV-{uuid.uuid4().hex[:8].upper()}"
                        idem = f"SYNC-IN-{target_store}-{mv_id}"[:128]

                        existing_tx = await session.scalar(
                            select(StockTransactionTable).where(
                                StockTransactionTable.store_id == target_store,
                                StockTransactionTable.idempotency_key == idem,
                            )
                        )
                        if existing_tx is not None:
                            continue

                        batch_row = await session.scalar(
                            select(BatchTable).where(
                                BatchTable.store_id == target_store,
                                BatchTable.product_id == pid,
                                BatchTable.batch_number == batch_no,
                            )
                        )
                        if batch_row is None:
                            batch_row = BatchTable(
                                id=f"BAT-{uuid.uuid4().hex[:12].upper()}",
                                store_id=target_store,
                                product_id=pid,
                                batch_number=batch_no,
                                expiry_date=exp_date,
                                mrp=mrp,
                                purchase_rate=rate,
                                current_quantity=base_qty,
                                base_unit=base_unit,
                                is_active=True,
                                created_at=now,
                                updated_at=now,
                            )
                            session.add(batch_row)
                        else:
                            batch_row.current_quantity = float(batch_row.current_quantity) + base_qty
                            batch_row.updated_at = now

                        bal_row = await session.scalar(
                            select(StockBalanceTable).where(
                                StockBalanceTable.store_id == target_store,
                                StockBalanceTable.product_id == pid,
                                StockBalanceTable.batch_number == batch_no,
                            )
                        )
                        if bal_row is None:
                            bal_row = StockBalanceTable(
                                id=f"BAL-{uuid.uuid4().hex[:12].upper()}",
                                store_id=target_store,
                                product_id=pid,
                                batch_number=batch_no,
                                current_quantity=base_qty,
                                base_unit=base_unit,
                                last_transaction_id=mv_id,
                                updated_at=now,
                            )
                            session.add(bal_row)
                        else:
                            bal_row.current_quantity = float(bal_row.current_quantity) + base_qty
                            bal_row.last_transaction_id = mv_id
                            bal_row.updated_at = now

                        tx_row = StockTransactionTable(
                            id=f"TXN-{uuid.uuid4().hex[:12].upper()}",
                            store_id=target_store,
                            product_id=pid,
                            batch_id=batch_row.id,
                            batch_number=batch_no,
                            movement_type="PURCHASE_IN",
                            quantity=base_qty,
                            base_unit=base_unit,
                            entered_quantity=float(line.get("accepted_entered") or base_qty),
                            entered_unit=str(line.get("unit_entered") or base_unit).upper()[:32],
                            conversion_factor=float(line.get("conversion_factor") or 1.0),
                            source_document={
                                "document_type": source_type,
                                "document_id": source_id,
                                "document_number": source_number,
                            },
                            idempotency_key=idem,
                            is_inferred=False,
                            notes=f"Synced from {source_type} ({source_number or source_id})",
                            created_by=(posted_by or "system")[:32],
                            created_at=now,
                        )
                        session.add(tx_row)
    except Exception as exc:
        logger.warning("mirror_inward_to_sql skipped/failed: %s", exc)


async def mirror_outward_to_sql(
    *,
    db: Any,
    store_id: str,
    allocations: list[Any],
    source_type: str,
    source_id: str,
    source_number: str | None,
    posted_by: str | None,
    movements: list[Any],
) -> None:
    """Mirror document-based outward FEFO deductions into relational M5 SQL tables."""
    if not is_live_pg_compat(db) or not allocations:
        return

    try:
        session_factory = get_session_factory()
    except Exception:
        return

    now = datetime.now(timezone.utc)
    try:
        async with session_factory() as session:
            async with session.begin():
                for target_store in _target_sql_stores(store_id):
                    for idx, alloc in enumerate(allocations):
                        pid = str(alloc.product_id).strip()[:32]
                        batch_no = str(alloc.batch_number).strip().upper()[:64]
                        qty = float(alloc.quantity_deducted)
                        base_unit = str(alloc.base_unit or "TABLET").strip().upper()[:32]
                        mv_id = movements[idx].movement_id if idx < len(movements) else f"MOV-{uuid.uuid4().hex[:8].upper()}"
                        idem = f"SYNC-OUT-{target_store}-{mv_id}"[:128]

                        existing_tx = await session.scalar(
                            select(StockTransactionTable).where(
                                StockTransactionTable.store_id == target_store,
                                StockTransactionTable.idempotency_key == idem,
                            )
                        )
                        if existing_tx is not None:
                            continue

                        batch_row = await session.scalar(
                            select(BatchTable).where(
                                BatchTable.store_id == target_store,
                                BatchTable.product_id == pid,
                                BatchTable.batch_number == batch_no,
                            )
                        )
                        batch_id = None
                        if batch_row is not None:
                            batch_id = batch_row.id
                            batch_row.current_quantity = max(0.0, float(batch_row.current_quantity) - qty)
                            batch_row.updated_at = now

                        bal_row = await session.scalar(
                            select(StockBalanceTable).where(
                                StockBalanceTable.store_id == target_store,
                                StockBalanceTable.product_id == pid,
                                StockBalanceTable.batch_number == batch_no,
                            )
                        )
                        if bal_row is not None:
                            bal_row.current_quantity = max(0.0, float(bal_row.current_quantity) - qty)
                            bal_row.last_transaction_id = mv_id
                            bal_row.updated_at = now

                        tx_row = StockTransactionTable(
                            id=f"TXN-{uuid.uuid4().hex[:12].upper()}",
                            store_id=target_store,
                            product_id=pid,
                            batch_id=batch_id,
                            batch_number=batch_no,
                            movement_type="SALE_OUT",
                            quantity=-qty,
                            base_unit=base_unit,
                            entered_quantity=qty,
                            entered_unit=base_unit,
                            conversion_factor=1.0,
                            source_document={
                                "document_type": source_type,
                                "document_id": source_id,
                                "document_number": source_number,
                            },
                            idempotency_key=idem,
                            is_inferred=False,
                            notes=f"Synced outward {source_type} ({source_number or source_id})",
                            created_by=(posted_by or "system")[:32],
                            created_at=now,
                        )
                        session.add(tx_row)
    except Exception as exc:
        logger.warning("mirror_outward_to_sql skipped/failed: %s", exc)


async def mirror_sql_movement_to_docs(
    *,
    db: Any,
    store_id: str,
    product_id: str,
    batch_number: str | None,
    delta_quantity: float,
    expiry_date: Any = None,
    movement_type: str = "ADJUSTMENT",
    source_doc_id: str = "",
    source_doc_number: str = "",
) -> None:
    """Mirror a SQL batch/movement/FEFO change into app_documents for M6 and M8."""
    if not is_live_pg_compat(db):
        return

    now_iso = datetime.now(timezone.utc).isoformat()
    doc_stores = ["main_store"] if store_id == "default_store" else [store_id]
    delta_int = int(round(delta_quantity))
    if delta_int == 0:
        return

    try:
        batches_col = db["inventoryBatches"]
        balances_col = db["stock_balances"]
        movements_col = db["stockMovements"]
        exp_str = expiry_date.isoformat() if isinstance(expiry_date, (date, datetime)) else str(expiry_date or "2099-12-31")[:10]
        b_no = (batch_number or "DEFAULT").strip().upper()

        for doc_store in doc_stores:
            existing = await batches_col.find_one({
                "store_id": doc_store,
                "product_id": product_id,
                "batch_number": b_no,
            })
            if existing is not None:
                new_qty = max(0, int(existing.get("quantity", 0)) + delta_int)
                await batches_col.update_one(
                    {"store_id": doc_store, "product_id": product_id, "batch_number": b_no},
                    {"$set": {"quantity": new_qty, "updated_at": now_iso}},
                )
            elif delta_int > 0:
                await batches_col.insert_one({
                    "_id": str(uuid.uuid4()),
                    "store_id": doc_store,
                    "product_id": product_id,
                    "batch_number": b_no,
                    "expiry_date": exp_str,
                    "quantity": delta_int,
                    "medicine_name": product_id,
                    "created_at": now_iso,
                    "updated_at": now_iso,
                })

            bal = await balances_col.find_one({"store_id": doc_store, "product_id": product_id})
            if bal is not None:
                new_stock = max(0, int(bal.get("current_stock", 0)) + delta_int)
                await balances_col.update_one(
                    {"store_id": doc_store, "product_id": product_id},
                    {"$set": {"current_stock": new_stock, "updated_at": now_iso}},
                )
            elif delta_int > 0:
                await balances_col.insert_one({
                    "_id": str(uuid.uuid4()),
                    "store_id": doc_store,
                    "product_id": product_id,
                    "current_stock": delta_int,
                    "updated_at": now_iso,
                })

            await movements_col.insert_one({
                "movement_id": f"MOV-{uuid.uuid4().hex[:8].upper()}",
                "store_id": doc_store,
                "product_id": product_id,
                "product_name": product_id,
                "batch_number": b_no,
                "quantity": delta_int,
                "unit": "tablet",
                "movement_type": movement_type,
                "source_doc_type": "SQL_SYNC",
                "source_doc_id": source_doc_id,
                "source_doc_number": source_doc_number,
                "posted_by": "system",
                "created_at": now_iso,
            })
    except Exception as exc:
        logger.warning("mirror_sql_movement_to_docs skipped/failed: %s", exc)


async def mirror_adjustment_to_sql(
    *,
    db: Any,
    store_id: str,
    product_id: str,
    batch_number: str | None,
    counted_base: float,
    delta_quantity: float,
    recon_id: str,
    approved_by: str,
) -> None:
    """Mirror an M6 reconciliation stock adjustment into relational M5 SQL tables."""
    if not is_live_pg_compat(db) or abs(delta_quantity) <= 1e-6:
        return
    try:
        session_factory = get_session_factory()
    except Exception:
        return

    now = datetime.now(timezone.utc)
    try:
        async with session_factory() as session:
            async with session.begin():
                for target_store in _target_sql_stores(store_id):
                    pid = str(product_id).strip()[:32]
                    batch_no = str(batch_number or "DEFAULT").strip().upper()[:64]
                    idem = f"RECON-SQL-{target_store}-{recon_id}-{pid}-{batch_no}"[:128]
                    existing = await session.scalar(
                        select(StockTransactionTable).where(
                            StockTransactionTable.store_id == target_store,
                            StockTransactionTable.idempotency_key == idem,
                        )
                    )
                    if existing is not None:
                        continue

                    batch_row = await session.scalar(
                        select(BatchTable).where(
                            BatchTable.store_id == target_store,
                            BatchTable.product_id == pid,
                            BatchTable.batch_number == batch_no,
                        )
                    )
                    batch_id = None
                    if batch_row is not None:
                        batch_id = batch_row.id
                        batch_row.current_quantity = max(0.0, float(counted_base))
                        batch_row.updated_at = now

                    bal_row = await session.scalar(
                        select(StockBalanceTable).where(
                            StockBalanceTable.store_id == target_store,
                            StockBalanceTable.product_id == pid,
                            StockBalanceTable.batch_number == batch_no,
                        )
                    )
                    if bal_row is not None:
                        bal_row.current_quantity = max(0.0, float(counted_base))
                        bal_row.updated_at = now

                    if batch_row is not None or bal_row is not None:
                        session.add(
                            StockTransactionTable(
                                id=f"TXN-{uuid.uuid4().hex[:12].upper()}",
                                store_id=target_store,
                                product_id=pid,
                                batch_id=batch_id,
                                batch_number=batch_no,
                                movement_type="AUDIT_ADJUSTMENT",
                                quantity=float(delta_quantity),
                                base_unit="TABLET",
                                entered_quantity=abs(float(delta_quantity)),
                                entered_unit="TABLET",
                                conversion_factor=1.0,
                                source_document={
                                    "document_type": "RECONCILIATION",
                                    "document_id": recon_id,
                                    "document_number": recon_id,
                                },
                                idempotency_key=idem,
                                is_inferred=False,
                                notes=f"M6 reconciliation {recon_id}",
                                created_by=(approved_by or "user_owner")[:32],
                                created_at=now,
                            )
                        )
    except Exception as exc:
        logger.warning("mirror_adjustment_to_sql skipped/failed: %s", exc)
