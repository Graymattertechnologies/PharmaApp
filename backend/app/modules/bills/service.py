import html
import uuid
from datetime import datetime, time, timedelta, timezone
from typing import Any
from zoneinfo import ZoneInfo

from app.core.errors import ApiError
from app.db.postgres import get_pg_connection
from app.modules.audit import service as audit
from app.modules.notifications import service as notifications
from app.modules.stock import core as stock
from app.modules.udhaar_credit_payments import bill_sync

MODE_LABELS = {
    "CASH": "Cash",
    "UPI": "UPI",
    "ONLINE": "UPI",
    "CARD": "Card",
    "BANK": "Bank transfer",
    "OTHER": "Other",
}


def normalize_payment_mode(value: Any) -> str:
    """Keep one canonical mode while accepting the old ``ONLINE`` value."""
    mode = str(value or "CASH").strip().upper()
    if mode not in MODE_LABELS:
        raise ApiError(400, "INVALID_PAYMENT_MODE", "Choose a valid payment mode")
    return "UPI" if mode == "ONLINE" else mode


def bill_status(total: float, paid: float) -> tuple[str, float]:
    """Return (status, due) from the bill total and its successful payments."""
    total = round(float(total), 2)
    paid = round(max(0.0, min(float(paid), total)), 2)
    due = round(max(0.0, total - paid), 2)
    if due <= 0:
        return "PAID", 0.0
    return ("PARTIAL" if paid > 0 else "CREDIT"), due


async def _resolve_customer(
    db: Any,
    store_id: str,
    actor_id: str,
    payload: dict[str, Any],
) -> dict[str, Any] | None:
    pool = await get_pg_connection(db)
    customer_id = payload.get("customerId")
    if customer_id:
        row = await pool.fetchrow(
            "SELECT * FROM customers WHERE id = $1 AND store_id = $2", customer_id, store_id
        )
        return dict(row) if row else None

    name = (payload.get("customerName") or "").strip()
    phone = (payload.get("customerPhone") or "").strip() or None
    if not name:
        return None

    if phone:
        row = await pool.fetchrow(
            "SELECT * FROM customers WHERE store_id = $1 AND phone = $2", store_id, phone
        )
        if row:
            if name and str(row["name"]) != name:
                await pool.execute(
                    "UPDATE customers SET name = $1, updated_at = $2 WHERE id = $3",
                    name,
                    datetime.now(timezone.utc),
                    row["id"],
                )
                row = await pool.fetchrow("SELECT * FROM customers WHERE id = $1", row["id"])
            return dict(row)
    else:
        row = await pool.fetchrow(
            "SELECT * FROM customers WHERE store_id = $1 AND name = $2 AND phone IS NULL",
            store_id,
            name,
        )
        if row:
            return dict(row)

    now = datetime.now(timezone.utc)
    new_id = str(uuid.uuid4())
    await pool.execute(
        """INSERT INTO customers
           (id, store_id, name, phone, balance, created_by, created_at, updated_at)
           VALUES ($1, $2, $3, $4, 0, $5, $6, $6)""",
        new_id,
        store_id,
        name,
        phone,
        actor_id or None,
        now,
    )
    return {
        "id": new_id,
        "store_id": store_id,
        "name": name,
        "phone": phone,
        "balance": 0.0,
    }


def _batch_can_cover(item: dict[str, Any], quantity: int) -> bool:
    """True when this batch alone can be sold for the line: not expired, enough left."""
    expiry = item.get("expiry_date")
    if expiry is not None:
        expiry_day = expiry.date() if isinstance(expiry, datetime) else expiry
        if expiry_day < stock._today():
            return False
    return int(item.get("quantity") or 0) >= quantity


