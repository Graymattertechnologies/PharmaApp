import io
import logging
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

from asyncpg import UniqueViolationError

from app.core.errors import ApiError
from app.db.postgres import get_pg_connection
from app.modules.audit import service as audit
from app.modules.inventory.schemas import parse_datetime
from app.modules.inventory import templates as tpl
from app.modules.inventory_batches_stock_ledger.service import (
    InventoryService,
    fallback_inventory_store,
    is_date_expired,
)
from app.modules.notifications import service as notifications
from app.modules.stock import core as stock

SHOP_STATUS_ACTIVE = "ACTIVE"

logger = logging.getLogger("pharmacy.inventory")


def _normalize(payload: dict[str, Any]) -> dict[str, Any]:
    return {
        "medicine_name": str(payload.get("medicineName") or "").strip(),
        "barcode": str(payload.get("barcode") or "").strip(),
        "batch_number": str(payload.get("batchNumber") or "").strip(),
        "expiry_at": parse_datetime(payload["expiryDate"]) if payload.get("expiryDate") else None,
        "quantity": int(payload.get("quantity") or 0),
        "selling_price": float(payload.get("sellingPrice") or 0),
        "reorder_level": int(payload.get("reorderLevel") or 10),
    }


async def _insert_item(
    db: Any,
    store_id: str,
    actor_id: str,
    payload: dict[str, Any],
    *,
    batch_fallback: str | None = None,
) -> dict[str, Any]:
    """Add a medicine batch to the shop's single stock list (the batch ledger)."""
    data = _normalize(payload)
    if not data["medicine_name"]:
        raise ApiError(400, "VALIDATION_ERROR", "Medicine name is required")
    if not data["batch_number"]:
        data["batch_number"] = batch_fallback or datetime.now(timezone.utc).strftime("B%y%m%d-T")
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            product_id = await stock.ensure_product(
                conn,
                store_id,
                name=data["medicine_name"],
                product_id=payload.get("productId"),
                barcode=data["barcode"],
                selling_price=data["selling_price"],
                reorder_level=data["reorder_level"],
            )
            existing = await conn.fetchval(
                "SELECT id FROM batches WHERE store_id = $1 AND product_id = $2 AND batch_number = $3",
                store_id,
                product_id,
                data["batch_number"].upper(),
            )
            if existing:
                raise ApiError(
                    409,
                    "DUPLICATE_INVENTORY_BATCH",
                    "This medicine and batch already exist for the shop",
                )
            expiry = data["expiry_at"] or (datetime.now(timezone.utc) + timedelta(days=365))
            if data["quantity"] > 0:
                batch = await stock.receive(
                    conn,
                    store_id,
                    product_id=product_id,
                    batch_number=data["batch_number"],
                    expiry_date=expiry,
                    quantity=data["quantity"],
                    mrp=data["selling_price"],
                    movement_type=stock.ADJUST_ADD,
                    source={"type": "MANUAL_ADJUSTMENT", "reason": "Opening stock"},
                    actor=actor_id,
                    notes="Opening stock",
                )
            else:
                # A zero-quantity line is kept so the medicine shows as out of stock.
                batch = dict(
                    await conn.fetchrow(
                        """INSERT INTO batches
                             (id, store_id, product_id, batch_number, expiry_date, mrp, purchase_rate,
                              current_quantity, base_unit, is_active, created_at, updated_at)
                           VALUES ($1, $2, $3, $4, $5, $6, 0, 0, 'TABLET', TRUE, now(), now())
                           RETURNING *""",
                        stock._new_id("BAT"),
                        store_id,
                        product_id,
                        data["batch_number"].upper(),
                        stock.parse_expiry(expiry),
                        data["selling_price"],
                    )
                )
            return await stock.get_item(conn, store_id, batch["id"])


async def _audit(db: Any, store_id: str, actor_id: str, action: str, target_id: str) -> None:
    await audit.record(
        db,
        actor_user_id=actor_id,
        actor_role="SHOP_OWNER",
        store_id=store_id,
        action=action,
        target_type="inventory_item",
        target_id=target_id,
        result="SUCCESS",
    )


