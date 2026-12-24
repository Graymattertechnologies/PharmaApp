
from datetime import date, datetime, timezone, timedelta
import uuid
from typing import Any

from fastapi import APIRouter, Body, Depends, HTTPException, Query, Request
from pydantic import BaseModel, Field

from app.common.deps import get_current_user, get_db
from app.common.store_scope import resolve_store_id
from app.core.errors import ApiError
from app.modules.inventory_batches_stock_ledger.sql_sync import mirror_adjustment_to_sql
from app.modules.stock import core as stock

router = APIRouter()


def _live(db: Any) -> bool:
    """True on the running app, where stock lives in the single stock list."""
    pool = getattr(db, "pool", None) if db is not None else None
    return pool is not None and callable(getattr(pool, "acquire", None))


def _col(db: Any, name: str):
    col = getattr(db, name, None)
    if col is not None:
        return col
    if hasattr(db, "__getitem__"):
        try:
            return db[name]
        except Exception:
            return None
    return None


async def _find_product(db: Any, product_id: Any):
    products_col = _col(db, "products")
    if products_col is None or product_id is None:
        return None
    prod = await products_col.find_one({"_id": product_id})
    if prod is None:
        prod = await products_col.find_one({"id": str(product_id)})
    return prod


def _database(request: Request):
    db = getattr(request.app.state, "db", None)
    if db is None:
        raise HTTPException(
            status_code=503,
            detail={
                "code": "DATABASE_NOT_CONFIGURED",
                "message": "PostgreSQL is not configured",
            },
        )
    return db


def _expiry_status(expiry_date, today, critical_days, warning_days):
    if isinstance(expiry_date, datetime):
        expiry_day = expiry_date.date()
    elif isinstance(expiry_date, date):
        expiry_day = expiry_date
    elif isinstance(expiry_date, str):
        try:
            expiry_day = date.fromisoformat(expiry_date.strip()[:10])
        except ValueError:
            return "NO_EXPIRY", None
    else:
        return "NO_EXPIRY", None

    days_left = (expiry_day - today).days

    if days_left < 0:
        return "EXPIRED", days_left
    if days_left <= critical_days:
        return "CRITICAL", days_left
    if days_left <= warning_days:
        return "WARNING", days_left
    return "OK", days_left