async def _refuse_expired_typed_batch(pool: Any, store_id: str, medicine_name: str, batch_number: str) -> None:
    """A line typed by hand has no stock item, but its batch may still be one of
    the shop's own. Never bill it when that batch has expired."""
    expired = await pool.fetchval(
        """SELECT bool_and(b.expiry_date < $4)
             FROM batches b
             LEFT JOIN stock_products p ON p.store_id = b.store_id AND p.product_id = b.product_id
            WHERE b.store_id = $1 AND upper(b.batch_number) = upper($2)
              AND lower(COALESCE(p.name, b.product_id)) = lower($3)""",
        store_id,
        batch_number,
        medicine_name,
        stock._today(),
    )
    if expired:
        raise ApiError(400, "BATCH_EXPIRED", f"Batch {batch_number} of {medicine_name} has expired")


async def _plan_stock(
    pool: Any, store_id: str, lines: list[tuple[dict[str, Any], dict[str, Any], int]]
) -> list[tuple[str, str, int]]:
    """Decide what leaves stock for the bill's lines: (bill line, batch, quantity).

    Lines are added up per medicine first. Two lines for the same batch must
    both be deducted, and together they may need more than that batch holds.
    """
    by_product: dict[str, list[tuple[dict[str, Any], dict[str, Any], int]]] = {}
    for line in lines:
        by_product.setdefault(str(line[1]["product_id"]), []).append(line)

    deductions: list[tuple[str, str, int]] = []
    for product_id, product_lines in by_product.items():
        batches: dict[str, tuple[dict[str, Any], int]] = {}
        for _, row, quantity in product_lines:
            batch_id = str(row["id"])
            batches[batch_id] = (row, batches.get(batch_id, (row, 0))[1] + quantity)
        if all(_batch_can_cover(row, quantity) for row, quantity in batches.values()):
            deductions += [("BATCH", batch_id, quantity) for batch_id, (_, quantity) in batches.items()]
            continue
        # A chosen batch has expired or is short. Never sell expired stock:
        # take the medicine from its good batches instead, earliest expiry
        # first. Fails with "Only N left" if the good stock is not enough.
        total = sum(quantity for _, _, quantity in product_lines)
        async with pool.acquire() as conn:
            plan = [[b["batch_number"], take] for b, take in await stock.plan_fefo(conn, store_id, product_id, total)]
        deductions.append(("PRODUCT", product_id, total))
        for item, _, quantity in product_lines:
            used: list[str] = []
            needed = float(quantity)
            while needed > 0 and plan:
                take = min(needed, plan[0][1])
                used.append(plan[0][0])
                needed -= take
                plan[0][1] -= take
                if plan[0][1] <= 0:
                    plan.pop(0)
            item["batchNumber"] = ", ".join(used)
    return deductions