async def list_items(db: Any, store_id: str, search: str | None = None) -> list[dict[str, Any]]:
    """The shop's stock, one row per batch, from the single stock list."""
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        return await stock.list_items(conn, store_id, search=search)


async def create_item(
    db: Any,
    store_id: str,
    actor_id: str,
    payload: dict[str, Any],
) -> dict[str, Any]:
    document = await _insert_item(db, store_id, actor_id, payload)
    await notifications.notify(
        db,
        user_id=actor_id,
        store_id=store_id,
        title="Inventory item added",
        message=f"{document['medicine_name']} (batch {document['batch_number']}) added to stock.",
        type_="INVENTORY",
    )
    await _audit(db, store_id, actor_id, "owner.inventory.create", str(document["id"]))
    return document


async def bulk_create_items(
    db: Any,
    store_id: str,
    actor_id: str,
    items: list[dict[str, Any]],
) -> dict[str, Any]:
    created = 0
    failed: list[dict[str, Any]] = []
    for index, payload in enumerate(items):
        try:
            await _insert_item(db, store_id, actor_id, payload, batch_fallback=f"B{index + 1:02d}")
            created += 1
        except ApiError as exc:
            failed.append({"index": index, "code": exc.code, "message": exc.message})
        except Exception as exc:  # keep the batch going, report the row
            logger.exception("bulk inventory row failed")
            failed.append({"index": index, "code": "ERROR", "message": str(exc)})

    if created:
        await _audit(db, store_id, actor_id, "owner.inventory.bulk_create", "bulk")
        await notifications.notify(
            db,
            user_id=actor_id,
            store_id=store_id,
            title="Bulk inventory added",
            message=f"{created} medicine line(s) added to stock.",
            type_="INVENTORY",
        )
    return {"created": created, "failed": failed}


async def find_item(db: Any, store_id: str, item_id: str) -> dict[str, Any]:
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        item = await stock.get_item(conn, store_id, item_id)
    if item["archived"]:
        raise ApiError(404, "INVENTORY_ITEM_NOT_FOUND", "Inventory item not found")
    return item


async def update_item(
    db: Any,
    store_id: str,
    actor_id: str,
    item_id: str,
    payload: dict[str, Any],
) -> dict[str, Any]:
    """Edit a stock line. Medicine details update the medicine; a new quantity is
    recorded as a stock adjustment so the ledger stays complete."""
    item = await find_item(db, store_id, item_id)
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        async with conn.transaction():
            await stock.ensure_product(
                conn,
                store_id,
                name=str(payload.get("medicineName") or item["medicine_name"]),
                product_id=item["product_id"],
                barcode=payload.get("barcode"),
                selling_price=payload.get("sellingPrice"),
                reorder_level=payload.get("reorderLevel"),
            )
            if payload.get("medicineName"):
                await conn.execute(
                    "UPDATE stock_products SET name = $3, updated_at = now() WHERE store_id = $1 AND product_id = $2",
                    store_id,
                    item["product_id"],
                    str(payload["medicineName"]).strip()[:160],
                )
            sets: list[str] = []
            args: list[Any] = [store_id, item_id]
            if payload.get("batchNumber"):
                args.append(str(payload["batchNumber"]).strip().upper())
                sets.append(f"batch_number = ${len(args)}")
            if payload.get("expiryDate"):
                args.append(stock.parse_expiry(parse_datetime(payload["expiryDate"])))
                sets.append(f"expiry_date = ${len(args)}")
            if payload.get("sellingPrice") is not None:
                args.append(float(payload["sellingPrice"]))
                sets.append(f"mrp = ${len(args)}")
            if sets:
                try:
                    await conn.execute(
                        f"UPDATE batches SET {', '.join(sets)}, updated_at = now() WHERE store_id = $1 AND id = $2",
                        *args,
                    )
                except UniqueViolationError:
                    raise ApiError(
                        409, "DUPLICATE_INVENTORY_BATCH", "This medicine and batch already exist"
                    ) from None
            if payload.get("quantity") is not None:
                await stock.set_batch_quantity(
                    conn,
                    store_id,
                    item_id,
                    int(payload["quantity"]),
                    reason="Quantity edited",
                    actor=actor_id,
                )
            updated = await stock.get_item(conn, store_id, item_id)
    await _audit(db, store_id, actor_id, "owner.inventory.update", item_id)
    return updated


