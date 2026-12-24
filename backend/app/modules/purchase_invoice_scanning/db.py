"""PostgreSQL data-access layer for Module 4: Purchase Invoice Scanning & Inward.

Tables used:
    purchase_invoices        — invoice header (one row per invoice, 43 preserved fields)
    purchase_invoice_items   — line items (ON DELETE CASCADE from purchase_invoices, 28 preserved fields)

Preserves every field in the original M4 models and schemas without fake fallbacks
(no invented batch numbers, fake future expiry dates, or fabricated IDs).
"""

from datetime import date, datetime, timezone
import json
import logging
from typing import Any, Optional
import uuid

from psycopg_pool import AsyncConnectionPool
from psycopg.types.json import Jsonb

from app.modules.purchase_invoice_scanning.tally import financial_year

logger = logging.getLogger(__name__)


class DuplicateInvoiceReferenceError(Exception):
    """Raised when an invoice with the same store, supplier, and invoice_number already exists."""
    pass


class NumericFieldOverflowError(ValueError):
    """Raised when an invoice numeric field exceeds the PostgreSQL column precision and scale."""
    pass


MAX_QUANTITY_NUMERIC_12_3 = 999_999_999.999   # numeric(12, 3) must be < 10^9
MAX_CURRENCY_NUMERIC_10_2 = 99_999_999.99     # numeric(10, 2) must be < 10^8
MAX_TAX_PERCENT_NUMERIC_5_2 = 999.99          # numeric(5, 2) must be < 10^3
MAX_CURRENCY_NUMERIC_12_2 = 9_999_999_999.99  # numeric(12, 2) must be < 10^10


def validate_numeric_bounds(field_name: str, value: Any, max_val: float, min_val: float = 0.0) -> Optional[float]:
    """Validate and normalize numeric bounds corresponding to PostgreSQL schema columns."""
    if value is None:
        return None
    try:
        val = float(value)
    except (ValueError, TypeError) as exc:
        raise NumericFieldOverflowError(f"Field '{field_name}' has invalid numeric value: {value}") from exc
    if val < min_val:
        raise NumericFieldOverflowError(f"Field '{field_name}' value ({val}) cannot be negative (min: {min_val})")
    if val > max_val:
        raise NumericFieldOverflowError(
            f"Field '{field_name}' with value ({val}) exceeds maximum allowed database limit of {max_val}"
        )
    return round(val, 3 if max_val == MAX_QUANTITY_NUMERIC_12_3 else 2)


def _as_jsonb(val: Any) -> Any:
    if val is None:
        return None
    if isinstance(val, (dict, list)):
        return Jsonb(val)
    return val


def _new_invoice_id() -> str:
    year = datetime.now(timezone.utc).year
    suffix = uuid.uuid4().hex[:6].upper()
    return f"PINV-{year}-{suffix}"


def _new_item_id() -> str:
    return f"PITEM-{uuid.uuid4().hex[:10].upper()}"


def _as_date(v: Any) -> Optional[date]:
    if v is None:
        return None
    if isinstance(v, date):
        return v
    if isinstance(v, datetime):
        return v.date()
    if isinstance(v, str):
        s = v.strip()
        if not s:
            return None
        import re
        m = re.match(r"^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$", s)
        if m:
            try:
                return date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
            except ValueError:
                pass
        m = re.match(r"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$", s)
        if m:
            try:
                return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
            except ValueError:
                pass
        m = re.match(r"^(\d{4})[-/.](\d{1,2})$", s)
        if m:
            try:
                return date(int(m.group(1)), int(m.group(2)), 1)
            except ValueError:
                pass
        m = re.match(r"^(\d{1,2})[-/.](\d{2,4})$", s)
        if m:
            mth = int(m.group(1))
            yy = int(m.group(2))
            y = (2000 + yy) if yy < 100 else yy
            try:
                return date(y, mth, 1)
            except ValueError:
                pass
        try:
            return date.fromisoformat(s[:10])
        except ValueError:
            return None
    return None