async def create_bill(
    db: Any,
    store_id: str,
    actor_id: str,
    payload: dict[str, Any],
    *,
    idempotency_key: str | None = None,
) -> dict[str, Any]:
    # A bill saved offline is sent again until the app sees a reply. The same
    # key always maps to the same bill id, so a resend returns the existing
    # bill instead of creating (and deducting stock for) a second one.
    if idempotency_key:
        replay_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"bill:{store_id}:{idempotency_key}"))
        pool = await get_pg_connection(db)
        existing = await pool.fetchrow(
            "SELECT * FROM bills WHERE id = $1 AND store_id = $2", replay_id, store_id
        )
        if existing:
            return dict(existing)
    customer = await _resolve_customer(db, store_id, actor_id, payload)
    now = datetime.now(timezone.utc)
    pool = await get_pg_connection(db)

    items: list[dict[str, Any]] = []
    subtotal = 0.0
    stock_lines: list[tuple[dict[str, Any], dict[str, Any], int]] = []
    touched_batches: list[str] = []

    for raw in payload["items"]:
        inventory_id = raw.get("inventoryItemId")
        item_row: Any = None
        if inventory_id:
            # Lines point at a batch in the shop's single stock list.
            async with pool.acquire() as conn:
                try:
                    item_row = await stock.get_item(conn, store_id, inventory_id)
                except ApiError:
                    item_row = None
            if not item_row or item_row["archived"]:
                raise ApiError(400, "INVENTORY_ITEM_NOT_FOUND", "Medicine not found in inventory")

        medicine_name = (raw.get("medicineName") or (item_row["medicine_name"] if item_row else "") or "").strip()
        if not medicine_name:
            raise ApiError(400, "VALIDATION_ERROR", "Each bill line needs a medicine name")

        unit_price = float(raw.get("unitPrice") or 0) or float(
            (item_row["selling_price"] if item_row else 0) or 0
        )
        quantity = int(raw["quantity"])
        line_total = round(unit_price * quantity, 2)
        subtotal = round(subtotal + line_total, 2)
        batch_number = (raw.get("batchNumber") or (item_row["batch_number"] if item_row else "") or "").strip()
        if not item_row and batch_number:
            await _refuse_expired_typed_batch(pool, store_id, medicine_name, batch_number)
        items.append(
            {
                "inventoryItemId": str(item_row["id"]) if item_row else inventory_id,
                "medicineName": medicine_name,
                "batchNumber": batch_number,
                "quantity": quantity,
                "unitPrice": unit_price,
                "lineTotal": line_total,
            }
        )
        if item_row:
            stock_lines.append((items[-1], item_row, quantity))

    if not items:
        raise ApiError(400, "VALIDATION_ERROR", "A bill needs at least one line")
    stock_deductions = await _plan_stock(pool, store_id, stock_lines)

    discount = round(float(payload.get("discount") or 0), 2)
    tax_percent = float(payload.get("taxPercent") or 0)
    tax = round(subtotal * tax_percent / 100, 2)
    total = round(max(0.0, subtotal - discount + tax), 2)

    requested_status = payload.get("paymentStatus") or "PAID"
    paid = total if requested_status == "PAID" else float(payload.get("paidAmount") or 0)
    paid = min(round(paid, 2), total)
    status, due = bill_status(total, paid)
    payment_mode = normalize_payment_mode(payload.get("paymentMethod"))

    bill_id = (
        str(uuid.uuid5(uuid.NAMESPACE_URL, f"bill:{store_id}:{idempotency_key}"))
        if idempotency_key
        else str(uuid.uuid4())
    )
    invoice_number = f"INV-{now:%Y%m%d}-{bill_id[:6].upper()}"
    customer_name = (customer or {}).get("name") or (payload.get("customerName") or "Walk-in customer")
    first_batch = items[0].get("batchNumber", "") if items else ""

    async with pool.acquire() as conn:
        async with conn.transaction():
            # Stock leaves the shop's single stock list in the same transaction
            # as the bill, so a failed sale never changes stock.
            for kind, ref_id, quantity in stock_deductions:
                issue = stock.issue_from_batch if kind == "BATCH" else stock.issue_fefo
                issued = await issue(
                    conn,
                    store_id,
                    ref_id,
                    quantity,
                    movement_type=stock.SALES_OUT,
                    source={"type": "BILL", "billId": bill_id, "invoiceNumber": invoice_number},
                    idempotency_key=f"BILL-{bill_id}-{ref_id}",
                    actor=actor_id,
                    notes=f"Sold on {invoice_number}",
                )
                for batch in issued if isinstance(issued, list) else [issued]:
                    if batch["id"] not in touched_batches:
                        touched_batches.append(batch["id"])

            await conn.execute(
                """INSERT INTO bills
                   (id, store_id, invoice_number, customer_id, customer_name, customer_phone,
                    items, subtotal, discount, tax_percent, tax, total, paid_amount, due_amount,
                    payment_status, payment_method, notes, batch_number, created_by,
                    created_at, updated_at)
                   VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb, $8, $9, $10, $11, $12,
                           $13, $14, $15, $16, $17, $18, $19, $20, $20)""",
                bill_id,
                store_id,
                invoice_number,
                str(customer["id"]) if customer else None,
                customer_name,
                (customer or {}).get("phone") or payload.get("customerPhone"),
                items,
                subtotal,
                discount,
                tax_percent,
                tax,
                total,
                paid,
                due,
                status,
                payment_mode,
                payload.get("notes"),
                first_batch,
                actor_id or None,
                now,
            )

            if paid > 0:
                # The money taken at the counter is the bill's first payment,
                # so later part payments and reversals recalculate from the
                # same ledger.
                await conn.execute(
                    """INSERT INTO customer_payments
                       (id, store_id, customer_id, bill_id, amount, mode, status,
                        note, created_by, created_at)
                       VALUES ($1, $2, $3, $4, $5, $6, 'SUCCESS', $7, $8, $9)""",
                    str(uuid.uuid4()),
                    store_id,
                    str(customer["id"]) if customer else None,
                    bill_id,
                    paid,
                    payment_mode,
                    f"Paid at billing ({invoice_number})",
                    actor_id or None,
                    now,
                )

            if customer and due > 0:
                await conn.execute(
                    "UPDATE customers SET balance = balance + $1, updated_at = $2 WHERE id = $3",
                    due,
                    now,
                    str(customer["id"]),
                )

            if due > 0:
                # Udhaar on a bill goes into the Udhaar book too, in this same
                # transaction, so the book always shows what the bill left unpaid.
                await bill_sync.record_bill_credit(
                    conn,
                    store_id,
                    {
                        "id": bill_id,
                        "invoice_number": invoice_number,
                        "customer_name": customer_name,
                        "customer_phone": (customer or {}).get("phone") or payload.get("customerPhone"),
                        "due_amount": due,
                        "created_at": now,
                    },
                    actor_id,
                )

    document = {
        "id": bill_id,
        "store_id": store_id,
        "invoice_number": invoice_number,
        "customer_id": str(customer["id"]) if customer else None,
        "customer_name": customer_name,
        "customer_phone": (customer or {}).get("phone") or payload.get("customerPhone"),
        "items": items,
        "subtotal": subtotal,
        "discount": discount,
        "tax_percent": tax_percent,
        "tax": tax,
        "total": total,
        "paid_amount": paid,
        "due_amount": due,
        "payment_status": status,
        "payment_method": payment_mode,
        "notes": payload.get("notes"),
        "batch_number": first_batch,
        "created_by": actor_id,
        "created_at": now,
        "updated_at": now,
    }

    await notifications.notify(
        db,
        user_id=actor_id,
        store_id=store_id,
        title="Bill created",
        message=f"{invoice_number} · ₹{total:.2f} · {customer_name}",
        type_="BILL",
    )
    if customer and due > 0:
        await notifications.notify(
            db,
            user_id=actor_id,
            store_id=store_id,
            title="Udhaar updated",
            message=f"₹{due:.2f} added to {customer_name}'s credit balance.",
            type_="UDHAAR",
        )

    for item_id in touched_batches:
        async with pool.acquire() as conn:
            try:
                item_doc = await stock.get_item(conn, store_id, item_id)
            except ApiError:
                item_doc = None
        if item_doc and int(item_doc["quantity"] or 0) <= int(item_doc["reorder_level"] or 0):
            await notifications.notify(
                db,
                user_id=actor_id,
                store_id=store_id,
                title="Low stock alert",
                message=(
                    f"{item_doc['medicine_name']} is running low "
                    f"({item_doc['quantity']} left, reorder at {item_doc['reorder_level']})."
                ),
                type_="INVENTORY",
            )

    await audit.record(
        db,
        actor_user_id=actor_id,
        actor_role="SHOP_OWNER",
        store_id=store_id,
        action="owner.bill.create",
        target_type="bill",
        target_id=bill_id,
        result="SUCCESS",
    )
    return document


