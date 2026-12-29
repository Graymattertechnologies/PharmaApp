"""Bulk stock import: upload, review, correct, confirm.

Upload, column matching, edits and skips only touch the ``stock_import_*``
tables. The shop's stock (``inventory_items`` and ``stock_movements``) changes
only in ``confirm``, in one transaction: every row goes in, or none does.
Imported stock is recorded as an ``IN`` movement with the reason
"Opening stock", the same as any other stock a shop starts with.
"""

from __future__ import annotations

import hashlib
import json
import logging
import uuid
from datetime import date, datetime, timezone
from typing import Any

from asyncpg import UniqueViolationError

from app.core.errors import ApiError
from app.core.search import matches_search
from app.db.postgres import get_pg_connection
from app.modules.stock import core as stock
from app.modules.stock_import.tables import ensure_import_tables
from app.modules.audit import service as audit
from app.modules.notifications import service as notifications
from app.modules.stock_import import checks, columns, parsers

logger = logging.getLogger("pharmacy.stock_import")

OPENING_STOCK_REASON = "Opening stock"
ROW_STATUSES = ("READY", "WARNING", "ERROR", "SKIPPED")
MAX_PAGE_SIZE = 200
# Large files are written in single statements that can outlast the pool's
# default 15-second statement timeout.
BULK_TIMEOUT_SECONDS = 120


async def _pool(db: Any) -> Any:
    pool = await get_pg_connection(db)
    await ensure_import_tables(pool)
    return pool


def _dumps(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, default=str)


def _loads(value: Any) -> Any:
    if value is None or isinstance(value, (dict, list)):
        return value
    return json.loads(value)


def _today() -> date:
    return datetime.now(timezone.utc).date()


def _iso(value: Any) -> Any:
    return value.isoformat() if isinstance(value, (datetime, date)) else value


# --------------------------------------------------------------------------- #
# Loading
# --------------------------------------------------------------------------- #

_JOB_COLUMNS = """id, store_id, created_by, file_name, file_type, file_sha256, status,
                  headers::text AS headers, column_map::text AS column_map, total_rows,
                  result::text AS result, confirmed_by, confirmed_at, created_at, updated_at"""


async def _stage(conn: Any, columns_sql: str, names: list[str], records: list[tuple]) -> str:
    """Load records into a temporary table with COPY and return its name.

    For tens of thousands of rows COPY is several times faster than passing
    large arrays to ``unnest``. The table is dropped when the transaction ends.
    """
    table = f"stock_import_stage_{uuid.uuid4().hex[:12]}"
    await conn.execute(f"CREATE TEMP TABLE {table} ({columns_sql}) ON COMMIT DROP")
    await conn.copy_records_to_table(table, columns=names, records=records, timeout=BULK_TIMEOUT_SECONDS)
    return table


def _job_from_row(row: Any) -> dict[str, Any]:
    job = dict(row)
    job["headers"] = _loads(job["headers"]) or []
    job["column_map"] = _loads(job["column_map"]) or {}
    job["result"] = _loads(job["result"])
    return job


async def _load_job(conn: Any, store_id: str, job_id: str, *, for_update: bool = False) -> dict[str, Any]:
    try:
        uuid.UUID(str(job_id))
    except ValueError:
        raise ApiError(404, "IMPORT_NOT_FOUND", "Import not found") from None
    row = await conn.fetchrow(
        f"SELECT {_JOB_COLUMNS} FROM stock_import_jobs WHERE id = $1 AND store_id = $2"
        + (" FOR UPDATE" if for_update else ""),
        job_id,
        store_id,
    )
    if row is None:
        raise ApiError(404, "IMPORT_NOT_FOUND", "Import not found")
    return _job_from_row(row)


def _require_open(job: dict[str, Any]) -> None:
    if job["status"] == "CONFIRMED":
        raise ApiError(409, "IMPORT_ALREADY_CONFIRMED", "This import is already confirmed")
    if job["status"] == "CANCELLED":
        raise ApiError(409, "IMPORT_CANCELLED", "This import was cancelled")