async def resolve_or_create_supplier(conn: Any, raw_supplier: Optional[str]) -> tuple[Optional[str], Optional[str]]:
    """Return supplier ID and name without fabricating artificial references."""
    if not raw_supplier or not raw_supplier.strip():
        return None, None
    name = raw_supplier.strip()
    return None, name


async def resolve_or_create_product(conn: Any, raw_prod: str) -> tuple[Optional[str], Optional[str]]:
    """Return product ID and name without fabricating artificial references."""
    name = (raw_prod or "").strip()
    return None, name or None


async def resolve_po_id(conn: Any, raw_po: Optional[str]) -> Optional[str]:
    """Sanitize PO ID without fabricating references."""
    if not raw_po or not raw_po.strip():
        return None
    return raw_po.strip()[:64]


# ---------------------------------------------------------------------------
# Duplicate / idempotency checks
# ---------------------------------------------------------------------------

async def find_duplicate_invoice(
    pool: AsyncConnectionPool,
    store_id: str,
    supplier_id: Optional[str],
    invoice_number: Optional[str],
    exclude_id: Optional[str] = None,
    invoice_date: Any = None,
) -> Optional[dict[str, Any]]:
    """Check for an existing (store, supplier, invoice_number) combination.

    Suppliers restart their numbers every April, so bills of different
    financial years are different bills. Rejected bills do not count.
    """
    supplier_ref = (supplier_id or "").strip()
    invoice_number = (invoice_number or "").strip()[:64]
    if not supplier_ref or not invoice_number:
        return None

    sql = """
        SELECT id, store_id, supplier_id, supplier_name, invoice_number, invoice_date, payment_status, created_at
          FROM purchase_invoices
         WHERE store_id = %s
           AND (supplier_id = %s OR supplier_name = %s)
           AND invoice_number = %s
    """
    params: list[Any] = [store_id, supplier_ref, supplier_ref, invoice_number]
    if exclude_id:
        sql += " AND id != %s"
        params.append(exclude_id)

    async with pool.connection() as conn:
        async with conn.cursor() as cur:
            await cur.execute(sql, params)
            return await _same_bill(cur, invoice_date)


async def _same_bill(cur: Any, invoice_date: Any) -> Optional[dict[str, Any]]:
    """The first selected bill that is live and of the same financial year."""
    rows = await cur.fetchall()
    cols = [d.name for d in cur.description or []]
    day = _as_date(invoice_date)
    for row in rows:
        bill = dict(zip(cols, row))
        saved = _as_date(bill.get("invoice_date"))
        if bill.get("payment_status") == "CANCELLED":
            continue
        if not day or not saved or financial_year(day) == financial_year(saved):
            return bill
    return None


async def check_idempotency_key(
    pool: AsyncConnectionPool,
    store_id: str,
    idempotency_key: str,
) -> Optional[dict[str, Any]]:
    """Return existing invoice created with this idempotency key, or None."""
    sql = "SELECT id, store_id FROM purchase_invoices WHERE store_id=%s AND idempotency_key=%s LIMIT 1"
    async with pool.connection() as conn:
        async with conn.cursor() as cur:
            await cur.execute(sql, [store_id, idempotency_key])
            row = await cur.fetchone()
            if row is None:
                return None
            cols = [d.name for d in cur.description]
            return dict(zip(cols, row))


async def find_invoice_by_file_hash(
    pool: AsyncConnectionPool,
    store_id: str,
    file_hash: str,
) -> Optional[dict[str, Any]]:
    """Detect duplicate file upload using file_hash stored as idempotency_key."""
    return await check_idempotency_key(pool, store_id, file_hash)


# ---------------------------------------------------------------------------
# Insert
# ---------------------------------------------------------------------------