def _bill_filters(
    store_id: str,
    customer_id: str | None,
    date: str | None,
    status: str | None,
    search: str | None,
) -> tuple[str, list[Any]]:
    where = "store_id = $1"
    args: list[Any] = [store_id]
    if customer_id:
        args.append(customer_id)
        where += f" AND customer_id::text = ${len(args)}"
    if date:
        start, end = _day_range(date)
        args.extend([start, end])
        where += f" AND created_at >= ${len(args) - 1} AND created_at < ${len(args)}"
    if status:
        statuses = [part.strip().upper() for part in status.split(",") if part.strip()]
        if statuses:
            args.append(statuses)
            where += f" AND payment_status = ANY(${len(args)}::text[])"
    if search and search.strip():
        args.append(f"%{search.strip().lower()}%")
        where += (
            f" AND (lower(invoice_number) LIKE ${len(args)}"
            f" OR lower(coalesce(customer_name, '')) LIKE ${len(args)}"
            f" OR coalesce(customer_phone, '') LIKE ${len(args)})"
        )
    return where, args


async def list_bills(
    db: Any,
    store_id: str,
    *,
    customer_id: str | None = None,
    date: str | None = None,
    status: str | None = None,
    search: str | None = None,
    limit: int = 100,
    offset: int = 0,
) -> list[dict[str, Any]]:
    pool = await get_pg_connection(db)
    where, args = _bill_filters(store_id, customer_id, date, status, search)
    args.extend([limit, max(0, offset)])
    rows = await pool.fetch(
        f"SELECT * FROM bills WHERE {where} ORDER BY created_at DESC"
        f" LIMIT ${len(args) - 1} OFFSET ${len(args)}",
        *args,
    )
    return [dict(row) for row in rows]