async def _expiry_rows(db, store_id):
    settings = await db.stock_settings.find_one(
        {"store_id": store_id}
    ) or {}

    critical_days = int(settings.get("expiry_critical_days", 30))
    warning_days = int(settings.get("expiry_warning_days", 90))

    if critical_days < 0 or warning_days < critical_days:
        raise HTTPException(
            status_code=500,
            detail={
                "code": "INVALID_EXPIRY_SETTINGS",
                "message": "Expiry thresholds are configured incorrectly",
            },
        )

    today = datetime.now(
        timezone(timedelta(hours=5, minutes=30))
    ).date()
    rows = []
    seen_keys: set[tuple[str, str]] = set()

    if _live(db):
        # The shop's single stock list: one row per batch that still has stock.
        async with stock.pool_of(db).acquire() as conn:
            items = await stock.list_items(conn, store_id, include_empty=False)
        for item in items:
            expiry_day = item["expiry_date"].date()
            status, days_left = _expiry_status(expiry_day, today, critical_days, warning_days)
            rows.append({
                "batch_id": item["id"],
                "product_id": item["product_id"],
                "product_name": item["medicine_name"],
                "batch_number": item["batch_number"],
                "expiry_date": expiry_day.isoformat(),
                "days_left": days_left,
                "status": status,
                "quantity_base": float(item["quantity"]),
                "base_unit": (item["base_unit"] or "tablet").lower(),
                "pack_equivalent": None,
            })
        return rows

    batch_sources = []
    batches_col = _col(db, "batches")
    if batches_col is not None:
        async for batch in batches_col.find({"store_id": store_id}):
            batch_sources.append(("batches", batch))

    # Include InventoryService batches (app_documents["inventoryBatches"]) when live
    inv_batches_col = _col(db, "inventoryBatches")
    if inv_batches_col is not None:
        async for batch in inv_batches_col.find({"store_id": store_id}):
            batch_sources.append(("inventoryBatches", batch))

    balances_col = _col(db, "stock_balances")
    for source_name, batch in batch_sources:
        pid = batch.get("product_id")
        batch_no = str(batch.get("batch_number", "") or "")
        dedupe_key = (str(pid or ""), batch_no.upper())
        if dedupe_key in seen_keys:
            continue

        product = await _find_product(db, pid)
        if product is None and source_name == "batches":
            continue
        product = product or {}
        seen_keys.add(dedupe_key)

        balance = {}
        if balances_col is not None:
            balance = await balances_col.find_one({
                "store_id": store_id,
                "batch_id": batch.get("_id"),
                "product_id": pid,
            }) or {}

        expiry_date = batch.get("expiry_date")
        status, days_left = _expiry_status(
            expiry_date, today, critical_days, warning_days
        )

        if isinstance(expiry_date, (datetime, date)):
            expiry_output = expiry_date.isoformat()
        elif isinstance(expiry_date, str):
            try:
                raw_exp = expiry_date.strip()[:10]
                if len(raw_exp) == 7:
                    raw_exp = f"{raw_exp}-28"
                expiry_output = date.fromisoformat(raw_exp).isoformat()
            except ValueError:
                expiry_output = None
        else:
            expiry_output = None

        raw_qty = balance.get("quantity_base")
        if raw_qty is None:
            raw_qty = batch.get("quantity_base")
        if raw_qty is None:
            raw_qty = batch.get("quantity")
        quantity = float(raw_qty or 0)

        pack_size = int(product.get("pack_size_base", 0) or 0)
        pack_unit = product.get("pack_unit", "pack")
        if pack_size <= 0 and isinstance(product.get("unit_conversions"), list) and product["unit_conversions"]:
            first_conv = product["unit_conversions"][0]
            if isinstance(first_conv, dict):
                pack_size = int(first_conv.get("factor", 0) or 0)
                pack_unit = first_conv.get("pack_unit", pack_unit)

        rows.append({
            "batch_id": str(batch.get("_id", "")),
            "product_id": str(pid or ""),
            "product_name": (
                product.get("name")
                or product.get("brand_name")
                or batch.get("medicine_name")
                or "Unknown product"
            ),
            "batch_number": batch_no,
            "expiry_date": expiry_output,
            "days_left": days_left,
            "status": status,
            "quantity_base": quantity,
            "base_unit": product.get("base_unit", "tablet"),
            "pack_equivalent": (
                f"{quantity / pack_size:g} {pack_unit}"
                if pack_size > 0 else None
            ),
        })

    return rows


@router.get("/stores/{store_id}/inventory/expiry/summary")
async def expiry_summary(store_id: str, request: Request):
    rows = await _expiry_rows(_database(request), store_id)

    counts = {
        "expired": 0,
        "critical": 0,
        "warning": 0,
        "ok": 0,
        "no_expiry": 0,
    }
    keys = {
        "EXPIRED": "expired",
        "CRITICAL": "critical",
        "WARNING": "warning",
        "OK": "ok",
        "NO_EXPIRY": "no_expiry",
    }

    for row in rows:
        counts[keys[row["status"]]] += 1

    return counts


@router.get("/stores/{store_id}/inventory/expiry")
async def expiry_list(
    store_id: str,
    request: Request,
    status: list[str] | None = Query(default=None),
    q: str | None = Query(default=None, max_length=100),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
):
    allowed = {"EXPIRED", "CRITICAL", "WARNING", "OK", "NO_EXPIRY"}

    if status and any(value not in allowed for value in status):
        raise HTTPException(
            status_code=422,
            detail={
                "code": "INVALID_EXPIRY_STATUS",
                "message": "One or more expiry statuses are invalid",
            },
        )

    rows = await _expiry_rows(_database(request), store_id)

    if status:
        selected = set(status)
        rows = [row for row in rows if row["status"] in selected]

    if q and q.strip():
        term = q.strip().casefold()
        rows = [
            row for row in rows
            if term in row["product_name"].casefold()
            or term in row["batch_number"].casefold()
        ]

    rows.sort(key=lambda row: (
        row["expiry_date"] is None,
        row["expiry_date"] or "",
        row["product_name"].casefold(),
    ))

    total = len(rows)
    start = (page - 1) * page_size

    return {"items": rows[start:start + page_size], "total": total}