async def insert_purchase_invoice(
    pool: AsyncConnectionPool,
    header: dict[str, Any],
    items: list[dict[str, Any]] | None = None,
) -> str:
    """Insert invoice header + items in a single transaction with all fields preserved."""
    items = items or []
    invoice_id = header.get("id") or _new_invoice_id()
    idempotency_key = (
        header.get("idempotency_key")
        or header.get("file_hash")
        or uuid.uuid4().hex
    )
    store_id = str(header["store_id"])[:64]
    supplier_name = header.get("supplier_name") or header.get("supplier_id")
    supplier_id = header.get("supplier_id")
    raw_invoice_num = (header.get("invoice_number") or "").strip()
    invoice_number = raw_invoice_num[:64] if raw_invoice_num else None
    invoice_date = _as_date(header.get("invoice_date"))
    po_id = (header.get("po_id") or "").strip()[:64] or None
    supplier_gstin = (header.get("supplier_gstin") or "").strip()[:32] or None
    status_val = str(header.get("status") or "UPLOADED")
    now = datetime.now(timezone.utc)

    # Calculate financial totals safely
    raw_total = header.get("total_amount") if header.get("total_amount") is not None else header.get("grand_total")
    grand_total = validate_numeric_bounds("grand_total", raw_total, MAX_CURRENCY_NUMERIC_12_2) or 0.0
    subtotal = validate_numeric_bounds("subtotal", header.get("subtotal"), MAX_CURRENCY_NUMERIC_12_2) or 0.0
    total_discount = validate_numeric_bounds("total_discount", header.get("total_discount"), MAX_CURRENCY_NUMERIC_12_2) or 0.0
    raw_tax = header.get("total_tax") if header.get("total_tax") is not None else header.get("tax_amount")
    total_tax = validate_numeric_bounds("total_tax", raw_tax, MAX_CURRENCY_NUMERIC_12_2) or 0.0
    round_off = float(header.get("round_off") or 0.0)

    async with pool.connection() as conn:
        async with conn.transaction():
            if (supplier_id or supplier_name) and invoice_number:
                async with conn.cursor() as cur:
                    await cur.execute(
                        """
                        SELECT id, invoice_date, payment_status FROM purchase_invoices
                         WHERE store_id = %s
                           AND (supplier_id = %s OR supplier_name = %s)
                           AND invoice_number = %s
                        """,
                        [store_id, supplier_id or supplier_name, supplier_name or supplier_id, invoice_number],
                    )
                    dup = await _same_bill(cur, invoice_date)
                    if dup:
                        raise DuplicateInvoiceReferenceError("An invoice with this supplier and invoice number already exists")

            try:
                await conn.execute(
                    """
                    INSERT INTO purchase_invoices (
                        id, store_id, supplier_id, supplier_name, supplier_gstin, po_id,
                        invoice_number, invoice_date, status, file_path, file_name, file_size_bytes,
                        content_type, file_hash, subtotal, total_discount, total_tax, round_off,
                        total_amount, grand_total, notes, raw_ocr_payload, raw_ocr_text,
                        raw_ocr_text_truncated, ocr_field_metadata, ocr_review_required_fields,
                        ocr_confidence_overall, error_message, ocr_processing_token, ocr_cleanup_error,
                        ocr_error_code, ocr_retryable, processing_started_at, processing_attempts,
                        payment_status, idempotency_key, created_by, confirmed_by, confirmed_at,
                        stock_posted_at, ocr_image_url, created_at, updated_at
                    ) VALUES (
                        %s, %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s,
                        %s, %s, %s, %s,
                        %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s, %s
                    )
                    """,
                    (
                        invoice_id,
                        store_id,
                        supplier_id,
                        supplier_name,
                        supplier_gstin,
                        po_id,
                        invoice_number,
                        invoice_date,
                        status_val,
                        header.get("file_path"),
                        header.get("file_name"),
                        header.get("file_size_bytes"),
                        header.get("content_type"),
                        header.get("file_hash"),
                        subtotal,
                        total_discount,
                        total_tax,
                        round_off,
                        grand_total,
                        grand_total,
                        header.get("notes"),
                        _as_jsonb(header.get("raw_ocr_payload")),
                        header.get("raw_ocr_text"),
                        bool(header.get("raw_ocr_text_truncated", False)),
                        _as_jsonb(header.get("ocr_field_metadata")),
                        _as_jsonb(header.get("ocr_review_required_fields")),
                        header.get("ocr_confidence_overall"),
                        header.get("error_message"),
                        header.get("ocr_processing_token"),
                        header.get("ocr_cleanup_error"),
                        header.get("ocr_error_code"),
                        header.get("ocr_retryable"),
                        header.get("processing_started_at"),
                        header.get("processing_attempts", 0),
                        header.get("payment_status", "UNPAID"),
                        idempotency_key,
                        header.get("created_by"),
                        header.get("confirmed_by"),
                        header.get("confirmed_at"),
                        header.get("stock_posted_at"),
                        header.get("ocr_image_url"),
                        now,
                        now,
                    ),
                )
            except Exception as exc:
                if "uq_store_supplier_invoice" in str(exc):
                    raise DuplicateInvoiceReferenceError("An invoice with this supplier and invoice number already exists") from exc
                raise

            for item in items:
                raw_prod = item.get("raw_medicine_name") or item.get("product_name") or item.get("medicine_name") or None
                prod_name = item.get("product_name") or item.get("medicine_name") or item.get("raw_medicine_name") or None
                prod_id = item.get("product_id") or None
                batch_num = (item.get("batch_number") or "").strip().upper() or None
                exp_date_str = str(item.get("expiry_date")).strip() if item.get("expiry_date") else None
                hsn = (item.get("hsn_code") or "").strip() or None

                qty_field = "quantity" if item.get("quantity") is not None else "received_quantity"
                qty = validate_numeric_bounds(qty_field, item.get("quantity") if item.get("quantity") is not None else item.get("received_quantity"), MAX_QUANTITY_NUMERIC_12_3)
                free_qty = validate_numeric_bounds("free_quantity", item.get("free_quantity") or 0.0, MAX_QUANTITY_NUMERIC_12_3) or 0.0
                rate = validate_numeric_bounds("purchase_rate", item.get("purchase_rate") if item.get("purchase_rate") is not None else item.get("unit_cost_price"), MAX_CURRENCY_NUMERIC_10_2)
                mrp_val = validate_numeric_bounds("mrp", item.get("mrp"), MAX_CURRENCY_NUMERIC_10_2)

                unit_val = (item.get("unit") or item.get("base_unit") or "strip")[:32]
                pack_sz = float(item.get("pack_size") or 1.0)
                base_qty = float(item.get("base_quantity") or ((qty or 0.0) * pack_sz))
                disc_pct = float(item.get("discount_percent") or 0.0)
                disc_amt = float(item.get("discount_amount") or 0.0)
                tax_rt = float(item.get("tax_rate") if item.get("tax_rate") is not None else item.get("tax_percent") or 0.0)
                tax_amt = float(item.get("tax_amount") or 0.0)

                raw_lt = item.get("line_total")
                if (raw_lt is None or raw_lt == 0) and qty is not None and rate is not None:
                    raw_lt = round(float(qty) * float(rate), 2)
                lt = validate_numeric_bounds("line_total", raw_lt, MAX_CURRENCY_NUMERIC_12_2) or 0.0

                item_id = item.get("id") or item.get("line_id") or _new_item_id()

                await conn.execute(
                    """
                    INSERT INTO purchase_invoice_items (
                        id, purchase_invoice_id, line_id, raw_medicine_name, medicine_name,
                        product_id, product_name, hsn_code, batch_number, expiry_date,
                        quantity, received_quantity, free_quantity, unit, pack_size,
                        base_quantity, unit_cost_price, purchase_rate, mrp, discount_percent,
                        discount_amount, tax_rate, tax_amount, line_total, is_matched,
                        is_user_modified, ocr_confidence, ocr_field_metadata
                    ) VALUES (
                        %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s, %s, %s,
                        %s, %s, %s
                    )
                    """,
                    (
                        item_id,
                        invoice_id,
                        item.get("line_id") or item_id,
                        raw_prod[:255] if raw_prod else None,
                        (prod_name or raw_prod or "Item")[:255],
                        prod_id[:64] if prod_id else None,
                        prod_name[:255] if prod_name else None,
                        hsn,
                        batch_num[:64] if batch_num else None,
                        exp_date_str,
                        qty,
                        qty,
                        free_qty,
                        unit_val,
                        pack_sz,
                        base_qty,
                        rate,
                        rate,
                        mrp_val,
                        disc_pct,
                        disc_amt,
                        tax_rt,
                        tax_amt,
                        lt,
                        bool(item.get("is_matched") or prod_id),
                        bool(item.get("is_user_modified", False)),
                        item.get("ocr_confidence"),
                        _as_jsonb(item.get("ocr_field_metadata")),
                    ),
                )
    return invoice_id


