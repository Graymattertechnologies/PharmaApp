"""Saved bill checks, their history, supplier habits and the shop's limits."""

from __future__ import annotations

import re
from typing import Any, Optional

from psycopg.types.json import Jsonb

from app.modules.purchase_invoice_scanning.bill_form import BillForm, CheckSettings
from app.modules.purchase_invoice_scanning.tally import financial_year

TABLES_SQL = """
CREATE TABLE IF NOT EXISTS purchase_bill_checks (
    invoice_id  VARCHAR(64) PRIMARY KEY REFERENCES purchase_invoices(id) ON DELETE CASCADE,
    store_id    VARCHAR(64) NOT NULL,
    status      VARCHAR(16) NOT NULL DEFAULT 'NEEDS_REVIEW',
    scan        JSONB,
    form        JSONB NOT NULL,
    result      JSONB,
    accepted    JSONB NOT NULL DEFAULT '[]',
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- No link to the bill: the history outlives a deleted draft.
CREATE TABLE IF NOT EXISTS purchase_bill_events (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    store_id    VARCHAR(64) NOT NULL,
    invoice_id  VARCHAR(64) NOT NULL,
    at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actor       VARCHAR(128) NOT NULL,
    action      VARCHAR(32) NOT NULL,
    detail      JSONB NOT NULL DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS idx_bill_events ON purchase_bill_events(store_id, invoice_id, id);
CREATE TABLE IF NOT EXISTS supplier_bill_profiles (
    store_id     VARCHAR(64) NOT NULL,
    supplier_key VARCHAR(255) NOT NULL,
    profile      JSONB NOT NULL,
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (store_id, supplier_key)
);
CREATE TABLE IF NOT EXISTS bill_check_settings (
    store_id    VARCHAR(64) PRIMARY KEY,
    settings    JSONB NOT NULL,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- Suppliers restart their numbers every April, and a rejected bill may come
-- back corrected under the same number.
ALTER TABLE purchase_invoices DROP CONSTRAINT IF EXISTS uq_store_supplier_invoice;
CREATE UNIQUE INDEX IF NOT EXISTS uq_store_supplier_invoice ON purchase_invoices (
    store_id, supplier_id, invoice_number,
    (COALESCE(EXTRACT(YEAR FROM invoice_date - INTERVAL '3 months'), 0))
) WHERE payment_status <> 'CANCELLED';
"""


async def ensure_bill_tables(pool: Any) -> None:
    async with pool.connection() as conn:
        # Several server processes may start together.
        await conn.execute("SELECT pg_advisory_xact_lock(726354)")
        if (await (await conn.execute("SELECT to_regclass('purchase_invoices')")).fetchone())[0] is None:
            return
        await conn.execute(TABLES_SQL)


async def _one(pool: Any, sql: str, params: list[Any]) -> Optional[tuple]:
    async with pool.connection() as conn:
        return await (await conn.execute(sql, params)).fetchone()


# --- Settings and supplier habits ---------------------------------------------


async def load_settings(pool: Any, store_id: str) -> CheckSettings:
    row = await _one(pool, "SELECT settings FROM bill_check_settings WHERE store_id = %s", [store_id])
    return CheckSettings.model_validate(row[0]) if row else CheckSettings()


async def save_settings(pool: Any, store_id: str, settings: CheckSettings, actor: str) -> None:
    before = await load_settings(pool, store_id)
    async with pool.connection() as conn:
        await conn.execute(
            """INSERT INTO bill_check_settings (store_id, settings) VALUES (%s, %s)
               ON CONFLICT (store_id) DO UPDATE SET settings = EXCLUDED.settings, updated_at = NOW()""",
            [store_id, Jsonb(settings.model_dump())],
        )
        await add_events(
            conn, store_id, "SETTINGS", actor,
            [("SETTINGS_CHANGED", {"from": before.model_dump(), "to": settings.model_dump()})],
        )


def supplier_keys(gstin: Optional[str], name: Optional[str]) -> list[str]:
    """How a supplier is recognised: by GSTIN, else by name."""
    keys = [f"gstin:{gstin.strip().upper()}"] if gstin and gstin.strip() else []
    clean = re.sub(r"[^a-z0-9]+", " ", (name or "").lower()).strip()
    return keys + ([f"name:{clean}"[:255]] if clean else [])


async def load_profile(pool: Any, store_id: str, gstin: Optional[str], name: Optional[str]) -> dict[str, Any]:
    for key in supplier_keys(gstin, name)[:1]:
        row = await _one(
            pool, "SELECT profile FROM supplier_bill_profiles WHERE store_id = %s AND supplier_key = %s", [store_id, key]
        )
        if row:
            return row[0]
    return {}