async def bill_totals(
    db: Any,
    store_id: str,
    *,
    customer_id: str | None = None,
    date: str | None = None,
    status: str | None = None,
    search: str | None = None,
) -> dict[str, Any]:
    """Count and money totals for the same filters as ``list_bills``."""
    pool = await get_pg_connection(db)
    where, args = _bill_filters(store_id, customer_id, date, status, search)
    row = await pool.fetchrow(
        f"""SELECT COUNT(*) AS count,
                   COALESCE(SUM(total), 0) AS sales,
                   COALESCE(SUM(paid_amount), 0) AS collected,
                   COALESCE(SUM(due_amount), 0) AS due
              FROM bills WHERE {where}""",
        *args,
    )
    return {
        "count": int(row["count"]),
        "sales": round(float(row["sales"]), 2),
        "collected": round(float(row["collected"]), 2),
        "due": round(float(row["due"]), 2),
    }


async def find_bill(db: Any, store_id: str, bill_id: str) -> dict[str, Any]:
    pool = await get_pg_connection(db)
    try:
        row = await pool.fetchrow(
            "SELECT * FROM bills WHERE id = $1 AND store_id = $2", bill_id, store_id
        )
    except (ValueError, TypeError):
        row = None
    if not row:
        raise ApiError(404, "BILL_NOT_FOUND", "Bill not found")
    document = dict(row)
    payments = await pool.fetch(
        """SELECT * FROM customer_payments
            WHERE store_id = $1 AND bill_id = $2
            ORDER BY created_at DESC""",
        store_id,
        bill_id,
    )
    document["payments"] = [dict(payment) for payment in payments]
    return document


async def _refresh_bill_totals(conn: Any, store_id: str, bill_id: str) -> dict[str, Any]:
    """Recompute paid/due/status from successful ledger rows only."""
    bill = await conn.fetchrow(
        "SELECT total, customer_id FROM bills WHERE id = $1 AND store_id = $2",
        bill_id,
        store_id,
    )
    if not bill:
        raise ApiError(404, "BILL_NOT_FOUND", "Bill not found")
    paid_row = await conn.fetchrow(
        """SELECT COALESCE(SUM(amount), 0) AS paid FROM customer_payments
            WHERE store_id = $1 AND bill_id = $2 AND status = 'SUCCESS'""",
        store_id,
        bill_id,
    )
    status, due = bill_status(float(bill["total"]), float(paid_row["paid"] or 0))
    paid = round(float(bill["total"]) - due, 2)
    await conn.execute(
        """UPDATE bills
              SET paid_amount = $1, due_amount = $2, payment_status = $3, updated_at = $4
            WHERE id = $5 AND store_id = $6""",
        paid,
        due,
        status,
        datetime.now(timezone.utc),
        bill_id,
        store_id,
    )
    if bill["customer_id"]:
        # The customer's udhaar balance is the sum of what their bills still owe.
        await conn.execute(
            """UPDATE customers
                  SET balance = COALESCE((SELECT SUM(due_amount) FROM bills
                                           WHERE customer_id = $1 AND store_id = $2), 0),
                      updated_at = NOW()
                WHERE id = $1""",
            bill["customer_id"],
            store_id,
        )
    return {"paid": paid, "due": due, "status": status}