async def archive_item(db: Any, store_id: str, actor_id: str, item_id: str) -> None:
    await find_item(db, store_id, item_id)
    pool = await get_pg_connection(db)
    await pool.execute(
        "UPDATE batches SET is_active = FALSE, updated_at = $1 WHERE id = $2 AND store_id = $3",
        datetime.now(timezone.utc),
        item_id,
        store_id,
    )
    await _audit(db, store_id, actor_id, "owner.inventory.archive", item_id)


async def adjust_stock(
    db: Any,
    store_id: str,
    actor_id: str,
    item_id: str,
    movement_type: str,
    quantity: int,
    reason: str | None = None,
    *,
    client_ref: str | None = None,
) -> dict[str, Any]:
    """Manual stock in / out on one batch, recorded in the ledger."""
    kind = (movement_type or "").strip().upper()
    if kind not in ("IN", "OUT"):
        raise ApiError(400, "INVALID_MOVEMENT", "Movement type must be IN or OUT")
    if quantity < 1:
        raise ApiError(400, "VALIDATION_ERROR", "Quantity must be at least 1")
    item = await find_item(db, store_id, item_id)
    pool = await get_pg_connection(db)
    source = {"type": "MANUAL_ADJUSTMENT", "reason": reason, "clientRef": client_ref}
    async with pool.acquire() as conn:
        async with conn.transaction():
            if kind == "IN":
                await stock.receive(
                    conn,
                    store_id,
                    product_id=item["product_id"],
                    batch_number=item["batch_number"],
                    expiry_date=item["expiry_date"],
                    quantity=quantity,
                    movement_type=stock.ADJUST_ADD,
                    source=source,
                    idempotency_key=f"ADJ-{client_ref}" if client_ref else None,
                    actor=actor_id,
                    notes=reason,
                )
            else:
                await stock.issue_from_batch(
                    conn,
                    store_id,
                    item_id,
                    quantity,
                    movement_type=stock.ADJUST_SUBTRACT,
                    source=source,
                    idempotency_key=f"ADJ-{client_ref}" if client_ref else None,
                    actor=actor_id,
                    notes=reason,
                    allow_expired=True,
                )
            updated = await stock.get_item(conn, store_id, item_id)
    await _audit(db, store_id, actor_id, f"owner.inventory.{kind.lower()}", item_id)
    return updated


async def list_movements(db: Any, store_id: str, item_id: str) -> list[dict[str, Any]]:
    """Stock history of one batch, newest first, with the balance after each."""
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        rows = await stock.movements_for_batch(conn, store_id, item_id)
        current = await conn.fetchval(
            "SELECT current_quantity FROM batches WHERE store_id = $1 AND id = $2", store_id, item_id
        )
    balance = float(current or 0)
    out: list[dict[str, Any]] = []
    for row in rows:
        qty = float(row["quantity"])
        source = row.get("source_document") or {}
        if isinstance(source, str):
            try:
                import json as _json

                source = _json.loads(source)
            except ValueError:
                source = {}
        out.append(
            {
                "id": row["id"],
                "store_id": row["store_id"],
                "item_id": item_id,
                "movement_type": "IN" if qty > 0 else "OUT",
                "ledger_type": row["movement_type"],
                "quantity": int(abs(qty)),
                "reason": row.get("notes") or (source.get("reason") if isinstance(source, dict) else None),
                "created_by": row.get("created_by"),
                "created_at": row["created_at"],
                "balance_after": int(balance),
            }
        )
        balance -= qty
    return out


async def stock_summary(db: Any, store_id: str) -> dict[str, Any]:
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        return await stock.summary(conn, store_id)