# ---------------------------------------------------------------------------
# Disposal of expired / expiring batches (the "Dispose batch" screen)
#
# A disposal is first saved as a request (PENDING_APPROVAL). Approving it takes
# the quantity off the batch in the single stock list and records the movement
# in the stock ledger: ADJUSTMENT_SUBTRACT when destroyed, RETURN_OUT when sent
# back to the supplier. Requests are kept in the "disposals" collection, the
# same document store reconciliations use.
# ---------------------------------------------------------------------------

_DISPOSAL_MOVEMENT = {
    "DESTROYED": stock.ADJUST_SUBTRACT,
    "SUPPLIER_RETURN": stock.RETURN_OUT,
}
_DISPOSABLE_STATUSES = {"EXPIRED", "CRITICAL", "WARNING"}
_APPROVER_ROLES = {"SHOP_OWNER", "SUPER_ADMIN"}


class DisposalRequest(BaseModel):
    batch_id: str = Field(min_length=1, max_length=64)
    quantity_base: float = Field(gt=0)
    disposal_type: str
    note: str | None = Field(default=None, max_length=500)


def _disposals(db: Any):
    col = _col(db, "disposals")
    if col is None:
        _service_unavailable("DISPOSALS_UNAVAILABLE", "Disposal storage is unavailable")
    return col


def _disposal_out(doc: dict) -> dict:
    keys = (
        "id", "status", "batch_id", "product_id", "product_name", "batch_number",
        "expiry_date", "base_unit", "quantity_base", "disposal_type", "note",
        "requested_by", "requested_at", "approved_by", "approved_at",
        "transaction_id", "new_balance_base",
    )
    return {k: doc.get(k) for k in keys}


async def post_disposal(conn: Any, store_id: str, doc: dict, actor: str) -> dict:
    """Take a disposal's quantity off its batch. Safe to repeat: the ledger key
    is the disposal id, so a retried approval never removes stock twice."""
    kind = "Returned to supplier" if doc["disposal_type"] == "SUPPLIER_RETURN" else "Destroyed"
    note = f"Disposal {doc['id']} ({kind})"
    if doc.get("note"):
        note = f"{note}: {doc['note']}"
    updated = await stock.issue_from_batch(
        conn,
        store_id,
        doc["batch_id"],
        float(doc["quantity_base"]),
        movement_type=_DISPOSAL_MOVEMENT[doc["disposal_type"]],
        source={"type": "EXPIRY_DISPOSAL", "id": doc["id"]},
        idempotency_key=f"DISPOSAL:{doc['id']}",
        actor=actor,
        notes=note[:500],
        allow_expired=True,
    )
    tx_id = updated.get("transaction_id")
    if not tx_id:
        # Already posted earlier: read back the ledger row written then.
        tx_id = await conn.fetchval(
            "SELECT id FROM stock_transactions WHERE store_id = $1 AND idempotency_key = $2",
            store_id,
            f"DISPOSAL:{doc['id']}",
        )
    return {"transaction_id": tx_id, "new_balance_base": float(updated["current_quantity"])}


@router.post("/stores/{store_id}/inventory/expiry/disposals", status_code=201)
async def request_disposal(
    store_id: str,
    payload: DisposalRequest,
    request: Request,
    user: dict[str, Any] = Depends(get_current_user),
    pool: Any = Depends(get_db),
):
    store_id = await resolve_store_id(pool, user, store_id)
    db = _database(request)
    if payload.disposal_type not in _DISPOSAL_MOVEMENT:
        raise ApiError(422, "INVALID_DISPOSAL_TYPE", "Choose Destroyed or Returned to supplier")

    row = next(
        (r for r in await _expiry_rows(db, store_id) if r["batch_id"] == payload.batch_id),
        None,
    )
    if row is None:
        raise ApiError(404, "BATCH_NOT_FOUND", "This batch was not found or has no stock left")
    if row["status"] not in _DISPOSABLE_STATUSES:
        raise ApiError(400, "BATCH_NOT_DISPOSABLE", "Only expired or expiring batches can be disposed of here")
    if payload.quantity_base > float(row["quantity_base"]) + 1e-9:
        raise ApiError(
            400,
            "INSUFFICIENT_STOCK",
            f"Only {float(row['quantity_base']):g} {row['base_unit']} left in this batch",
        )

    disposal_id = f"DSP-{uuid.uuid4().hex[:10].upper()}"
    doc = {
        "_id": disposal_id,
        "id": disposal_id,
        "store_id": store_id,
        "status": "PENDING_APPROVAL",
        "batch_id": row["batch_id"],
        "product_id": row["product_id"],
        "product_name": row["product_name"],
        "batch_number": row["batch_number"],
        "expiry_date": row["expiry_date"],
        "base_unit": row["base_unit"],
        "quantity_base": float(payload.quantity_base),
        "disposal_type": payload.disposal_type,
        "note": (payload.note or "").strip() or None,
        "requested_by": str(user.get("sub") or ""),
        "requested_at": datetime.now(timezone.utc).isoformat(),
        "approved_by": None,
        "approved_at": None,
        "transaction_id": None,
        "new_balance_base": None,
    }
    await _disposals(db).insert_one(doc)
    return _disposal_out(doc)