async def _load_rows(conn: Any, job_id: str) -> list[dict[str, Any]]:
    records = await conn.fetch(
        """SELECT row_no, raw::text AS raw, edits::text AS edits, skipped, add_to_existing,
                  status, check_result::text AS check_result
             FROM stock_import_rows WHERE job_id = $1 ORDER BY row_no""",
        job_id,
        timeout=BULK_TIMEOUT_SECONDS,
    )
    rows = []
    for record in records:
        row = dict(record)
        row["raw"] = _loads(row["raw"]) or {}
        row["edits"] = _loads(row["edits"]) or {}
        row["check_result"] = _loads(row["check_result"]) or {}
        rows.append(row)
    return rows


async def _shop_stock(conn: Any, store_id: str) -> checks.ShopStock:
    """The shop's batches from the single stock list (batches + products)."""
    items = await stock.list_items(conn, store_id, include_archived=True)
    batches = [
        checks.ExistingBatch(
            item_id=str(r["id"]),
            medicine_name=r["medicine_name"],
            barcode=checks.barcode_key(r["barcode"]),
            batch_number=r["batch_number"],
            expiry_date=r["expiry_date"].date() if r["expiry_date"] else None,
            quantity=int(r["quantity"] or 0),
            archived=bool(r["archived"]),
        )
        for r in items
    ]
    return checks.ShopStock(batches)


async def _catalog_matches(conn: Any, rows: list[dict[str, Any]], column_map: dict[str, Any]) -> dict[str, dict[str, Any]]:
    """Catalogue entries for the barcodes and exact names in the file."""
    barcodes: set[str] = set()
    names: set[str] = set()
    for row in rows:
        inputs = checks.row_inputs(row["raw"], column_map, row["edits"])
        code = checks.barcode_key(checks._text(inputs.get("barcode")))
        name = checks._text(inputs.get("medicineName")).lower()
        if code:
            barcodes.add(code)
        if name:
            names.add(name)
    found: dict[str, dict[str, Any]] = {}
    if not barcodes and not names:
        return found
    records = await conn.fetch(
        """SELECT name, barcode, category, dosage_form, pack, manufacturer
             FROM catalog_items
            WHERE active = TRUE
              AND ((barcode <> '' AND barcode = ANY($1::text[])) OR lower(name) = ANY($2::text[]))
            ORDER BY name""",
        sorted(barcodes),
        sorted(names),
    )
    for record in records:
        entry = {
            "name": record["name"],
            "barcode": record["barcode"] or "",
            "category": record["category"],
            "dosageForm": record["dosage_form"],
            "pack": record["pack"],
            "manufacturer": record["manufacturer"],
        }
        if entry["barcode"]:
            found.setdefault("barcode:" + entry["barcode"], entry)
        found.setdefault("name:" + record["name"].lower(), entry)
    return found


# --------------------------------------------------------------------------- #
# Checking all rows of a job
# --------------------------------------------------------------------------- #


async def _recheck(conn: Any, job: dict[str, Any]) -> list[dict[str, Any]]:
    """Check every row again and save what changed. Returns the rows."""
    rows = await _load_rows(conn, str(job["id"]))
    changed = await _apply_checks(conn, job, rows)
    await _save_checks(conn, str(job["id"]), [rows[i] for i in changed])
    return rows


async def _apply_checks(conn: Any, job: dict[str, Any], rows: list[dict[str, Any]]) -> list[int]:
    """Set ``status`` and ``check_result`` on each row in memory.

    Returns the positions of rows whose result changed.
    """
    column_map = job["column_map"]
    missing = columns.missing_required(column_map)
    if missing:
        # Without the required columns nothing can be checked; say which.
        labels = ", ".join(columns.FIELD_LABELS[f] for f in missing)
        error = {
            "values": {},
            "errors": [{"field": "", "message": f"Match a column for: {labels}"}],
            "warnings": [],
            "skipReason": None,
            "catalog": None,
            "existing": None,
        }
        outcomes = [("SKIPPED" if row["skipped"] else "ERROR", dict(error)) for row in rows]
    else:
        shop_stock = await _shop_stock(conn, str(job["store_id"]))
        catalog = await _catalog_matches(conn, rows, column_map)
        results = checks.check_rows(
            rows,
            column_map=column_map,
            shop_stock=shop_stock,
            catalog=catalog,
            today=_today(),
        )
        outcomes = [(status, check.to_json()) for status, check in results]
    changed = []
    for index, (row, (status, result)) in enumerate(zip(rows, outcomes)):
        if status != row.get("status") or result != row.get("check_result"):
            changed.append(index)
        row["status"], row["check_result"] = status, result
    return changed