async def import_template(
    db: Any,
    store_id: str,
    actor_id: str,
    *,
    template_id: str,
    selling_price: float | None = None,
    batch_number: str | None = None,
    default_quantity: int = 0,
    expiry_months_ahead: int = 12,
    barcode_overrides: dict[str, str] | None = None,
    selected_barcodes: list[str] | None = None,
) -> dict[str, Any]:
    template = tpl.get_template(template_id)
    if template is None:
        raise ApiError(400, "TEMPLATE_NOT_FOUND", "Unknown inventory template")

    now = datetime.now(timezone.utc)
    expiry = now + timedelta(days=30 * int(expiry_months_ahead or 12))
    batch = batch_number or now.strftime("TPL-%y%m%d")
    selected = set(selected_barcodes or [])
    overrides = barcode_overrides or {}

    created = 0
    skipped: list[dict[str, Any]] = []
    for item in template.items:
        if selected and item.barcode not in selected:
            continue
        barcode = overrides.get(item.barcode) or item.barcode
        try:
            document = await _insert_item(
                db,
                store_id,
                actor_id,
                {
                    "medicineName": item.medicineName,
                    "barcode": barcode,
                    "batchNumber": batch,
                    "expiryDate": expiry.isoformat(),
                    "quantity": int(default_quantity or 0),
                    "sellingPrice": selling_price if selling_price is not None else item.sellingPrice,
                    "reorderLevel": item.reorderLevel,
                },
            )
            created += 1
        except ApiError as exc:
            skipped.append({"barcode": barcode, "code": exc.code, "message": exc.message})
        except Exception as exc:
            logger.exception("template import row failed")
            skipped.append({"barcode": barcode, "code": "ERROR", "message": str(exc)})

    if created:
        await _audit(db, store_id, actor_id, "owner.inventory.import_template", template.id)
    return {"templateId": template.id, "created": created, "skipped": skipped}


def _parse_bill_text(text: str) -> list[dict[str, Any]]:
    """Parse supplier bill text into structured items.

    Expected format per line: MEDICINE NAME [BATCH] QTY PRICE.
    Handles OCR-dropped decimals (1250 -> 12.50).
    """
    results: list[dict[str, Any]] = []
    for raw_line in text.strip().split("\n"):
        line = raw_line.strip()
        if not line or re.match(r"^TOTAL\s+\d+\.?\d*$", line, re.IGNORECASE):
            continue
        match = re.match(r"^(.+?)\s+((?:\d+\w+\s*)+)?\s*(\d+)\s+([\d.]+)?\s*$", line)
        if not match:
            continue
        medicine_name = match.group(1).strip()
        raw_price = match.group(4)
        quantity = int(match.group(3))
        if raw_price and "." not in raw_price and len(raw_price) >= 4:
            selling_price = float(f"{raw_price[:-2]}.{raw_price[-2:]}")
        elif raw_price:
            selling_price = float(raw_price)
        else:
            selling_price = None
        results.append(
            {
                "medicineName": medicine_name,
                "quantity": quantity,
                "sellingPrice": selling_price,
            }
        )
    return results


async def scan_bill_image(db: Any, store_id: str, actor_id: str, data: bytes) -> dict[str, Any]:
    try:
        import pytesseract
        from PIL import Image
    except ImportError:
        raise ApiError(
            503, "OCR_UNAVAILABLE", "Bill OCR is not available on this server"
        ) from None

    try:
        image = Image.open(io.BytesIO(data))
        text = pytesseract.image_to_string(image)
    except Exception:
        logger.exception("bill OCR failed")
        raise ApiError(400, "OCR_FAILED", "Could not read that bill photo") from None

    items = _parse_bill_text(text)
    return {
        "rawText": text.strip(),
        "items": items,
        "suggestedBatch": "OCR-" + datetime.now(timezone.utc).strftime("%y%m%d"),
        "storeId": store_id,
        "scannedBy": actor_id,
    }


async def medicine_count(db: Any, store_id: str) -> int:
    """Active medicines in the shop's stock list (stocked or not yet)."""
    async with stock.pool_of(db).acquire() as conn:
        return int(await conn.fetchval(
            """SELECT count(*) FROM (
                   SELECT product_id FROM stock_products
                    WHERE store_id = $1 AND COALESCE(archived, FALSE) = FALSE
                   UNION
                   SELECT b.product_id FROM batches b
                    WHERE b.store_id = $1 AND b.is_active = TRUE
                      AND NOT EXISTS (SELECT 1 FROM stock_products p
                                       WHERE p.store_id = b.store_id AND p.product_id = b.product_id)
               ) AS medicines""",
            store_id,
        ) or 0)