async def save_profile(conn: Any, store_id: str, form: BillForm, learned: dict[str, Any]) -> None:
    learned = {key: value for key, value in learned.items() if value}
    keys = supplier_keys(form.supplier_gstin, form.supplier_name)
    if learned and keys:
        await conn.execute(
            """INSERT INTO supplier_bill_profiles (store_id, supplier_key, profile) VALUES (%s, %s, %s)
               ON CONFLICT (store_id, supplier_key)
               DO UPDATE SET profile = supplier_bill_profiles.profile || EXCLUDED.profile, updated_at = NOW()""",
            [store_id, keys[0], Jsonb(learned)],
        )


# --- Facts the check needs from earlier bills ----------------------------------


async def find_duplicate_bill(pool: Any, store_id: str, form: BillForm, exclude_id: str) -> Optional[dict[str, Any]]:
    """The saved bill with this supplier, number and financial year."""
    number = re.sub(r"[^A-Z0-9]", "", (form.invoice_number or "").upper())
    if not number:
        return None
    async with pool.connection() as conn:
        cursor = await conn.execute(
            """SELECT id, supplier_gstin, COALESCE(supplier_name, supplier_id), invoice_date, payment_status
                 FROM purchase_invoices
                WHERE store_id = %s AND id <> %s AND payment_status <> 'CANCELLED'
                  AND REGEXP_REPLACE(UPPER(invoice_number), '[^A-Z0-9]', '', 'g') = %s
                ORDER BY created_at""",
            [store_id, exclude_id, number],
        )
        rows = await cursor.fetchall()
    for bill_id, gstin, name, day, status in rows:
        if gstin and form.supplier_gstin:
            same = gstin.strip().upper() == form.supplier_gstin
        else:
            same = supplier_keys(None, name) == supplier_keys(None, form.supplier_name)
        same_year = not day or not form.invoice_date or financial_year(day) == financial_year(form.invoice_date)
        if same and same_year:
            return {"id": bill_id, "status": status}
    return None


async def last_mrps(pool: Any, store_id: str, form: BillForm, exclude_id: str) -> dict[str, Any]:
    """MRP of each item on the last confirmed bill that had it."""
    names = {
        item.line_id: [n.lower() for n in (item.product_name, item.bill_text) if n] for item in form.items
    }
    wanted = sorted({name for group in names.values() for name in group})
    if not wanted:
        return {}
    async with pool.connection() as conn:
        cursor = await conn.execute(
            """SELECT LOWER(pii.product_name), LOWER(pii.raw_medicine_name), pii.mrp
                 FROM purchase_invoice_items pii
                 JOIN purchase_invoices pi ON pi.id = pii.purchase_invoice_id
                WHERE pi.store_id = %s AND pi.id <> %s AND pi.payment_status = 'CONFIRMED' AND pii.mrp > 0
                  AND (LOWER(pii.product_name) = ANY(%s) OR LOWER(pii.raw_medicine_name) = ANY(%s))
                ORDER BY pi.invoice_date DESC NULLS LAST, pi.created_at DESC""",
            [store_id, exclude_id, wanted, wanted],
        )
        rows = await cursor.fetchall()
    found: dict[str, Any] = {}
    for line_id, group in names.items():
        for product, raw, mrp in rows:
            if product in group or raw in group:
                found[line_id] = mrp
                break
    return found


# --- The check itself and its history -------------------------------------------


async def load_check(pool: Any, store_id: str, invoice_id: str) -> Optional[dict[str, Any]]:
    row = await _one(
        pool,
        "SELECT status, scan, form, result, accepted FROM purchase_bill_checks WHERE invoice_id = %s AND store_id = %s",
        [invoice_id, store_id],
    )
    return dict(zip(("status", "scan", "form", "result", "accepted"), row)) if row else None


async def add_events(
    conn: Any, store_id: str, invoice_id: str, actor: str, events: list[tuple[str, dict[str, Any]]]
) -> None:
    for action, detail in events:
        await conn.execute(
            "INSERT INTO purchase_bill_events (store_id, invoice_id, actor, action, detail) VALUES (%s, %s, %s, %s, %s)",
            [store_id, invoice_id, actor[:128], action, Jsonb(detail)],
        )


async def load_events(pool: Any, store_id: str, invoice_id: str) -> list[dict[str, Any]]:
    async with pool.connection() as conn:
        cursor = await conn.execute(
            """SELECT at, actor, action, detail FROM purchase_bill_events
                WHERE store_id = %s AND invoice_id = %s ORDER BY id""",
            [store_id, invoice_id],
        )
        return [dict(zip(("at", "actor", "action", "detail"), row)) for row in await cursor.fetchall()]