async def _save_checks(conn: Any, job_id: str, rows: list[dict[str, Any]]) -> None:
    if not rows:
        return
    stage = await _stage(
        conn,
        "row_no int, status text, result text",
        ["row_no", "status", "result"],
        [(row["row_no"], row["status"], _dumps(row["check_result"])) for row in rows],
    )
    await conn.execute(
        f"""UPDATE stock_import_rows AS r
               SET status = u.status, check_result = u.result::jsonb
              FROM {stage} AS u
             WHERE r.job_id = $1 AND r.row_no = u.row_no""",
        job_id,
        timeout=BULK_TIMEOUT_SECONDS,
    )


def _summary(rows: list[dict[str, Any]]) -> dict[str, Any]:
    counts = {status: 0 for status in ROW_STATUSES}
    to_import = 0
    new_items = 0
    add_existing = 0
    not_in_catalog = 0
    expired = 0
    total_quantity = 0
    stock_value = 0.0
    purchase_value = 0.0
    today = _today().isoformat()
    for row in rows:
        counts[row["status"]] = counts.get(row["status"], 0) + 1
        if row["status"] not in ("READY", "WARNING"):
            continue
        result = row["check_result"]
        values = result.get("values") or {}
        quantity = int(values.get("quantity") or 0)
        to_import += 1
        total_quantity += quantity
        stock_value += quantity * float(values.get("sellingPrice") or 0)
        purchase_value += quantity * float(values.get("purchaseRate") or 0)
        if result.get("existing") and row["add_to_existing"]:
            add_existing += 1
        else:
            new_items += 1
        if not result.get("catalog"):
            not_in_catalog += 1
        if values.get("expiryDate") and values["expiryDate"] < today:
            expired += 1
    return {
        "totalRows": len(rows),
        "counts": counts,
        "rowsToImport": to_import,
        "newBatches": new_items,
        "addToExisting": add_existing,
        "notInCatalogue": not_in_catalog,
        "expiredBatches": expired,
        "totalQuantity": total_quantity,
        "stockValue": round(stock_value, 2),
        "purchaseValue": round(purchase_value, 2),
        "canConfirm": to_import > 0 and counts.get("ERROR", 0) == 0,
    }


def _row_out(row: dict[str, Any]) -> dict[str, Any]:
    result = row["check_result"] or {}
    return {
        "rowNo": row["row_no"],
        "status": row["status"],
        "raw": row["raw"],
        "edits": row["edits"],
        "skipped": row["skipped"],
        "addToExisting": row["add_to_existing"],
        "values": result.get("values") or {},
        "errors": result.get("errors") or [],
        "warnings": result.get("warnings") or [],
        "skipReason": result.get("skipReason"),
        "catalog": result.get("catalog"),
        "existing": result.get("existing"),
    }


def _job_out(job: dict[str, Any], rows: list[dict[str, Any]] | None = None) -> dict[str, Any]:
    out = {
        "id": str(job["id"]),
        "fileName": job["file_name"],
        "fileType": job["file_type"],
        "status": job["status"],
        "headers": job["headers"],
        "columnMap": job["column_map"],
        "missingColumns": columns.missing_required(job["column_map"]),
        "fields": [
            {
                "key": key,
                "label": columns.FIELD_LABELS[key],
                "required": key in columns.REQUIRED_FIELDS,
            }
            for key in columns.FIELDS
        ],
        "totalRows": job["total_rows"],
        "result": job["result"],
        "createdAt": _iso(job["created_at"]),
        "confirmedAt": _iso(job["confirmed_at"]),
    }
    if rows is not None:
        out["summary"] = _summary(rows)
    return out


# --------------------------------------------------------------------------- #
# Public operations
# --------------------------------------------------------------------------- #


