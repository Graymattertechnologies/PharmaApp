"""The shop's single stock list.

All stock lives in the batch ledger tables:

* ``batches``            one row per medicine batch with its current quantity
* ``stock_transactions`` append-only ledger of every movement (signed quantity)
* ``stock_balances``     per-batch projection kept equal to ``batches.current_quantity``
* ``stock_products``     per-shop medicine details (name, barcode, selling price)
* ``inventory_thresholds`` reorder level per medicine

Every action that changes stock goes through this module, so New Bill, supplier
bills (M4), purchase-order receipts (M3), sales registers (M7), manual stock
entry, stock counts (M5/M6) and every screen that shows stock read and write the
same rows, keyed by the shop's real id.

Functions take an asyncpg connection so callers can include stock changes in
their own transaction (e.g. a bill and its stock deduction commit together).
"""

from __future__ import annotations

import json
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Any, Iterable

from app.core.errors import ApiError
from app.modules.plans.service import check_medicine_limit

# Movement types understood by the ledger screens (M5).
PURCHASE_IN = "PURCHASE_IN"
SALES_OUT = "SALES_REPORT_OUT"
RETURN_IN = "RETURN_IN"
RETURN_OUT = "RETURN_OUT"
ADJUST_ADD = "ADJUSTMENT_ADD"
ADJUST_SUBTRACT = "ADJUSTMENT_SUBTRACT"

_INWARD = {PURCHASE_IN, RETURN_IN, ADJUST_ADD}
_OUTWARD = {SALES_OUT, RETURN_OUT, ADJUST_SUBTRACT}

DEFAULT_REORDER_LEVEL = 10
EXPIRY_WARNING_DAYS = 30


def pool_of(db: Any) -> Any:
    """Return the asyncpg pool behind an app db object, a pool, or a request."""
    pool = getattr(db, "pool", None)
    if pool is not None:
        return pool
    if hasattr(db, "acquire"):
        return db
    state = getattr(getattr(db, "app", None), "state", None)
    if state is not None and getattr(state, "pg_pool", None) is not None:
        return state.pg_pool
    raise RuntimeError("PostgreSQL pool is not available for the stock ledger")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _today() -> date:
    return _now().date()