def changes(before: dict[str, Any], after: dict[str, Any]) -> list[tuple[str, dict[str, Any]]]:
    """One history entry for every value staff changed between two forms."""
    events: list[tuple[str, dict[str, Any]]] = []

    def compare(old: dict[str, Any], new: dict[str, Any], item: Optional[str]) -> None:
        for field in new:
            if field in ("items", "printed", "line_id") or old.get(field) == new[field]:
                continue
            action = "COUNTED" if field == "count" else "CHANGED"
            events.append((action, {"item": item, "field": field, "from": old.get(field), "to": new[field]}))

    compare(before, after, None)
    compare(before.get("printed") or {}, after.get("printed") or {}, None)
    old_items = {item["line_id"]: item for item in before.get("items") or []}
    for item in after.get("items") or []:
        old = old_items.pop(item["line_id"], None)
        name = item.get("product_name") or item.get("bill_text")
        if old is None:
            events.append(("ITEM_ADDED", {"item": name, "to": item}))
        else:
            compare(old, item, name)
    for item in old_items.values():
        events.append(("ITEM_REMOVED", {"item": item.get("product_name") or item.get("bill_text"), "from": item}))
    return events


class BillClosedError(RuntimeError):
    """The bill was approved by someone else in the meantime."""


async def save_check(
    pool: Any,
    store_id: str,
    invoice_id: str,
    *,
    header: dict[str, Any],
    items: list[dict[str, Any]],
    status: str,
    scan: Optional[dict[str, Any]],
    form: BillForm,
    result: dict[str, Any],
    accepted: list[dict[str, Any]],
    actor: str,
    events: list[tuple[str, dict[str, Any]]],
) -> None:
    """Save the bill, its check and its history together, or nothing at all."""
    async with pool.connection() as conn:
        async with conn.transaction():
            columns = list(header)
            saved = await conn.execute(
                f"""INSERT INTO purchase_invoices (id, store_id, {', '.join(columns)})
                    VALUES (%s, %s, {', '.join(['%s'] * len(columns))})
                    ON CONFLICT (id) DO UPDATE SET {', '.join(f'{c} = EXCLUDED.{c}' for c in columns)}
                    WHERE purchase_invoices.store_id = EXCLUDED.store_id AND purchase_invoices.stock_posted_at IS NULL""",
                [invoice_id, store_id, *header.values()],
            )
            if not saved.rowcount:
                raise BillClosedError(invoice_id)
            await conn.execute("DELETE FROM purchase_invoice_items WHERE purchase_invoice_id = %s", [invoice_id])
            for item in items:
                names = list(item)
                await conn.execute(
                    f"""INSERT INTO purchase_invoice_items (purchase_invoice_id, {', '.join(names)})
                        VALUES (%s, {', '.join(['%s'] * len(names))})""",
                    [invoice_id, *item.values()],
                )
            await conn.execute(
                """INSERT INTO purchase_bill_checks (invoice_id, store_id, status, scan, form, result, accepted)
                   VALUES (%s, %s, %s, %s, %s, %s, %s)
                   ON CONFLICT (invoice_id) DO UPDATE
                   SET status = EXCLUDED.status, scan = EXCLUDED.scan, form = EXCLUDED.form,
                       result = EXCLUDED.result, accepted = EXCLUDED.accepted, updated_at = NOW()""",
                [
                    invoice_id, store_id, status, Jsonb(scan) if scan else None,
                    Jsonb(form.model_dump(mode="json")), Jsonb(result), Jsonb(accepted),
                ],
            )
            await add_events(conn, store_id, invoice_id, actor, events)


async def finish_check(
    pool: Any, store_id: str, invoice_id: str, *, form: BillForm, learned: dict[str, Any], actor: str, detail: dict[str, Any]
) -> None:
    """Mark the bill as purchased with its stock added."""
    async with pool.connection() as conn:
        async with conn.transaction():
            await conn.execute(
                """UPDATE purchase_invoices
                      SET payment_status = 'CONFIRMED', status = 'CONFIRMED', confirmed_by = %s,
                          confirmed_at = COALESCE(confirmed_at, NOW()), stock_posted_at = NOW()
                    WHERE id = %s AND store_id = %s""",
                [actor[:64], invoice_id, store_id],
            )
            await conn.execute(
                "UPDATE purchase_bill_checks SET status = 'APPROVED', updated_at = NOW() WHERE invoice_id = %s", [invoice_id]
            )
            await save_profile(conn, store_id, form, learned)
            await add_events(conn, store_id, invoice_id, actor, [("STOCK_ADDED", detail)])