async def list_bill_payments(db: Any, store_id: str, bill_id: str) -> list[dict[str, Any]]:
    bill = await find_bill(db, store_id, bill_id)
    return bill["payments"]


async def record_payment(
    db: Any,
    store_id: str,
    bill_id: str,
    actor_id: str,
    payload: dict[str, Any],
) -> dict[str, Any]:
    """Collect a full or part payment against one bill.

    The bill is locked, the amount is checked against what is still due, and
    paid/due are recalculated from the ledger in the same transaction.
    ``idempotencyKey`` makes a retried request return the first payment
    instead of collecting twice.
    """
    amount = round(float(payload.get("amount") or 0), 2)
    if amount <= 0:
        raise ApiError(400, "INVALID_AMOUNT", "Enter an amount greater than zero")
    mode = normalize_payment_mode(payload.get("mode"))
    reference = str(payload.get("reference") or "").strip() or None
    note = str(payload.get("note") or "").strip() or None
    request_key = str(payload.get("idempotencyKey") or "").strip() or None
    now = datetime.now(timezone.utc)
    pool = await get_pg_connection(db)

    if request_key:
        existing = await pool.fetchrow(
            "SELECT * FROM customer_payments WHERE store_id = $1 AND idempotency_key = $2",
            store_id,
            request_key,
        )
        if existing:
            return {
                "bill": await find_bill(db, store_id, bill_id),
                "payment": dict(existing),
                "duplicate": True,
            }

    await find_bill(db, store_id, bill_id)
    payment_id = str(uuid.uuid4())
    async with pool.acquire() as conn:
        async with conn.transaction():
            bill = await conn.fetchrow(
                "SELECT * FROM bills WHERE id = $1 AND store_id = $2 FOR UPDATE",
                bill_id,
                store_id,
            )
            if not bill:
                raise ApiError(404, "BILL_NOT_FOUND", "Bill not found")
            due = round(float(bill["due_amount"] or 0), 2)
            if due <= 0:
                raise ApiError(400, "BILL_ALREADY_PAID", "This bill is already fully paid")
            if amount > due + 0.001:
                raise ApiError(
                    400,
                    "AMOUNT_EXCEEDS_DUE",
                    f"This bill has only ₹{due:.2f} left to pay",
                )
            await conn.execute(
                """INSERT INTO customer_payments
                   (id, store_id, customer_id, bill_id, amount, mode, reference,
                    status, note, idempotency_key, created_by, created_at)
                   VALUES ($1, $2, $3, $4, $5, $6, $7, 'SUCCESS', $8, $9, $10, $11)""",
                payment_id,
                store_id,
                bill["customer_id"],
                bill_id,
                amount,
                mode,
                reference,
                note,
                request_key,
                actor_id or None,
                now,
            )
            await _refresh_bill_totals(conn, store_id, bill_id)
            await bill_sync.record_bill_payment(
                conn, store_id, dict(bill), payment_id, amount, mode, actor_id
            )

    payment = await pool.fetchrow("SELECT * FROM customer_payments WHERE id = $1", payment_id)
    await notifications.notify(
        db,
        user_id=actor_id,
        store_id=store_id,
        title="Payment received",
        message=f"₹{amount:.2f} · {MODE_LABELS.get(mode, mode)} · {bill['invoice_number']}",
        type_="PAYMENT",
    )
    await audit.record(
        db,
        actor_user_id=actor_id,
        actor_role="SHOP_OWNER",
        store_id=store_id,
        action="owner.bill.payment",
        target_type="bill",
        target_id=bill_id,
        result="SUCCESS",
    )
    return {
        "bill": await find_bill(db, store_id, bill_id),
        "payment": dict(payment) if payment else None,
        "duplicate": False,
    }