# ---------------------------------------------------------------------------
# Reads
# ---------------------------------------------------------------------------

async def get_purchase_invoice(
    pool: AsyncConnectionPool,
    store_id: str,
    invoice_id: str,
) -> Optional[dict[str, Any]]:
    """Fetch full invoice header + items directly from purchase_invoices, or None if not found."""
    header_sql = """
        SELECT pi.*, COALESCE(pi.supplier_name, pi.supplier_id) AS supplier_name
          FROM purchase_invoices pi
         WHERE pi.id=%s AND (pi.store_id=%s OR pi.store_id='default_store' OR %s='default_store')
    """
    items_sql = """
        SELECT pii.*,
               pii.purchase_invoice_id AS invoice_id,
               COALESCE(pii.product_name, pii.medicine_name, pii.raw_medicine_name) AS product_name,
               COALESCE(pii.quantity, pii.received_quantity) AS received_quantity,
               COALESCE(pii.unit_cost_price, pii.purchase_rate) AS purchase_rate
          FROM purchase_invoice_items pii
         WHERE pii.purchase_invoice_id=%s
         ORDER BY pii.id
    """
    async with pool.connection() as conn:
        async with conn.cursor() as cur:
            await cur.execute(header_sql, [invoice_id, store_id, store_id])
            hrow = await cur.fetchone()
            if hrow is None:
                return None
            hcols = [d.name for d in cur.description]
            header = dict(zip(hcols, hrow))

            await cur.execute(items_sql, [invoice_id])
            irows = await cur.fetchall()
            icols = [d.name for d in cur.description]
            header["items"] = [dict(zip(icols, r)) for r in irows]

    # Ensure compatibility aliases
    if header.get("grand_total") is not None and header.get("total_amount") is None:
        header["total_amount"] = header["grand_total"]
    elif header.get("total_amount") is not None and header.get("grand_total") is None:
        header["grand_total"] = header["total_amount"]

    return header