async def upload(db: Any, store_id: str, actor_id: str, file_name: str, data: bytes) -> dict[str, Any]:
    parsed = parsers.parse_file(file_name, data)
    digest = hashlib.sha256(data).hexdigest()
    pool = await _pool(db)
    async with pool.acquire() as conn:
        previous = await conn.fetchrow(
            """SELECT confirmed_at FROM stock_import_jobs
                WHERE store_id = $1 AND file_sha256 = $2 AND status = 'CONFIRMED'""",
            store_id,
            digest,
        )
        if previous is not None:
            when = previous["confirmed_at"].date().isoformat() if previous["confirmed_at"] else "earlier"
            raise ApiError(
                409,
                "FILE_ALREADY_IMPORTED",
                f"This file was already imported on {when}, so its stock is in your inventory",
            )
        remembered = await conn.fetchval(
            """SELECT column_map::text FROM stock_import_column_maps
                WHERE store_id = $1 AND headers_key = $2""",
            store_id,
            columns.headers_key(parsed.headers),
        )
        if remembered:
            column_map = columns.clean_column_map(_loads(remembered), parsed.headers)
        else:
            column_map = columns.guess_column_map(parsed.headers)

        async with conn.transaction():
            job_id = await conn.fetchval(
                """INSERT INTO stock_import_jobs
                   (store_id, created_by, file_name, file_type, file_sha256, status,
                    headers, column_map, total_rows)
                   VALUES ($1, $2, $3, $4, $5, 'REVIEW', $6::text::jsonb, $7::text::jsonb, $8)
                   RETURNING id""",
                store_id,
                actor_id or None,
                (file_name or "stock file")[:255],
                parsed.file_type,
                digest,
                _dumps(parsed.headers),
                _dumps(column_map),
                len(parsed.rows),
            )
            job = await _load_job(conn, store_id, str(job_id))
            # Check the rows in memory first, then insert them already checked:
            # one write per row instead of an insert and an update.
            rows = [
                {
                    "row_no": line_no,
                    "raw": raw,
                    "edits": {},
                    "skipped": False,
                    "add_to_existing": False,
                    "status": None,
                    "check_result": None,
                }
                for line_no, raw in parsed.rows
            ]
            await _apply_checks(conn, job, rows)
            stage = await _stage(
                conn,
                "row_no int, raw text, status text, result text",
                ["row_no", "raw", "status", "result"],
                [(row["row_no"], _dumps(row["raw"]), row["status"], _dumps(row["check_result"])) for row in rows],
            )
            await conn.execute(
                f"""INSERT INTO stock_import_rows (job_id, row_no, raw, status, check_result)
                    SELECT $1, row_no, raw::jsonb, status, result::jsonb FROM {stage}""",
                job_id,
                timeout=BULK_TIMEOUT_SECONDS,
            )
    return _job_out(job, rows)


async def list_jobs(db: Any, store_id: str, limit: int = 20) -> list[dict[str, Any]]:
    pool = await _pool(db)
    records = await pool.fetch(
        f"""SELECT {_JOB_COLUMNS} FROM stock_import_jobs
             WHERE store_id = $1 ORDER BY created_at DESC LIMIT $2""",
        store_id,
        max(1, min(limit, 100)),
    )
    return [_job_out(_job_from_row(r)) for r in records]


async def get_job(
    db: Any,
    store_id: str,
    job_id: str,
    *,
    status: str | None = None,
    search: str | None = None,
    page: int = 1,
    page_size: int = 50,
) -> dict[str, Any]:
    pool = await _pool(db)
    async with pool.acquire() as conn:
        job = await _load_job(conn, store_id, job_id)
        rows = await _load_rows(conn, job_id)
    return _page(job, rows, status=status, search=search, page=page, page_size=page_size)


def _page(
    job: dict[str, Any],
    rows: list[dict[str, Any]],
    *,
    status: str | None,
    search: str | None,
    page: int,
    page_size: int,
) -> dict[str, Any]:
    page_size = max(1, min(int(page_size or 50), MAX_PAGE_SIZE))
    page = max(1, int(page or 1))
    wanted = (status or "").upper()
    if wanted and wanted not in ROW_STATUSES:
        raise ApiError(400, "VALIDATION_ERROR", "Unknown row status")
    selected = [r for r in rows if not wanted or r["status"] == wanted]
    if search and search.strip():
        needle = search.strip()
        selected = [
            r
            for r in selected
            if needle == str(r["row_no"])
            or matches_search(
                needle,
                (r["check_result"].get("values") or {}).get("medicineName"),
                (r["check_result"].get("values") or {}).get("batchNumber"),
            )
        ]
    start = (page - 1) * page_size
    out = _job_out(job, rows)
    out["rows"] = [_row_out(r) for r in selected[start : start + page_size]]
    out["page"] = page
    out["pageSize"] = page_size
    out["matchingRows"] = len(selected)
    return out