@router.get("/stores/{store_id}/inventory/expiry/disposals")
async def list_disposals(
    store_id: str,
    request: Request,
    status: str | None = Query(default=None, max_length=32),
    user: dict[str, Any] = Depends(get_current_user),
    pool: Any = Depends(get_db),
):
    store_id = await resolve_store_id(pool, user, store_id)
    query: dict[str, Any] = {"store_id": store_id}
    if status:
        query["status"] = status
    items = [_disposal_out(d) async for d in _disposals(_database(request)).find(query)]
    items.sort(key=lambda d: d.get("requested_at") or "", reverse=True)
    return {"items": items, "total": len(items)}


@router.post("/stores/{store_id}/inventory/expiry/disposals/{disposal_id}/approve")
async def approve_disposal(
    store_id: str,
    disposal_id: str,
    request: Request,
    user: dict[str, Any] = Depends(get_current_user),
    pool: Any = Depends(get_db),
):
    store_id = await resolve_store_id(pool, user, store_id)
    if user.get("role") not in _APPROVER_ROLES:
        raise ApiError(403, "FORBIDDEN_ROLE", "Only the shop owner can approve a disposal")
    db = _database(request)
    col = _disposals(db)
    doc = await col.find_one({"id": disposal_id, "store_id": store_id})
    if doc is None:
        raise ApiError(404, "DISPOSAL_NOT_FOUND", "This disposal request was not found")
    if doc.get("status") == "APPROVED":
        return _disposal_out(doc)  # approving twice changes nothing
    if doc.get("status") != "PENDING_APPROVAL":
        raise ApiError(400, "DISPOSAL_CLOSED", "This disposal request is already closed")
    if not _live(db):
        _service_unavailable("STOCK_UNAVAILABLE", "The stock list is not available right now")

    approver = str(user.get("sub") or "")
    async with stock.pool_of(db).acquire() as conn:
        async with conn.transaction():
            posted = await post_disposal(conn, store_id, doc, approver)

    changes = {
        "status": "APPROVED",
        "approved_by": approver,
        "approved_at": datetime.now(timezone.utc).isoformat(),
        **posted,
    }
    await col.update_one({"id": disposal_id, "store_id": store_id}, {"$set": changes})
    return _disposal_out({**doc, **changes})


def _low_stock_threshold(product, settings):
    """Return a configured threshold in base units, or None if unspecified."""
    for key in (
        "reorder_level_base",
        "minimum_stock_base",
        "min_stock_level_base",
    ):
        value = product.get(key)
        if value is not None:
            try:
                threshold = float(value)
                return threshold if threshold >= 0 else None
            except (TypeError, ValueError):
                return None

    product_id = str(product.get("_id", ""))
    thresholds = settings.get("low_stock_thresholds", {})
    if isinstance(thresholds, dict) and product_id in thresholds:
        try:
            threshold = float(thresholds[product_id])
            return threshold if threshold >= 0 else None
        except (TypeError, ValueError):
            return None

    return None