def parse_expiry(raw: Any) -> date:
    """Accept a date, datetime, 'YYYY-MM-DD' or 'YYYY-MM' (end of month)."""
    if isinstance(raw, datetime):
        return raw.date()
    if isinstance(raw, date):
        return raw
    text = str(raw or "").strip()
    if not text:
        return date(2099, 12, 31)
    try:
        return datetime.fromisoformat(text.replace("Z", "+00:00")).date()
    except ValueError:
        pass
    parts = text[:10].split("-")
    year = int(parts[0])
    month = int(parts[1]) if len(parts) > 1 else 12
    if len(parts) >= 3 and parts[2].isdigit():
        return date(year, month, int(parts[2]))
    next_month = date(year + (month // 12), month % 12 + 1, 1)
    return next_month - timedelta(days=1)


def _new_id(prefix: str) -> str:
    return f"{prefix}-{uuid.uuid4().hex[:12].upper()}"


# ---------------------------------------------------------------------------
# Medicines (stock_products) and reorder levels
# ---------------------------------------------------------------------------


async def find_product(conn: Any, store_id: str, *, product_id: str | None = None, name: str | None = None) -> dict | None:
    if product_id:
        row = await conn.fetchrow(
            "SELECT * FROM stock_products WHERE store_id = $1 AND lower(product_id) = lower($2)",
            store_id,
            product_id.strip(),
        )
        if row:
            return dict(row)
    if name and name.strip():
        row = await conn.fetchrow(
            "SELECT * FROM stock_products WHERE store_id = $1 AND lower(name) = lower($2) ORDER BY archived, created_at LIMIT 1",
            store_id,
            name.strip(),
        )
        if row:
            return dict(row)
    return None


async def ensure_product(
    conn: Any,
    store_id: str,
    *,
    name: str,
    product_id: str | None = None,
    barcode: str | None = None,
    selling_price: float | None = None,
    base_unit: str | None = None,
    reorder_level: int | None = None,
) -> str:
    """Return the shop's product id for a medicine, creating it when new.

    A known product id wins; otherwise the medicine is matched by name, so the
    same medicine entered from different screens stays one stock line.
    """
    clean_name = (name or "").strip() or (product_id or "").strip()
    if not clean_name:
        raise ApiError(400, "VALIDATION_ERROR", "Every stock line needs a medicine name")
    existing = await find_product(conn, store_id, product_id=product_id, name=None if product_id else clean_name)
    if existing is None and product_id:
        existing = await find_product(conn, store_id, name=clean_name)
    now = _now()
    if existing is None or existing["archived"]:
        await check_medicine_limit(conn, store_id)
    if existing:
        pid = existing["product_id"]
        await conn.execute(
            """UPDATE stock_products
                  SET barcode = COALESCE(NULLIF($3, ''), barcode),
                      selling_price = CASE WHEN $4::numeric > 0 THEN $4::numeric ELSE selling_price END,
                      base_unit = COALESCE(NULLIF($5, ''), base_unit),
                      archived = FALSE,
                      updated_at = $6
                WHERE store_id = $1 AND product_id = $2""",
            store_id,
            pid,
            barcode or "",
            float(selling_price or 0),
            (base_unit or "").upper(),
            now,
        )
    else:
        pid = (product_id or "").strip()[:32] or _new_id("P")[:32]
        await conn.execute(
            """INSERT INTO stock_products
                 (store_id, product_id, name, barcode, base_unit, selling_price, archived, created_at, updated_at)
               VALUES ($1, $2, $3, NULLIF($4, ''), $5, $6, FALSE, $7, $7)
               ON CONFLICT (store_id, product_id) DO NOTHING""",
            store_id,
            pid,
            clean_name[:160],
            barcode or "",
            (base_unit or "TABLET").upper(),
            float(selling_price or 0),
            now,
        )
    if reorder_level is not None:
        await set_reorder_level(conn, store_id, pid, int(reorder_level))
    return pid


async def check_room_for(conn: Any, store_id: str, lines: list[dict]) -> None:
    """Check the plan's limit for every medicine in ``lines`` the shop does not have yet."""
    new: set[str] = set()
    for line in lines:
        name = str(line["product_name"] or line["product_id"]).strip()
        known = await find_product(conn, store_id, product_id=line["product_id"], name=name)
        if known is None or known["archived"]:
            new.add(name.lower())
    if new:
        await check_medicine_limit(conn, store_id, adding=len(new))


async def set_reorder_level(conn: Any, store_id: str, product_id: str, level: int) -> None:
    level = max(0, int(level))
    now = _now()
    await conn.execute(
        """INSERT INTO inventory_thresholds
             (id, store_id, product_id, reorder_point, safety_stock_level, reorder_quantity,
              lead_time_days, created_at, updated_at)
           VALUES ($1, $2, $3, $4::numeric, LEAST($5::numeric, $4::numeric), $6::numeric, 2, $7, $7)
           ON CONFLICT (store_id, product_id)
           DO UPDATE SET reorder_point = EXCLUDED.reorder_point,
                         safety_stock_level = LEAST(inventory_thresholds.safety_stock_level, EXCLUDED.reorder_point),
                         updated_at = EXCLUDED.updated_at""",
        _new_id("THR"),
        store_id,
        product_id,
        level,
        max(0, level // 2),
        max(level * 2, 10),
        now,
    )


# ---------------------------------------------------------------------------
# Movements
# ---------------------------------------------------------------------------


async def _already_posted(conn: Any, store_id: str, key: str | None) -> dict | None:
    if not key:
        return None
    row = await conn.fetchrow(
        "SELECT * FROM stock_transactions WHERE store_id = $1 AND idempotency_key = $2",
        store_id,
        key[:128],
    )
    return dict(row) if row else None


async def _record(
    conn: Any,
    store_id: str,
    *,
    product_id: str,
    batch: dict,
    signed_qty: float,
    movement_type: str,
    source: dict | None,
    idempotency_key: str | None,
    actor: str | None,
    notes: str | None,
    entered_qty: float | None = None,
    entered_unit: str | None = None,
    factor: float = 1.0,
) -> str:
    tx_id = _new_id("TX")
    now = _now()
    await conn.execute(
        """INSERT INTO stock_transactions
             (id, store_id, product_id, batch_id, batch_number, movement_type, quantity, base_unit,
              entered_quantity, entered_unit, conversion_factor, source_document, idempotency_key,
              is_inferred, notes, created_by, created_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12::json, $13, FALSE, $14, $15, $16)""",
        tx_id,
        store_id,
        product_id,
        batch["id"],
        batch["batch_number"],
        movement_type,
        signed_qty,
        batch.get("base_unit") or "TABLET",
        entered_qty if entered_qty is not None else abs(signed_qty),
        (entered_unit or batch.get("base_unit") or "TABLET").upper(),
        factor,
        json.dumps(source or {}, default=str),
        (idempotency_key or tx_id)[:128],
        notes,
        (actor or "")[:64] or None,
        now,
    )
    new_qty = float(batch["current_quantity"])
    await conn.execute(
        """INSERT INTO stock_balances
             (id, store_id, product_id, batch_number, current_quantity, base_unit, last_transaction_id, updated_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
           ON CONFLICT (store_id, product_id, batch_number)
           DO UPDATE SET current_quantity = EXCLUDED.current_quantity,
                         last_transaction_id = EXCLUDED.last_transaction_id,
                         updated_at = EXCLUDED.updated_at""",
        _new_id("BAL"),
        store_id,
        product_id,
        batch["batch_number"],
        new_qty,
        batch.get("base_unit") or "TABLET",
        tx_id,
        now,
    )
    return tx_id


async def receive(
    conn: Any,
    store_id: str,
    *,
    product_id: str,
    batch_number: str,
    expiry_date: Any,
    quantity: float,
    mrp: float = 0,
    purchase_rate: float = 0,
    base_unit: str = "TABLET",
    movement_type: str = PURCHASE_IN,
    source: dict | None = None,
    idempotency_key: str | None = None,
    actor: str | None = None,
    notes: str | None = None,
    entered_qty: float | None = None,
    entered_unit: str | None = None,
    factor: float = 1.0,
) -> dict:
    """Add stock to a batch (created when new). Returns the batch after the change."""
    if quantity <= 0:
        raise ApiError(400, "VALIDATION_ERROR", "Quantity to add must be more than zero")
    if movement_type not in _INWARD:
        raise ApiError(400, "VALIDATION_ERROR", f"{movement_type} is not an inward movement")
    if await _already_posted(conn, store_id, idempotency_key):
        return await get_batch_by_number(conn, store_id, product_id, batch_number)
    clean_batch = (batch_number or "").strip().upper() or f"B-{_today():%Y%m%d}"
    expiry = parse_expiry(expiry_date)
    now = _now()
    # A batch is counted in its medicine's unit (a syrup in bottles), whatever
    # default the caller passed.
    product_unit = await conn.fetchval(
        "SELECT base_unit FROM stock_products WHERE store_id = $1 AND product_id = $2", store_id, product_id
    )
    if product_unit:
        base_unit = product_unit
    row = await conn.fetchrow(
        """INSERT INTO batches
             (id, store_id, product_id, batch_number, expiry_date, mrp, purchase_rate,
              current_quantity, base_unit, is_active, created_at, updated_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, TRUE, $10, $10)
           ON CONFLICT (store_id, product_id, batch_number)
           DO UPDATE SET current_quantity = batches.current_quantity + EXCLUDED.current_quantity,
                         expiry_date = EXCLUDED.expiry_date,
                         mrp = CASE WHEN EXCLUDED.mrp > 0 THEN EXCLUDED.mrp ELSE batches.mrp END,
                         purchase_rate = CASE WHEN EXCLUDED.purchase_rate > 0 THEN EXCLUDED.purchase_rate ELSE batches.purchase_rate END,
                         is_active = TRUE,
                         updated_at = EXCLUDED.updated_at
           RETURNING *""",
        _new_id("BAT"),
        store_id,
        product_id,
        clean_batch,
        expiry,
        float(mrp or 0),
        float(purchase_rate or 0),
        float(quantity),
        (base_unit or "TABLET").upper(),
        now,
    )
    batch = dict(row)
    batch["transaction_id"] = await _record(
        conn,
        store_id,
        product_id=product_id,
        batch=batch,
        signed_qty=float(quantity),
        movement_type=movement_type,
        source=source,
        idempotency_key=idempotency_key,
        actor=actor,
        notes=notes,
        entered_qty=entered_qty,
        entered_unit=entered_unit,
        factor=factor,
    )
    return batch


async def issue_from_batch(
    conn: Any,
    store_id: str,
    batch_id: str,
    quantity: float,
    *,
    movement_type: str = SALES_OUT,
    source: dict | None = None,
    idempotency_key: str | None = None,
    actor: str | None = None,
    notes: str | None = None,
    allow_expired: bool = False,
) -> dict:
    """Take stock out of one batch. Fails without changing anything if short."""
    if quantity <= 0:
        raise ApiError(400, "VALIDATION_ERROR", "Quantity to remove must be more than zero")
    if movement_type not in _OUTWARD:
        raise ApiError(400, "VALIDATION_ERROR", f"{movement_type} is not an outward movement")
    if await _already_posted(conn, store_id, idempotency_key):
        return await get_batch(conn, store_id, batch_id)
    batch = await conn.fetchrow(
        "SELECT * FROM batches WHERE store_id = $1 AND id = $2 FOR UPDATE",
        store_id,
        batch_id,
    )
    if not batch:
        raise ApiError(404, "BATCH_NOT_FOUND", "That stock batch was not found")
    name = await product_name(conn, store_id, batch["product_id"])
    if not allow_expired and batch["expiry_date"] < _today():
        raise ApiError(400, "BATCH_EXPIRED", f"Batch {batch['batch_number']} of {name} has expired")
    available = float(batch["current_quantity"])
    if available < quantity:
        raise ApiError(400, "INSUFFICIENT_STOCK", f"Only {available:g} left of {name}")
    row = await conn.fetchrow(
        """UPDATE batches SET current_quantity = current_quantity - $3, updated_at = $4
            WHERE store_id = $1 AND id = $2 RETURNING *""",
        store_id,
        batch_id,
        float(quantity),
        _now(),
    )
    updated = dict(row)
    updated["transaction_id"] = await _record(
        conn,
        store_id,
        product_id=updated["product_id"],
        batch=updated,
        signed_qty=-float(quantity),
        movement_type=movement_type,
        source=source,
        idempotency_key=idempotency_key,
        actor=actor,
        notes=notes,
    )
    return updated


async def plan_fefo(conn: Any, store_id: str, product_id: str, quantity: float) -> list[tuple[dict, float]]:
    """Plan a deduction across unexpired batches, earliest expiry first."""
    rows = await conn.fetch(
        """SELECT * FROM batches
            WHERE store_id = $1 AND product_id = $2 AND current_quantity > 0
              AND is_active = TRUE AND expiry_date >= $3
            ORDER BY expiry_date ASC, created_at ASC""",
        store_id,
        product_id,
        _today(),
    )
    plan: list[tuple[dict, float]] = []
    remaining = float(quantity)
    for row in rows:
        if remaining <= 0:
            break
        take = min(remaining, float(row["current_quantity"]))
        plan.append((dict(row), take))
        remaining -= take
    if remaining > 0:
        available = sum(float(r["current_quantity"]) for r in rows)
        name = await product_name(conn, store_id, product_id)
        raise ApiError(400, "INSUFFICIENT_STOCK", f"Only {available:g} left of {name}")
    return plan


async def issue_fefo(
    conn: Any,
    store_id: str,
    product_id: str,
    quantity: float,
    *,
    movement_type: str = SALES_OUT,
    source: dict | None = None,
    idempotency_key: str | None = None,
    actor: str | None = None,
    notes: str | None = None,
) -> list[dict]:
    """Take stock out across batches, earliest expiry first."""
    allocations = []
    for index, (batch, take) in enumerate(await plan_fefo(conn, store_id, product_id, quantity)):
        key = f"{idempotency_key}:{index}" if idempotency_key else None
        updated = await issue_from_batch(
            conn,
            store_id,
            batch["id"],
            take,
            movement_type=movement_type,
            source=source,
            idempotency_key=key,
            actor=actor,
            notes=notes,
        )
        allocations.append({**updated, "quantity_taken": take})
    return allocations


async def set_batch_quantity(
    conn: Any,
    store_id: str,
    batch_id: str,
    new_quantity: float,
    *,
    reason: str | None = None,
    actor: str | None = None,
    source: dict | None = None,
) -> dict:
    """Correct a batch to a counted quantity, recording the difference."""
    batch = await get_batch(conn, store_id, batch_id)
    diff = float(new_quantity) - float(batch["current_quantity"])
    if diff > 0:
        return await receive(
            conn,
            store_id,
            product_id=batch["product_id"],
            batch_number=batch["batch_number"],
            expiry_date=batch["expiry_date"],
            quantity=diff,
            base_unit=batch["base_unit"],
            movement_type=ADJUST_ADD,
            source=source or {"type": "MANUAL_ADJUSTMENT"},
            actor=actor,
            notes=reason,
        )
    if diff < 0:
        return await issue_from_batch(
            conn,
            store_id,
            batch_id,
            -diff,
            movement_type=ADJUST_SUBTRACT,
            source=source or {"type": "MANUAL_ADJUSTMENT"},
            actor=actor,
            notes=reason,
            allow_expired=True,
        )
    return batch


# ---------------------------------------------------------------------------
# Reads
# ---------------------------------------------------------------------------


async def get_batch(conn: Any, store_id: str, batch_id: str) -> dict:
    row = await conn.fetchrow("SELECT * FROM batches WHERE store_id = $1 AND id = $2", store_id, batch_id)
    if not row:
        raise ApiError(404, "BATCH_NOT_FOUND", "That stock batch was not found")
    return dict(row)


async def get_batch_by_number(conn: Any, store_id: str, product_id: str, batch_number: str) -> dict:
    row = await conn.fetchrow(
        "SELECT * FROM batches WHERE store_id = $1 AND product_id = $2 AND batch_number = $3",
        store_id,
        product_id,
        (batch_number or "").strip().upper(),
    )
    if not row:
        raise ApiError(404, "BATCH_NOT_FOUND", "That stock batch was not found")
    return dict(row)


async def product_name(conn: Any, store_id: str, product_id: str) -> str:
    name = await conn.fetchval(
        "SELECT name FROM stock_products WHERE store_id = $1 AND product_id = $2",
        store_id,
        product_id,
    )
    if name:
        return str(name)
    return product_id.replace("PROD-", "").replace("-", " ").title()


_ROW_SQL = """
SELECT b.id, b.store_id, b.product_id, b.batch_number, b.expiry_date, b.mrp, b.purchase_rate,
       b.current_quantity, b.base_unit, b.is_active, b.created_at, b.updated_at,
       COALESCE(p.name, b.product_id) AS medicine_name,
       p.barcode,
       COALESCE(NULLIF(p.selling_price, 0), b.mrp, 0) AS selling_price,
       COALESCE(t.reorder_point, $2) AS reorder_level,
       COALESCE(p.archived, FALSE) AS product_archived
  FROM batches b
  LEFT JOIN stock_products p ON p.store_id = b.store_id AND p.product_id = b.product_id
  LEFT JOIN inventory_thresholds t ON t.store_id = b.store_id AND t.product_id = b.product_id
 WHERE b.store_id = $1
"""


def batch_value(row: Any) -> float:
    """What a batch's stock is worth: its quantity at the batch's own MRP (the
    price printed on that batch, per base unit). Home, Reports and Stock &
    batches all use this one rule, so the three always show the same value."""
    r = dict(row)
    quantity = float(r.get("current_quantity", r.get("quantity")) or 0)
    if quantity <= 0:
        return 0.0
    return round(quantity * float(r.get("mrp") or 0), 2)


def to_item(row: Any) -> dict:
    """Shape a batch row like the app's stock list item (one row per batch)."""
    r = dict(row)
    archived = (not r.get("is_active", True)) or bool(r.get("product_archived"))
    return {
        "_id": r["id"],
        "id": r["id"],
        "store_id": r["store_id"],
        "product_id": r["product_id"],
        "medicine_name": r["medicine_name"],
        "barcode": r.get("barcode") or "",
        "batch_number": r["batch_number"],
        "expiry_date": datetime.combine(r["expiry_date"], datetime.min.time(), tzinfo=timezone.utc),
        "quantity": int(float(r["current_quantity"])),
        "selling_price": float(r.get("selling_price") or 0),
        "mrp": float(r.get("mrp") or 0),
        "purchase_rate": float(r.get("purchase_rate") or 0),
        "reorder_level": int(float(r.get("reorder_level") or 0)),
        "stock_value": batch_value(r),
        "base_unit": r.get("base_unit") or "TABLET",
        "archived": archived,
        "created_at": r.get("created_at"),
        "updated_at": r.get("updated_at"),
    }


async def list_items(
    conn: Any,
    store_id: str,
    *,
    search: str | None = None,
    include_empty: bool = True,
    include_archived: bool = False,
) -> list[dict]:
    sql = _ROW_SQL
    args: list[Any] = [store_id, DEFAULT_REORDER_LEVEL]
    if not include_archived:
        sql += " AND b.is_active = TRUE AND COALESCE(p.archived, FALSE) = FALSE"
    if not include_empty:
        sql += " AND b.current_quantity > 0"
    if search and search.strip():
        args.append(f"%{search.strip()}%")
        n = len(args)
        sql += f" AND (p.name ILIKE ${n} OR p.barcode ILIKE ${n} OR b.batch_number ILIKE ${n} OR b.product_id ILIKE ${n})"
    sql += " ORDER BY lower(COALESCE(p.name, b.product_id)), b.expiry_date"
    return [to_item(r) for r in await conn.fetch(sql, *args)]


async def get_item(conn: Any, store_id: str, batch_id: str) -> dict:
    row = await conn.fetchrow(_ROW_SQL + " AND b.id = $3", store_id, DEFAULT_REORDER_LEVEL, batch_id)
    if not row:
        raise ApiError(404, "INVENTORY_ITEM_NOT_FOUND", "Medicine not found in inventory")
    return to_item(row)


async def movements_for_batch(conn: Any, store_id: str, batch_id: str) -> list[dict]:
    rows = await conn.fetch(
        """SELECT * FROM stock_transactions WHERE store_id = $1 AND batch_id = $2
            ORDER BY created_at DESC LIMIT 200""",
        store_id,
        batch_id,
    )
    return [dict(r) for r in rows]


async def summary(conn: Any, store_id: str) -> dict:
    items = await list_items(conn, store_id)
    today = _today()
    soon = today + timedelta(days=EXPIRY_WARNING_DAYS)
    later = today + timedelta(days=90)
    # Expiry counts batches that still hold stock, like the Expiry page: a batch
    # that was sold out or disposed of has nothing left to expire.
    stocked = [i for i in items if i["quantity"] > 0]
    # Low stock counts medicines, like the Low stock page: unexpired stock across
    # all of a medicine's batches at or below its reorder level.
    sellable: dict[str, int] = {}
    reorder: dict[str, int] = {}
    for i in items:
        pid = i["product_id"]
        fresh = i["expiry_date"].date() >= today
        sellable[pid] = sellable.get(pid, 0) + (i["quantity"] if fresh and i["quantity"] > 0 else 0)
        reorder[pid] = max(reorder.get(pid, 0), i["reorder_level"])
    return {
        "totalItems": len(items),
        "totalUnits": sum(i["quantity"] for i in items),
        "lowStock": sum(1 for pid, qty in sellable.items() if qty <= reorder[pid]),
        "expiring30": sum(1 for i in stocked if i["expiry_date"].date() < soon),
        "expiring90": sum(1 for i in stocked if i["expiry_date"].date() < later),
        "stockValue": round(sum(i["stock_value"] for i in items), 2),
    }


def iter_product_ids(items: Iterable[dict]) -> list[str]:
    seen: list[str] = []
    for item in items:
        pid = item.get("product_id")
        if pid and pid not in seen:
            seen.append(pid)
    return seen