async def set_columns(db: Any, store_id: str, job_id: str, column_map: dict[str, Any]) -> dict[str, Any]:
    pool = await _pool(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            job = await _load_job(conn, store_id, job_id, for_update=True)
            _require_open(job)
            cleaned = columns.clean_column_map(column_map, job["headers"])
            job["column_map"] = cleaned
            await conn.execute(
                """UPDATE stock_import_jobs SET column_map = $2::text::jsonb, updated_at = NOW()
                    WHERE id = $1""",
                job_id,
                _dumps(cleaned),
            )
            if not columns.missing_required(cleaned):
                await conn.execute(
                    """INSERT INTO stock_import_column_maps (store_id, headers_key, column_map, updated_at)
                       VALUES ($1, $2, $3::text::jsonb, NOW())
                       ON CONFLICT (store_id, headers_key)
                       DO UPDATE SET column_map = EXCLUDED.column_map, updated_at = NOW()""",
                    store_id,
                    columns.headers_key(job["headers"]),
                    _dumps(cleaned),
                )
            rows = await _recheck(conn, job)
    return _page(job, rows, status=None, search=None, page=1, page_size=50)


async def edit_row(
    db: Any,
    store_id: str,
    job_id: str,
    row_no: int,
    values: dict[str, Any] | None,
    add_to_existing: bool | None,
) -> dict[str, Any]:
    pool = await _pool(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            job = await _load_job(conn, store_id, job_id, for_update=True)
            _require_open(job)
            current = await conn.fetchrow(
                "SELECT edits::text AS edits FROM stock_import_rows WHERE job_id = $1 AND row_no = $2",
                job_id,
                row_no,
            )
            if current is None:
                raise ApiError(404, "IMPORT_ROW_NOT_FOUND", "Row not found")
            edits = {**(_loads(current["edits"]) or {}), **_clean_edits(values)}
            await conn.execute(
                """UPDATE stock_import_rows
                      SET edits = $3::text::jsonb,
                          add_to_existing = COALESCE($4, add_to_existing)
                    WHERE job_id = $1 AND row_no = $2""",
                job_id,
                row_no,
                _dumps(edits),
                add_to_existing,
            )
            await conn.execute("UPDATE stock_import_jobs SET updated_at = NOW() WHERE id = $1", job_id)
            rows = await _recheck(conn, job)
    changed = next(r for r in rows if r["row_no"] == row_no)
    out = _job_out(job, rows)
    out["row"] = _row_out(changed)
    return out


async def set_skipped(
    db: Any,
    store_id: str,
    job_id: str,
    row_nos: list[int] | None,
    skipped: bool,
    *,
    status: str | None = None,
) -> dict[str, Any]:
    """Skip (or bring back) the given rows, or every row with ``status``."""
    wanted = (status or "").upper()
    if wanted and wanted not in ("ERROR", "WARNING", "READY"):
        raise ApiError(400, "VALIDATION_ERROR", "Rows can be skipped by status ERROR, WARNING or READY")
    if not wanted and not row_nos:
        raise ApiError(400, "VALIDATION_ERROR", "Choose the rows to skip")
    pool = await _pool(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            job = await _load_job(conn, store_id, job_id, for_update=True)
            _require_open(job)
            if wanted:
                await conn.execute(
                    "UPDATE stock_import_rows SET skipped = $3 WHERE job_id = $1 AND status = $2",
                    job_id,
                    wanted,
                    skipped,
                )
            else:
                await conn.execute(
                    """UPDATE stock_import_rows SET skipped = $3
                        WHERE job_id = $1 AND row_no = ANY($2::int[])""",
                    job_id,
                    row_nos,
                    skipped,
                )
            await conn.execute("UPDATE stock_import_jobs SET updated_at = NOW() WHERE id = $1", job_id)
            rows = await _recheck(conn, job)
    return _job_out(job, rows)


def _clean_edits(values: dict[str, Any] | None) -> dict[str, Any]:
    edits: dict[str, Any] = {}
    for key, value in (values or {}).items():
        if key not in columns.FIELDS:
            raise ApiError(400, "VALIDATION_ERROR", f"Unknown field: {key}")
        if isinstance(value, (dict, list)):
            raise ApiError(400, "VALIDATION_ERROR", f"{columns.FIELD_LABELS[key]} must be a single value")
        edits[key] = value.strip() if isinstance(value, str) else value
    return edits


async def edit_rows(
    db: Any, store_id: str, job_id: str, row_nos: list[int], values: dict[str, Any]
) -> dict[str, Any]:
    """Set the same corrected value(s) on many rows, e.g. one expiry for a box."""
    edits = _clean_edits(values)
    if not edits:
        raise ApiError(400, "VALIDATION_ERROR", "Give at least one value to set")
    pool = await _pool(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            job = await _load_job(conn, store_id, job_id, for_update=True)
            _require_open(job)
            await conn.execute(
                """UPDATE stock_import_rows SET edits = edits || $3::text::jsonb
                    WHERE job_id = $1 AND row_no = ANY($2::int[])""",
                job_id,
                row_nos,
                _dumps(edits),
            )
            await conn.execute("UPDATE stock_import_jobs SET updated_at = NOW() WHERE id = $1", job_id)
            rows = await _recheck(conn, job)
    return _job_out(job, rows)


async def cancel(db: Any, store_id: str, job_id: str) -> dict[str, Any]:
    pool = await _pool(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            job = await _load_job(conn, store_id, job_id, for_update=True)
            _require_open(job)
            await conn.execute(
                "UPDATE stock_import_jobs SET status = 'CANCELLED', updated_at = NOW() WHERE id = $1",
                job_id,
            )
            job["status"] = "CANCELLED"
    return _job_out(job)


async def confirm(
    db: Any,
    store_id: str,
    actor_id: str,
    job_id: str,
    *,
    actor_role: str = "SHOP_OWNER",
) -> dict[str, Any]:
    """Add every ready row to the shop's stock in one transaction."""
    pool = await _pool(db)
    blocked: ApiError | None = None
    result: dict[str, Any] = {}
    async with pool.acquire() as conn:
        try:
            async with conn.transaction():
                job = await _load_job(conn, store_id, job_id, for_update=True)
                if job["status"] == "CONFIRMED":
                    # A double tap or a retry: report the first result again.
                    return {**_job_out(job), "alreadyConfirmed": True}
                _require_open(job)
                # One import at a time per shop, so two imports cannot both add
                # the same new batch.
                await conn.execute(
                    "SELECT pg_advisory_xact_lock(hashtext('stock_import:' || $1::text))",
                    store_id,
                )
                # Check against the live stock once more. If a row now fails
                # (stock changed during the review), the transaction still
                # commits the new row statuses, but no stock, so the owner
                # sees which rows to look at.
                rows = await _recheck(conn, job)
                summary = _summary(rows)
                if summary["counts"].get("ERROR", 0):
                    blocked = ApiError(
                        409,
                        "IMPORT_HAS_ERRORS",
                        f"{summary['counts']['ERROR']} row(s) still need fixing or skipping",
                    )
                elif not summary["rowsToImport"]:
                    blocked = ApiError(400, "NOTHING_TO_IMPORT", "There are no rows to import")
                else:
                    result = await _write_stock(conn, store_id, actor_id, str(job["id"]), rows)
                    result["summary"] = summary
                    await conn.execute(
                        """UPDATE stock_import_jobs
                              SET status = 'CONFIRMED', result = $2::text::jsonb,
                                  confirmed_by = $3, confirmed_at = NOW(), updated_at = NOW()
                            WHERE id = $1""",
                        job_id,
                        _dumps(result),
                        actor_id or None,
                    )
                    job = await _load_job(conn, store_id, job_id)
        except UniqueViolationError as exc:
            constraint = getattr(exc, "constraint_name", "") or ""
            if "confirmed_file" in constraint:
                raise ApiError(
                    409, "FILE_ALREADY_IMPORTED", "This file was already imported for your shop"
                ) from None
            raise ApiError(
                409,
                "DUPLICATE_INVENTORY_BATCH",
                "Some of this stock was added while you were reviewing. Reopen the import to check it again",
            ) from None
    if blocked is not None:
        raise blocked

    created = result["created"]
    added = result["addedToExisting"]
    await audit.record(
        db,
        actor_user_id=actor_id,
        actor_role=actor_role,
        store_id=store_id,
        action="owner.inventory.stock_import",
        target_type="stock_import",
        target_id=str(job_id),
        result="SUCCESS",
    )
    try:
        await notifications.notify_shop(
            db,
            store_id=store_id,
            actor_id=actor_id,
            link_type="stock",
            title="Stock imported",
            message=(
                f"{created + added} batch(es) from {job['file_name']} added to stock"
                f" ({result['totalQuantity']} units)."
            ),
            type_="INVENTORY",
        )
    except Exception:  # noqa: BLE001 - the stock is saved; a missed alert is not fatal
        logger.exception("stock import notification failed")
    return _job_out(job)


async def _write_stock(
    conn: Any, store_id: str, actor_id: str, job_id: str, rows: list[dict[str, Any]]
) -> dict[str, Any]:
    now = datetime.now(timezone.utc)
    new_rows: list[dict[str, Any]] = []
    top_ups: list[dict[str, Any]] = []
    for row in rows:
        if row["status"] not in ("READY", "WARNING"):
            continue
        result = row["check_result"]
        values = result["values"]
        if result.get("existing") and row["add_to_existing"]:
            top_ups.append({"row_no": row["row_no"], "item_id": result["existing"]["itemId"], "values": values})
        else:
            new_rows.append({"row_no": row["row_no"], "values": values})

    total_quantity = 0
    created = 0
    for entry in new_rows:
        values = entry["values"]
        quantity = int(values["quantity"])
        product_id = await stock.ensure_product(
            conn,
            store_id,
            name=values["medicineName"],
            barcode=values.get("barcode") or "",
            selling_price=float(values["sellingPrice"]),
            reorder_level=int(values.get("reorderLevel") or checks.DEFAULT_REORDER_LEVEL),
        )
        batch_number = str(values["batchNumber"]).strip().upper()
        if await conn.fetchval(
            "SELECT 1 FROM batches WHERE store_id = $1 AND product_id = $2 AND batch_number = $3",
            store_id,
            product_id,
            batch_number,
        ):
            raise ApiError(
                409,
                "DUPLICATE_INVENTORY_BATCH",
                f"Row {entry['row_no']}: this medicine and batch were added while you were reviewing",
            )
        if quantity > 0:
            await stock.receive(
                conn,
                store_id,
                product_id=product_id,
                batch_number=batch_number,
                expiry_date=values["expiryDate"],
                quantity=quantity,
                mrp=float(values["sellingPrice"]),
                movement_type=stock.ADJUST_ADD,
                source={"type": "STOCK_IMPORT", "reason": OPENING_STOCK_REASON, "importId": job_id},
                idempotency_key=f"stock-import:{job_id}:{entry['row_no']}",
                actor=actor_id or None,
                notes=OPENING_STOCK_REASON,
            )
        created += 1
        total_quantity += quantity

    added = 0
    for entry in top_ups:
        quantity = int(entry["values"]["quantity"])
        row = await conn.fetchrow(
            "SELECT product_id, batch_number, expiry_date FROM batches WHERE id = $1 AND store_id = $2 AND is_active = TRUE",
            entry["item_id"],
            store_id,
        )
        if row is None:
            raise ApiError(
                409,
                "DUPLICATE_INVENTORY_BATCH",
                f"Row {entry['row_no']}: the batch it adds to is no longer in your stock",
            )
        await stock.receive(
            conn,
            store_id,
            product_id=row["product_id"],
            batch_number=row["batch_number"],
            expiry_date=row["expiry_date"],
            quantity=quantity,
            movement_type=stock.ADJUST_ADD,
            source={"type": "STOCK_IMPORT", "reason": OPENING_STOCK_REASON, "importId": job_id},
            idempotency_key=f"stock-import:{job_id}:{entry['row_no']}",
            actor=actor_id or None,
            notes=OPENING_STOCK_REASON,
        )
        added += 1
        total_quantity += quantity

    return {"created": created, "addedToExisting": added, "totalQuantity": total_quantity}