async def reverse_payment(
    db: Any,
    store_id: str,
    bill_id: str,
    payment_id: str,
    actor_id: str,
    reason: str,
) -> dict[str, Any]:
    """Reverse a payment without deleting it, so the history stays."""
    await find_bill(db, store_id, bill_id)
    now = datetime.now(timezone.utc)
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            try:
                payment = await conn.fetchrow(
                    """SELECT * FROM customer_payments
                        WHERE id = $1 AND bill_id = $2 AND store_id = $3 FOR UPDATE""",
                    payment_id,
                    bill_id,
                    store_id,
                )
            except (ValueError, TypeError):
                payment = None
            if not payment:
                raise ApiError(404, "PAYMENT_NOT_FOUND", "Payment not found")
            if payment["status"] != "SUCCESS":
                raise ApiError(400, "PAYMENT_ALREADY_REVERSED", "This payment was already reversed")
            await conn.execute(
                """UPDATE customer_payments
                      SET status = 'REVERSED', reversed_at = $1, reversal_reason = $2
                    WHERE id = $3""",
                now,
                reason.strip(),
                payment_id,
            )
            await _refresh_bill_totals(conn, store_id, bill_id)
            bill_row = await conn.fetchrow(
                "SELECT id, invoice_number FROM bills WHERE id = $1 AND store_id = $2",
                bill_id,
                store_id,
            )
            if bill_row:
                await bill_sync.record_bill_reversal(
                    conn, store_id, dict(bill_row), str(payment_id), float(payment["amount"]), actor_id
                )
    await notifications.notify(
        db,
        user_id=actor_id,
        store_id=store_id,
        title="Payment reversed",
        message=f"₹{float(payment['amount']):.2f} reversed: {reason.strip()}",
        type_="PAYMENT",
    )
    await audit.record(
        db,
        actor_user_id=actor_id,
        actor_role="SHOP_OWNER",
        store_id=store_id,
        action="owner.bill.payment.reverse",
        target_type="bill",
        target_id=bill_id,
        result="SUCCESS",
    )
    return await find_bill(db, store_id, bill_id)


# Shops are in India: "today" means the shop's day, not the UTC day.
SHOP_TZ = ZoneInfo("Asia/Kolkata")


def _day_range(date_value: str) -> tuple[datetime, datetime]:
    try:
        day = datetime.strptime(date_value, "%Y-%m-%d").date()
    except ValueError:
        raise ApiError(400, "VALIDATION_ERROR", "Use date format YYYY-MM-DD") from None
    start = datetime.combine(day, time.min, tzinfo=SHOP_TZ)
    return start, start + timedelta(days=1)