async def _low_stock_rows(db, store_id):
    if _live(db):
        # Sellable (unexpired) stock per medicine against its reorder level.
        async with stock.pool_of(db).acquire() as conn:
            products = await conn.fetch(
                """SELECT p.product_id, p.name, p.base_unit,
                          COALESCE(t.reorder_point, $2) AS reorder_level,
                          COALESCE(SUM(b.current_quantity) FILTER (
                              WHERE b.is_active AND b.expiry_date > CURRENT_DATE), 0) AS quantity
                     FROM stock_products p
                     LEFT JOIN inventory_thresholds t
                            ON t.store_id = p.store_id AND t.product_id = p.product_id
                     LEFT JOIN batches b
                            ON b.store_id = p.store_id AND b.product_id = p.product_id
                    WHERE p.store_id = $1 AND p.archived = FALSE
                    GROUP BY p.product_id, p.name, p.base_unit, t.reorder_point
                    -- A medicine never stocked yet is "Not stocked yet", not
                    -- out of stock (same rule as Home and Stock & batches).
                   HAVING COUNT(b.id) FILTER (WHERE b.is_active) > 0""",
                store_id,
                stock.DEFAULT_REORDER_LEVEL,
            )
        live_rows = []
        for p in products:
            quantity = float(p["quantity"])
            threshold = float(p["reorder_level"])
            if quantity <= threshold:
                live_rows.append({
                    "product_id": p["product_id"],
                    "product_name": p["name"],
                    "quantity_base": quantity,
                    "reorder_level_base": threshold,
                    "base_unit": (p["base_unit"] or "tablet").lower(),
                    "shortage_base": max(0.0, threshold - quantity),
                    "status": "OUT_OF_STOCK" if quantity <= 0 else "LOW_STOCK",
                })
        live_rows.sort(key=lambda row: (row["quantity_base"] - row["reorder_level_base"], row["product_name"].casefold()))
        return live_rows

    settings = await db.stock_settings.find_one(
        {"store_id": store_id}
    ) or {}

    totals = {}
    async for balance in db.stock_balances.find({"store_id": store_id}):
        product_id = balance.get("product_id")
        if product_id is None:
            continue
        try:
            raw = balance.get("quantity_base")
            if raw is None:
                raw = balance.get("current_stock")
            quantity = float(raw or 0)
        except (TypeError, ValueError):
            continue

        key = str(product_id)
        totals[key] = totals.get(key, 0.0) + quantity

    rows = []
    async for product in db.products.find({}):
        product_id = product.get("_id") or product.get("id")
        if product_id is None:
            continue

        threshold = _low_stock_threshold(product, settings)
        if threshold is None:
            continue

        quantity = totals.get(str(product_id), 0.0)
        if quantity <= threshold:
            rows.append({
                "product_id": str(product_id),
                "product_name": (
                    product.get("name")
                    or product.get("brand_name")
                    or "Unknown product"
                ),
                "quantity_base": quantity,
                "reorder_level_base": threshold,
                "base_unit": product.get("base_unit", ""),
                "shortage_base": max(0.0, threshold - quantity),
                "status": "OUT_OF_STOCK" if quantity <= 0 else "LOW_STOCK",
            })

    rows.sort(key=lambda row: (
        row["quantity_base"] - row["reorder_level_base"],
        row["product_name"].casefold(),
    ))
    return rows


@router.get("/stores/{store_id}/inventory/low-stock")
async def low_stock_list(
    store_id: str,
    request: Request,
    q: str | None = Query(default=None, max_length=100),
    status: list[str] | None = Query(default=None),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
):
    db = _database(request)
    rows = await _low_stock_rows(db, store_id)

    # Filter chips: OUT_OF_STOCK and/or LOW (LOW_STOCK accepted too).
    if status:
        wanted = {"LOW_STOCK" if s.upper() == "LOW" else s.upper() for s in status}
        rows = [row for row in rows if row["status"] in wanted]

    if q and q.strip():
        term = q.strip().casefold()
        rows = [
            row for row in rows
            if term in row["product_name"].casefold()
        ]

    total = len(rows)
    start = (page - 1) * page_size
    return {"items": rows[start:start + page_size], "total": total}


@router.get("/stores/{store_id}/inventory/low-stock/summary")
async def low_stock_summary(store_id: str, request: Request):
    rows = await _low_stock_rows(_database(request), store_id)
    out_of_stock = sum(row["status"] == "OUT_OF_STOCK" for row in rows)
    return {
        "low_stock": len(rows),
        "out_of_stock": out_of_stock,
        "low": len(rows) - out_of_stock,
        "products": len(rows),
        "thresholds_configured": len(rows),
    }