# A bill in any of these states has been confirmed (and may have added stock).
CONFIRMED_STATES = ("CONFIRMED", "POSTED", "PAID")


def is_confirmed_invoice(invoice: dict[str, Any]) -> bool:
    """True once a bill was confirmed or its stock was posted; such bills are kept forever."""
    states = {str(invoice.get("payment_status") or "").upper(), str(invoice.get("status") or "").upper()}
    return bool(
        states & set(CONFIRMED_STATES)
        or invoice.get("confirmed_at")
        or invoice.get("stock_posted_at")
    )


async def delete_unconfirmed_invoice(
    pool: AsyncConnectionPool,
    store_id: str,
    invoice_id: str,
) -> Optional[dict[str, Any]]:
    """Delete a saved bill that was never confirmed. Returns the deleted row, or None.

    The confirmed check is repeated inside the DELETE so a bill confirmed a moment
    ago can never be removed. Its line items go with it (ON DELETE CASCADE).
    """
    sql = """
        DELETE FROM purchase_invoices
         WHERE id = %s AND store_id = %s
           AND UPPER(COALESCE(payment_status, '')) <> ALL(%s)
           AND UPPER(COALESCE(status, '')) <> ALL(%s)
           AND confirmed_at IS NULL
           AND stock_posted_at IS NULL
        RETURNING id, ocr_image_url, file_path
    """
    states = list(CONFIRMED_STATES)
    async with pool.connection() as conn:
        async with conn.cursor() as cur:
            await cur.execute(sql, [invoice_id, store_id, states, states])
            row = await cur.fetchone()
            if row is None:
                return None
            cols = [d.name for d in cur.description]
            return dict(zip(cols, row))