async def invoice_html(db: Any, store_id: str, bill_id: str) -> str:
    bill = await find_bill(db, store_id, bill_id)
    pool = await get_pg_connection(db)
    shop_row = await pool.fetchrow("SELECT * FROM shops WHERE id = $1", store_id)
    shop = dict(shop_row) if shop_row else {}
    address = shop.get("address") or {}
    payment_settings = shop.get("payment_settings") or {}
    upi_id = payment_settings.get("upiId") or ""
    payment_method = normalize_payment_mode(bill.get("payment_method") or "CASH")
    payment_line = MODE_LABELS.get(payment_method, payment_method)
    if payment_method == "UPI":
        payment_line = f"UPI ({html.escape(upi_id) or 'not configured'})"
    address_line = ", ".join(
        part
        for part in [
            address.get("line1"),
            address.get("line2"),
            address.get("city"),
            address.get("state"),
            address.get("postalCode"),
        ]
        if part
    )

    rows = "".join(
        f"<tr><td>{html.escape(str(item['medicineName']))}</td>"
        f"<td>{html.escape(str(item.get('batchNumber') or '-'))}</td>"
        f"<td class='r'>{item['quantity']}</td>"
        f"<td class='r'>₹{item['unitPrice']:.2f}</td>"
        f"<td class='r'>₹{item['lineTotal']:.2f}</td></tr>"
        for item in bill["items"]
    )
    return f"""<!doctype html>
<html><head><meta charset="utf-8"><title>{html.escape(bill['invoice_number'])}</title>
<style>
body{{font-family:system-ui,Segoe UI,sans-serif;background:#f6f8f7;margin:0;padding:24px;color:#132f29}}
.sheet{{max-width:720px;margin:0 auto;background:#fff;border:1px solid #dfe7e4;border-radius:12px;padding:28px}}
h1{{font-size:20px;margin:0 0 4px}} .muted{{color:#5d6f6a;font-size:13px}}
.head{{display:flex;justify-content:space-between;gap:20px;border-bottom:2px solid #0e6b5c;padding-bottom:14px;margin-bottom:18px}}
table{{width:100%;border-collapse:collapse;margin-top:14px;font-size:14px}}
th,td{{text-align:left;padding:8px;border-bottom:1px solid #e6ecea}} th{{font-size:12px;text-transform:uppercase;letter-spacing:.06em;color:#5d6f6a}}
.r{{text-align:right}} .totals{{margin-top:16px;margin-left:auto;width:280px}}
.totals div{{display:flex;justify-content:space-between;padding:4px 0}}
.totals .grand{{border-top:2px solid #132f29;margin-top:6px;padding-top:8px;font-weight:700;font-size:16px}}
.badge{{display:inline-block;padding:3px 9px;border-radius:20px;font-size:12px;font-weight:700;background:#e3f1ee;color:#0e6b5c}}
.footer{{margin-top:22px;font-size:12px;color:#5d6f6a;border-top:1px solid #e6ecea;padding-top:10px}}
@media print{{body{{background:#fff;padding:0}} .sheet{{border:none;border-radius:0}}}}
</style></head><body><div class="sheet">
<div class="head"><div><h1>{html.escape(str(shop.get('shop_name') or 'Pharmacy'))}</h1>
<div class="muted">{html.escape(address_line)}</div>
<div class="muted">{html.escape(str(shop.get('phone_e164') or ''))}</div></div>
<div class="r"><div class="muted">Invoice</div><h1>{html.escape(bill['invoice_number'])}</h1>
<div class="muted">{bill['created_at'].astimezone(SHOP_TZ).strftime('%d %b %Y, %I:%M %p')}</div>
<span class="badge">{bill['payment_status']}</span></div></div>
<div><strong>Bill to</strong><div>{html.escape(str(bill['customer_name'] or 'Walk-in customer'))}</div>
<div class="muted">{html.escape(str(bill['customer_phone'] or ''))}</div></div>
<table><thead><tr><th>Medicine</th><th>Batch</th><th class="r">Qty</th><th class="r">Rate</th><th class="r">Amount</th></tr></thead>
<tbody>{rows}</tbody></table>
<div class="totals"><div><span>Subtotal</span><span>₹{bill['subtotal']:.2f}</span></div>
<div><span>Discount</span><span>−₹{bill['discount']:.2f}</span></div>
<div><span>Tax ({bill['tax_percent']:g}%)</span><span>₹{bill['tax']:.2f}</span></div>
<div class="grand"><span>Total</span><span>₹{bill['total']:.2f}</span></div>
<div><span>Paid</span><span>₹{bill['paid_amount']:.2f}</span></div>
<div><span>Due</span><span>₹{bill['due_amount']:.2f}</span></div>
<div><span>Payment mode</span><span>{payment_line}</span></div></div>
<div class="footer">Thank you. Keep this invoice for returns and warranty. Generated by MediManage.</div>
</div></body></html>"""