@router.put("/stores/{store_id}/inventory/low-stock/{product_id}/reorder-level")
async def set_low_stock_reorder_level(
    store_id: str,
    product_id: str,
    request: Request,
    payload: dict[str, Any] = Body(default={}),
):
    db = _database(request)
    level = float(payload.get("reorder_level_base", 0) or 0)
    if level < 0:
        raise HTTPException(status_code=422, detail="reorder_level_base must be >= 0")

    if _live(db):
        # Reorder levels live in the single stock list (used by every screen).
        async with stock.pool_of(db).acquire() as conn:
            await stock.set_reorder_level(conn, store_id, product_id, int(round(level)))
        return {"product_id": product_id, "reorder_level_base": level}

    settings = await db.stock_settings.find_one({"store_id": store_id}) or {"store_id": store_id}
    thresholds = dict(settings.get("low_stock_thresholds") or {})
    if level == 0:
        thresholds.pop(product_id, None)
    else:
        thresholds[product_id] = level

    settings_col = _col(db, "stock_settings")
    if settings_col is not None:
        await settings_col.update_one(
            {"store_id": store_id},
            {"$set": {"store_id": store_id, "low_stock_thresholds": thresholds}},
            upsert=True,
        )
    return {"product_id": product_id, "reorder_level_base": level}


def _recon_summary(doc: dict[str, Any]) -> dict[str, Any]:
    lines = doc.get("lines") or []
    counted = sum(1 for l in lines if l.get("counted_base") is not None)
    variances = sum(
        1
        for l in lines
        if l.get("counted_base") is not None
        and abs(float(l["counted_base"]) - float(l["system_base"])) > 1e-6
    )
    return {
        "id": doc["id"],
        "status": doc["status"],
        "scope": doc.get("scope", "FULL_STORE"),
        "created_by": doc.get("created_by", "user_owner"),
        "created_at": doc["created_at"],
        "lines_total": len(lines),
        "lines_counted": counted,
        "lines_with_variance": variances,
        "note": doc.get("note"),
        "approved_by": doc.get("approved_by"),
    }


@router.get("/stores/{store_id}/inventory/reconciliations")
async def list_reconciliations(
    store_id: str,
    request: Request,
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=20, ge=1, le=100),
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    docs: list[dict[str, Any]] = []
    if recon_col is not None:
        async for doc in recon_col.find({"store_id": store_id}):
            docs.append(doc)
    docs.sort(key=lambda d: str(d.get("created_at", "")), reverse=True)
    total = len(docs)
    start = (page - 1) * page_size
    return {
        "items": [_recon_summary(d) for d in docs[start:start + page_size]],
        "total": total,
    }


async def _new_count_lines(db, store_id: str) -> list[dict[str, Any]]:
    """The batches a new stock count lists, with the stock the system holds."""
    rows = await _expiry_rows(db, store_id)
    return [
        {
            "batch_id": r["batch_id"],
            "product_id": r["product_id"],
            "product_name": r["product_name"],
            "batch_number": r["batch_number"],
            "expiry_date": r["expiry_date"],
            "base_unit": r["base_unit"] or "tablet",
            "system_base": float(r["quantity_base"]),
            "counted_base": None,
            "transaction_id": None,
        }
        for r in rows
    ]


@router.get("/stores/{store_id}/inventory/count-lines")
async def new_count_lines(store_id: str, request: Request):
    """What a stock count started now would list. The app keeps this on the
    device so a count can also be started (and done) offline."""
    db = _database(request)
    lines = await _new_count_lines(db, store_id)
    return {"lines": lines, "total": len(lines)}