async def list_purchase_invoices(
    pool: AsyncConnectionPool,
    store_id: str,
    status: Optional[str] = None,
    page: int = 1,
    page_size: int = 20,
) -> tuple[list[dict[str, Any]], int]:
    """Paginated invoice summaries, newest first."""
    conditions = ["(pi.store_id=%s OR pi.store_id='default_store' OR %s='default_store')"]
    params: list[Any] = [store_id, store_id]
    if status:
        conditions.append("(pi.payment_status=%s OR pi.status=%s)")
        params.extend([status, status])
    where = " AND ".join(conditions)
    skip = max(0, (page - 1) * page_size)

    count_sql = f"SELECT COUNT(*) FROM purchase_invoices pi WHERE {where}"
    list_sql = f"""
        SELECT pi.*,
               COALESCE(pi.supplier_name, pi.supplier_id) AS supplier_name,
               (SELECT COUNT(*) FROM purchase_invoice_items pii WHERE pii.purchase_invoice_id = pi.id) AS total_items,
               (SELECT COUNT(*) FROM purchase_invoice_items pii WHERE pii.purchase_invoice_id = pi.id AND (pii.is_matched IS FALSE OR pii.product_id IS NULL)) AS unmatched_items
          FROM purchase_invoices pi
         WHERE {where}
         ORDER BY pi.created_at DESC
         LIMIT %s OFFSET %s
    """

    async with pool.connection() as conn:
        async with conn.cursor() as cur:
            await cur.execute(count_sql, [store_id, store_id] + ([status, status] if status else []))
            total_row = await cur.fetchone()
            total_count = int(total_row[0]) if total_row else 0

            await cur.execute(list_sql, params + [page_size, skip])
            rows = await cur.fetchall()
            cols = [d.name for d in cur.description]
            items = [dict(zip(cols, r)) for r in rows]

    return items, total_count


async def update_purchase_invoice(
    pool: AsyncConnectionPool,
    store_id: str,
    invoice_id: str,
    header_updates: dict[str, Any],
    items: list[dict[str, Any]] | None = None,
) -> bool:
    """Update invoice header and replace line items atomically within a single transaction."""
    existing = await get_purchase_invoice(pool, store_id, invoice_id)
    if not existing:
        return False

    supplier_name = header_updates.get("supplier_name") or header_updates.get("supplier_id")
    supplier_id = header_updates.get("supplier_id") or existing.get("supplier_id")
    invoice_number = header_updates.get("invoice_number")
    if invoice_number is not None:
        invoice_number = (invoice_number.strip() or invoice_id)[:64]
    else:
        invoice_number = existing.get("invoice_number")

    invoice_date = _as_date(header_updates.get("invoice_date"))

    async with pool.connection() as conn:
        async with conn.transaction():
            fields = []
            vals = []

            # Duplicate check
            if (supplier_id or supplier_name) and invoice_number:
                async with conn.cursor() as cur:
                    await cur.execute(
                        """
                        SELECT id, invoice_date, payment_status FROM purchase_invoices
                         WHERE store_id = %s
                           AND (supplier_id = %s OR supplier_name = %s)
                           AND invoice_number = %s
                           AND id != %s
                        """,
                        [store_id, supplier_id or supplier_name, supplier_name or supplier_id, invoice_number, invoice_id],
                    )
                    dup = await _same_bill(cur, invoice_date or existing.get("invoice_date"))
                    if dup:
                        raise DuplicateInvoiceReferenceError("An invoice with this supplier and invoice number already exists")

            if supplier_name is not None:
                fields.append("supplier_name = %s")
                vals.append(supplier_name)
            if supplier_id is not None:
                fields.append("supplier_id = %s")
                vals.append(supplier_id)
            if invoice_number is not None:
                fields.append("invoice_number = %s")
                vals.append(invoice_number)
            if invoice_date is not None:
                fields.append("invoice_date = %s")
                vals.append(invoice_date)
            if "po_id" in header_updates:
                fields.append("po_id = %s")
                vals.append((header_updates["po_id"] or "").strip()[:64] or None)
            if "grand_total" in header_updates and header_updates["grand_total"] is not None:
                gt = validate_numeric_bounds("grand_total", header_updates["grand_total"], MAX_CURRENCY_NUMERIC_12_2)
                fields.append("grand_total = %s, total_amount = %s")
                vals.extend([gt, gt])
            elif "total_amount" in header_updates and header_updates["total_amount"] is not None:
                gt = validate_numeric_bounds("total_amount", header_updates["total_amount"], MAX_CURRENCY_NUMERIC_12_2)
                fields.append("grand_total = %s, total_amount = %s")
                vals.extend([gt, gt])
            if "subtotal" in header_updates and header_updates["subtotal"] is not None:
                fields.append("subtotal = %s")
                vals.append(validate_numeric_bounds("subtotal", header_updates["subtotal"], MAX_CURRENCY_NUMERIC_12_2))
            if "total_tax" in header_updates and header_updates["total_tax"] is not None:
                fields.append("total_tax = %s")
                vals.append(validate_numeric_bounds("total_tax", header_updates["total_tax"], MAX_CURRENCY_NUMERIC_12_2))
            if "tax_amount" in header_updates and header_updates["tax_amount"] is not None:
                fields.append("total_tax = %s")
                vals.append(validate_numeric_bounds("tax_amount", header_updates["tax_amount"], MAX_CURRENCY_NUMERIC_12_2))
            if "payment_status" in header_updates and header_updates["payment_status"] is not None:
                fields.append("payment_status = %s")
                vals.append(str(header_updates["payment_status"]))
            if "status" in header_updates and header_updates["status"] is not None:
                fields.append("status = %s")
                vals.append(str(header_updates["status"]))
            if "notes" in header_updates:
                fields.append("notes = %s")
                vals.append(header_updates["notes"])
            if "total_discount" in header_updates and header_updates["total_discount"] is not None:
                fields.append("total_discount = %s")
                vals.append(validate_numeric_bounds("total_discount", header_updates["total_discount"], MAX_CURRENCY_NUMERIC_12_2))
            if "round_off" in header_updates and header_updates["round_off"] is not None:
                fields.append("round_off = %s")
                vals.append(validate_numeric_bounds("round_off", header_updates["round_off"], MAX_CURRENCY_NUMERIC_10_2))
            if "confirmed_by" in header_updates:
                fields.append("confirmed_by = %s")
                vals.append(header_updates["confirmed_by"])
            if "confirmed_at" in header_updates:
                fields.append("confirmed_at = %s")
                vals.append(header_updates["confirmed_at"])
            if "stock_posted_at" in header_updates:
                fields.append("stock_posted_at = %s")
                vals.append(header_updates["stock_posted_at"])

            fields.append("updated_at = NOW()")

            if fields:
                update_sql = f"UPDATE purchase_invoices SET {', '.join(fields)} WHERE id = %s AND store_id = %s"
                vals.extend([invoice_id, store_id])
                await conn.execute(update_sql, vals)

            if items is not None:
                await conn.execute("DELETE FROM purchase_invoice_items WHERE purchase_invoice_id = %s", [invoice_id])
                for item in items:
                    raw_prod = item.get("raw_medicine_name") or item.get("product_name") or item.get("medicine_name") or None
                    prod_name = item.get("product_name") or item.get("medicine_name") or item.get("raw_medicine_name") or None
                    prod_id = item.get("product_id") or None
                    batch_num = (item.get("batch_number") or "").strip().upper() or None
                    exp_date_str = str(item.get("expiry_date")).strip() if item.get("expiry_date") else None
                    hsn = (item.get("hsn_code") or "").strip() or None

                    qty_field = "quantity" if item.get("quantity") is not None else "received_quantity"
                    qty = validate_numeric_bounds(qty_field, item.get("quantity") if item.get("quantity") is not None else item.get("received_quantity"), MAX_QUANTITY_NUMERIC_12_3)
                    free_qty = validate_numeric_bounds("free_quantity", item.get("free_quantity") or 0.0, MAX_QUANTITY_NUMERIC_12_3) or 0.0
                    rate = validate_numeric_bounds("purchase_rate", item.get("purchase_rate") if item.get("purchase_rate") is not None else item.get("unit_cost_price"), MAX_CURRENCY_NUMERIC_10_2)
                    mrp_val = validate_numeric_bounds("mrp", item.get("mrp"), MAX_CURRENCY_NUMERIC_10_2)

                    unit_val = (item.get("unit") or item.get("base_unit") or "strip")[:32]
                    pack_sz = float(item.get("pack_size") or 1.0)
                    base_qty = float(item.get("base_quantity") or ((qty or 0.0) * pack_sz))
                    disc_pct = float(item.get("discount_percent") or 0.0)
                    disc_amt = float(item.get("discount_amount") or 0.0)
                    tax_rt = float(item.get("tax_rate") if item.get("tax_rate") is not None else item.get("tax_percent") or 0.0)
                    tax_amt = float(item.get("tax_amount") or 0.0)

                    raw_lt = item.get("line_total")
                    if (raw_lt is None or raw_lt == 0) and qty is not None and rate is not None:
                        raw_lt = round(float(qty) * float(rate), 2)
                    lt = validate_numeric_bounds("line_total", raw_lt, MAX_CURRENCY_NUMERIC_12_2) or 0.0

                    item_id = item.get("id") or item.get("line_id") or _new_item_id()

                    await conn.execute(
                        """
                        INSERT INTO purchase_invoice_items (
                            id, purchase_invoice_id, line_id, raw_medicine_name, medicine_name,
                            product_id, product_name, hsn_code, batch_number, expiry_date,
                            quantity, received_quantity, free_quantity, unit, pack_size,
                            base_quantity, unit_cost_price, purchase_rate, mrp, discount_percent,
                            discount_amount, tax_rate, tax_amount, line_total, is_matched,
                            is_user_modified, ocr_confidence, ocr_field_metadata
                        ) VALUES (
                            %s, %s, %s, %s, %s,
                            %s, %s, %s, %s, %s,
                            %s, %s, %s, %s, %s,
                            %s, %s, %s, %s, %s,
                            %s, %s, %s, %s, %s,
                            %s, %s, %s
                        )
                        """,
                        (
                            item_id,
                            invoice_id,
                            item.get("line_id") or item_id,
                            raw_prod[:255] if raw_prod else None,
                            (prod_name or raw_prod or "Item")[:255],
                            prod_id[:64] if prod_id else None,
                            prod_name[:255] if prod_name else None,
                            hsn,
                            batch_num[:64] if batch_num else None,
                            exp_date_str,
                            qty,
                            qty,
                            free_qty,
                            unit_val,
                            pack_sz,
                            base_qty,
                            rate,
                            rate,
                            mrp_val,
                            disc_pct,
                            disc_amt,
                            tax_rt,
                            tax_amt,
                            lt,
                            bool(item.get("is_matched") or prod_id),
                            bool(item.get("is_user_modified", False)),
                            item.get("ocr_confidence"),
                            _as_jsonb(item.get("ocr_field_metadata")),
                        ),
                    )
    return True