@router.post("/stores/{store_id}/inventory/reconciliations", status_code=201)
async def start_reconciliation(
    store_id: str,
    request: Request,
    payload: dict[str, Any] = Body(default={}),
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    if recon_col is None:
        raise HTTPException(status_code=503, detail="Reconciliation storage is unavailable")

    async for existing in recon_col.find({"store_id": store_id}):
        if existing.get("status") in ("IN_PROGRESS", "PENDING_APPROVAL"):
            raise HTTPException(
                status_code=409,
                detail="An open reconciliation session already exists for this store.",
            )

    now_iso = datetime.now(timezone.utc).isoformat()
    recon_id = f"RECON-{uuid.uuid4().hex[:8].upper()}"
    created_by = request.headers.get("X-User-Id", "user_owner")
    lines = await _new_count_lines(db, store_id)
    doc = {
        "_id": recon_id,
        "id": recon_id,
        "store_id": store_id,
        "status": "IN_PROGRESS",
        "scope": "FULL_STORE",
        "created_by": created_by,
        "created_at": now_iso,
        "note": payload.get("note"),
        "approved_by": None,
        "lines": lines,
    }
    await recon_col.insert_one(doc)
    return _recon_summary(doc)


@router.get("/stores/{store_id}/inventory/reconciliations/{recon_id}")
async def get_reconciliation_detail(
    store_id: str,
    recon_id: str,
    request: Request,
    view: str = Query(default="all"),
    q: str | None = Query(default=None),
    page: int = Query(default=1, ge=1),
    page_size: int = Query(default=50, ge=1, le=200),
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    doc = await recon_col.find_one({"id": recon_id, "store_id": store_id}) if recon_col is not None else None
    if doc is None:
        raise HTTPException(status_code=404, detail=f"Reconciliation '{recon_id}' not found")

    lines = list(doc.get("lines") or [])
    if view == "uncounted":
        lines = [l for l in lines if l.get("counted_base") is None]
    elif view == "variance":
        lines = [
            l for l in lines
            if l.get("counted_base") is not None
            and abs(float(l["counted_base"]) - float(l["system_base"])) > 1e-6
        ]

    if q and q.strip():
        term = q.strip().casefold()
        lines = [
            l for l in lines
            if term in str(l.get("product_name", "")).casefold()
            or term in str(l.get("batch_number", "")).casefold()
        ]

    total = len(lines)
    start = (page - 1) * page_size
    return {
        "recon": _recon_summary(doc),
        "lines": lines[start:start + page_size],
        "total": total,
    }


@router.put("/stores/{store_id}/inventory/reconciliations/{recon_id}/counts")
async def save_reconciliation_counts(
    store_id: str,
    recon_id: str,
    request: Request,
    payload: dict[str, Any] = Body(default={}),
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    doc = await recon_col.find_one({"id": recon_id, "store_id": store_id}) if recon_col is not None else None
    if doc is None:
        raise HTTPException(status_code=404, detail=f"Reconciliation '{recon_id}' not found")
    if doc.get("status") != "IN_PROGRESS":
        raise HTTPException(status_code=400, detail="Counts can only be edited while IN_PROGRESS")

    updates = {
        str(c["batch_id"]): (float(c["counted_base"]) if c.get("counted_base") is not None else None)
        for c in (payload.get("counts") or [])
        if "batch_id" in c
    }
    for line in doc.get("lines") or []:
        if line["batch_id"] in updates:
            val = updates[line["batch_id"]]
            if val is not None and val < 0:
                raise HTTPException(status_code=422, detail="Counted quantity cannot be negative")
            line["counted_base"] = val

    await recon_col.update_one(
        {"id": recon_id, "store_id": store_id},
        {"$set": {"lines": doc["lines"]}},
    )
    return _recon_summary(doc)


@router.post("/stores/{store_id}/inventory/reconciliations/{recon_id}/submit")
async def submit_reconciliation(
    store_id: str,
    recon_id: str,
    request: Request,
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    doc = await recon_col.find_one({"id": recon_id, "store_id": store_id}) if recon_col is not None else None
    if doc is None:
        raise HTTPException(status_code=404, detail=f"Reconciliation '{recon_id}' not found")
    if doc.get("status") != "IN_PROGRESS":
        raise HTTPException(status_code=400, detail="Only IN_PROGRESS reconciliations can be submitted")

    doc["status"] = "PENDING_APPROVAL"
    await recon_col.update_one(
        {"id": recon_id, "store_id": store_id},
        {"$set": {"status": "PENDING_APPROVAL"}},
    )
    return _recon_summary(doc)


@router.post("/stores/{store_id}/inventory/reconciliations/{recon_id}/approve")
async def approve_reconciliation(
    store_id: str,
    recon_id: str,
    request: Request,
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    doc = await recon_col.find_one({"id": recon_id, "store_id": store_id}) if recon_col is not None else None
    if doc is None:
        raise HTTPException(status_code=404, detail=f"Reconciliation '{recon_id}' not found")
    if doc.get("status") not in ("IN_PROGRESS", "PENDING_APPROVAL"):
        raise HTTPException(status_code=400, detail="Reconciliation is already finalized or cancelled")

    approver = request.headers.get("X-User-Id", "user_owner")
    now_iso = datetime.now(timezone.utc).isoformat()
    inv_batches_col = _col(db, "inventoryBatches")
    batches_col = _col(db, "batches")
    balances_col = _col(db, "stock_balances")
    movements_col = _col(db, "stockMovements")

    for line in doc.get("lines") or []:
        if line.get("counted_base") is None:
            continue
        delta = float(line["counted_base"]) - float(line["system_base"])
        if abs(delta) <= 1e-6:
            continue

        tx_id = f"ADJ-{uuid.uuid4().hex[:8].upper()}"
        line["transaction_id"] = tx_id
        pid = line.get("product_id", "")
        batch_no = line.get("batch_number", "")

        if _live(db):
            # Set the batch to the counted quantity in the single stock list.
            async with stock.pool_of(db).acquire() as conn:
                async with conn.transaction():
                    adjusted = await stock.set_batch_quantity(
                        conn,
                        store_id,
                        line["batch_id"],
                        float(line["counted_base"]),
                        reason=f"Stock count {recon_id}",
                        actor=approver,
                        source={"type": "STOCK_AUDIT", "id": recon_id},
                    )
            line["transaction_id"] = adjusted.get("transaction_id", tx_id)
            continue

        if inv_batches_col is not None and pid and batch_no:
            await inv_batches_col.update_one(
                {"store_id": store_id, "product_id": pid, "batch_number": batch_no},
                {"$set": {"quantity": int(round(float(line["counted_base"]))), "updated_at": now_iso}},
            )
        if batches_col is not None:
            await batches_col.update_one(
                {"_id": line["batch_id"], "store_id": store_id},
                {"$set": {"quantity_base": float(line["counted_base"]), "updated_at": now_iso}},
            )
        if balances_col is not None and pid:
            bal = await balances_col.find_one({"store_id": store_id, "product_id": pid})
            if bal is not None:
                cur = float(bal.get("current_stock") if bal.get("current_stock") is not None else bal.get("quantity_base", 0))
                new_val = max(0.0, cur + delta)
                field = "current_stock" if "current_stock" in bal else "quantity_base"
                await balances_col.update_one(
                    {"store_id": store_id, "product_id": pid},
                    {"$set": {field: int(round(new_val)) if field == "current_stock" else new_val, "updated_at": now_iso}},
                )
        if movements_col is not None:
            await movements_col.insert_one({
                "movement_id": tx_id,
                "store_id": store_id,
                "product_id": pid,
                "product_name": line.get("product_name", pid),
                "batch_number": batch_no,
                "quantity": int(round(delta)),
                "unit": line.get("base_unit", "tablet"),
                "movement_type": "RECONCILIATION_ADJ",
                "source_doc_type": "RECONCILIATION",
                "source_doc_id": recon_id,
                "source_doc_number": recon_id,
                "posted_by": approver,
                "created_at": now_iso,
            })

        await mirror_adjustment_to_sql(
            db=db,
            store_id=store_id,
            product_id=pid,
            batch_number=batch_no,
            counted_base=float(line["counted_base"]),
            delta_quantity=delta,
            recon_id=recon_id,
            approved_by=approver,
        )

    doc["status"] = "APPROVED"
    doc["approved_by"] = approver
    await recon_col.update_one(
        {"id": recon_id, "store_id": store_id},
        {"$set": {"status": "APPROVED", "approved_by": approver, "lines": doc["lines"]}},
    )
    return _recon_summary(doc)


@router.post("/stores/{store_id}/inventory/reconciliations/{recon_id}/cancel")
async def cancel_reconciliation(
    store_id: str,
    recon_id: str,
    request: Request,
):
    db = _database(request)
    recon_col = _col(db, "reconciliations")
    doc = await recon_col.find_one({"id": recon_id, "store_id": store_id}) if recon_col is not None else None
    if doc is None:
        raise HTTPException(status_code=404, detail=f"Reconciliation '{recon_id}' not found")
    if doc.get("status") == "APPROVED":
        raise HTTPException(status_code=400, detail="Approved reconciliation cannot be cancelled")

    doc["status"] = "CANCELLED"
    await recon_col.update_one(
        {"id": recon_id, "store_id": store_id},
        {"$set": {"status": "CANCELLED"}},
    )
    return _recon_summary(doc)
