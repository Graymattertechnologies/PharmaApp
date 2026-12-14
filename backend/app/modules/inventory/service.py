import asyncio
import io
import logging
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

from asyncpg import UniqueViolationError

from app.common import ocr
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


def _bill_price(raw: str) -> float:
    """Normalize an OCR price, including dropped decimal points.

    ``1250`` is a common OCR reading of ``12.50`` on a supplier bill. A bare
    three-digit amount is left alone because it could be a real ₹125 price.
    """
    cleaned = raw.replace("₹", "").replace("Rs.", "").replace("Rs", "").strip()
    if "." not in cleaned and len(cleaned) >= 4:
        return float(f"{cleaned[:-2]}.{cleaned[-2:]}")
    return float(cleaned)


_BILL_STOP_WORDS = frozenset(
    {
        "AMOUNT",
        "AUTHORISED",
        "BANK",
        "BATCH",
        "BILL",
        "CASH",
        "CGST",
        "CAP",
        "CAPS",
        "CAPSULE",
        "CREAM",
        "CREDIT",
        "DATE",
        "DELIVERY",
        "DL",
        "EMAIL",
        "ESK",
        "DESCRIPTION",
        "DISC",
        "DISCOUNT",
        "DISTRIBUTORS",
        "DUE",
        "EXP",
        "FREE",
        "GROSS",
        "GST",
        "GSTIN",
        "HDFC",
        "IFSC",
        "INV",
        "JUNIOR",
        "LOC",
        "HSN",
        "INVOICE",
        "MEDICAL",
        "MFR",
        "MFG",
        "MRP",
        "NO",
        "OIN",
        "OINT",
        "OINTMENT",
        "PAN",
        "PH",
        "POS",
        "NET",
        "ORIGINAL",
        "PACK",
        "PARTICULARS",
        "PRODUCT",
        "QTY",
        "RATE",
        "RECIPIENT",
        "SCH",
        "SHOP",
        "STATE",
        "SYRUP",
        "TAB",
        "TABS",
        "TABLET",
        "TABLETS",
        "USV",
        "SGST",
        "STATE",
        "SUB",
        "TAX",
        "TAXABLE",
        "TOTAL",
    }
)
_BILL_ROW_NOISE = re.compile(
    r"GSTIN|INVOICE\s+NO|DUE\s+DATE|PRODUCT\s+DESCRIPTION|"
    r"TOTAL\s+AMT|BANK|AUTHORISED|ORIGINAL\s+FOR|\bSHOP\b|"
    r"\bPH\b|\bPAN\b|\bGST\b|\bHDFC\b|\bIFSC\b|\bDL\b|"
    r"\bPOS\b|\bEMAIL\b|\bMAHARASHTRA\b|\bSTATE\b|\bCODE\b|"
    r"\bNAME\b|\bMAHA\b|\bPHONE\b|\bCHECKED\b|"
    r"\bPREPARED\b|\bOUTSTANDING\b|\bTHE\b",
    re.IGNORECASE,
)
_FORM_WORDS = {
    "CAP": "CAP",
    "CAPS": "CAP",
    "CAPSULE": "CAP",
    "CAPSULES": "CAP",
    "CREAM": "CREAM",
    "DROPS": "DROPS",
    "EXPEC": "EXPEC",
    "GEL": "GEL",
    "INJ": "INJ",
    "INJECTION": "INJ",
    "LOTION": "LOTION",
    "OIN": "OINT",
    "OINT": "OINT",
    "OINTMENT": "OINT",
    "POWDER": "POWDER",
    "SACHET": "SACHET",
    "SOLUTION": "SOLUTION",
    "SPRAY": "SPRAY",
    "SUSP": "SUSP",
    "SUSPENSION": "SUSP",
    "SYRUP": "SYRUP",
    "TAB": "TAB",
    "TABS": "TAB",
    "TABLET": "TAB",
    "TABLETS": "TAB",
}


def _bill_tokens(value: str) -> list[str]:
    """Uppercase product tokens, splitting combinations such as 6.25/25.

    Splitting ``CTD-M 6.25/25`` into CTD, M, 6.25 and 25 lets the catalogue
    match the strength instead of accepting whichever CTD product comes first.
    """
    return re.findall(r"[A-Z0-9]+(?:\.[0-9]+)?", value.upper())


def _bill_form(tokens: list[str]) -> str:
    for token in tokens:
        form = _FORM_WORDS.get(token.rstrip("."))
        if form:
            return form
    return ""


def _catalog_match_score(
    name: str, line: str, line_tokens: set[str], line_form: str
) -> float:
    """How strongly a catalogue product name matches one OCR table row."""
    raw_name_tokens = _bill_tokens(name)
    brand = next(
        (
            token
            for token in raw_name_tokens
            if token.isalpha()
            and token not in _BILL_STOP_WORDS
            and token not in _FORM_WORDS
            and len(token) > 2
        ),
        "",
    )
    # A lookup prefix such as ``JAL`` must never pull in Jalra just because it
    # occurs in JALGAON. The actual brand has to be present in this row.
    if not brand or brand not in _bill_tokens(line):
        return 0.0
    name_tokens = set(raw_name_tokens)
    canonical_name = {
        _FORM_WORDS.get(token.rstrip("."), token) for token in name_tokens
    }
    overlap = canonical_name & line_tokens
    if not overlap:
        return 0.0
    score = len(overlap) * 5.0
    # A long brand present in the row is a strong signal even when the invoice
    # prints "OIN" and the catalogue says "Cream" for the same product.
    if len(brand) >= 5:
        score += 5.0
    if canonical_name <= line_tokens:
        score += 4.0
    for token in name_tokens:
        if any(character.isdigit() for character in token) and token in line_tokens:
            score += 2.0
    name_form = _bill_form(list(name_tokens))
    if name_form and line_form:
        score += 3.0 if name_form == line_form else -4.0
    extra_words = [
        token
        for token in canonical_name - line_tokens
        if token.isalpha() and len(token) > 2
    ]
    score -= len(extra_words) * 0.4
    return score


def _catalog_lines_for_row(
    line: str, catalog_names: list[dict[str, Any]]
) -> list[dict[str, Any]]:
    """Pick at most one product per brand prefix from a columnar invoice row."""
    line_tokens = set(_bill_tokens(line))
    line_tokens = {
        _FORM_WORDS.get(token.rstrip("."), token) for token in line_tokens
    }
    line_form = _bill_form(list(line_tokens))
    best_by_brand: dict[str, tuple[float, dict[str, Any]]] = {}
    for entry in catalog_names:
        name = str(entry.get("name") or "").strip()
        if not name:
            continue
        score = _catalog_match_score(name, line, line_tokens, line_form)
        if score < 5:
            continue
        brand = next(
            (
                token
                for token in _bill_tokens(name)
                if token.isalpha() and token not in _BILL_STOP_WORDS and len(token) > 2
            ),
            "",
        )
        if not brand:
            continue
        current = best_by_brand.get(brand)
        if current is None or score > current[0]:
            best_by_brand[brand] = (score, entry)
    ordered = sorted(best_by_brand.values(), key=lambda pair: -pair[0])
    return [entry for _, entry in ordered]


def _fallback_bill_name(line: str) -> str:
    """Recover an uncatalogued brand (for example a newly launched medicine).

    It is only used for a real table row, and the owner still has to confirm the
    line before it can be added to stock.
    """
    tokens = re.split(r"\s+", line.strip())
    for index, token in enumerate(tokens):
        clean = token.strip(".,;:()[]|")
        if (
            len(clean) < 5
            or not clean.isalpha()
            or clean.upper() in _BILL_STOP_WORDS
        ):
            continue
        parts = [clean]
        for following in tokens[index + 1 : index + 4]:
            value = following.strip(".,;:()[]|")
            if not value:
                break
            if re.fullmatch(r"\d+(?:\.\d+)?(?:%|MG|ML|GM|G|MCG)?", value, re.I):
                parts.append(value)
                continue
            if re.fullmatch(r"\([\d+\-]+\)", value):
                parts.append(value)
                continue
            break
        return " ".join(parts)
    return ""


def _looks_like_columnar_bill(text: str) -> bool:
    data_rows = 0
    for raw in text.splitlines():
        line = re.sub(r"\s+", " ", raw.strip())
        if not line:
            continue
        numbers = re.findall(r"\d+(?:\.\d+)?%?", line)
        has_hsn = any(re.fullmatch(r"\d{5,8}", value) for value in numbers)
        alpha = re.findall(r"[A-Za-z]{2,}", line)
        if has_hsn and len(numbers) >= 3 and alpha:
            data_rows += 1
    return data_rows >= 2 or bool(
        re.search(r"PRODUCT\s+DESCRIPTION|HSN\s+.*BATCH\s+QTY", text, re.I)
    )


def _parse_columnar_bill(
    text: str, catalog_names: list[dict[str, Any]]
) -> list[dict[str, Any]]:
    """Turn a GST supplier invoice table into editable inward lines.

    The OCR row is deliberately treated as uncertain: names are matched to the
    master catalogue, while quantity, batch, expiry and price stay blank for the
    owner to confirm. This avoids inventing batch or expiry data from a guess.
    """
    results: list[dict[str, Any]] = []
    seen: set[tuple[str, str]] = set()
    for raw in text.splitlines():
        line = re.sub(r"\s+", " ", raw.strip())
        if not line:
            continue
        numbers = re.findall(r"\d+(?:\.\d+)?%?", line)
        alpha = re.findall(r"[A-Za-z]{2,}", line)
        has_hsn = any(re.fullmatch(r"\d{5,8}", value) for value in numbers)
        # Some invoices put the last product on a row where the HSN column was
        # missed. A dosage form still makes it a real product row.
        has_form = bool(_bill_form(_bill_tokens(line)))
        if (not has_hsn and not has_form) or len(numbers) < 2 or len(alpha) < 1:
            continue
        if _BILL_ROW_NOISE.search(line):
            continue
        matches = _catalog_lines_for_row(line, catalog_names)
        if not matches:
            fallback = _fallback_bill_name(line)
            if fallback:
                matches = [{"name": fallback, "barcode": ""}]
        for entry in matches[:6]:
            name = str(entry.get("name") or "").strip()
            barcode = str(entry.get("barcode") or "").strip()
            key = (name.lower(), barcode)
            if not name or key in seen:
                continue
            seen.add(key)
            results.append(
                {
                    "medicineName": name,
                    "barcode": barcode,
                    "batchNumber": "",
                    "expiryDate": None,
                    "quantity": 1,
                    "sellingPrice": 0.0,
                    "needsReview": True,
                }
            )
    return results


def _parse_bill_text(
    text: str, catalog_names: list[dict[str, Any]] | None = None
) -> list[dict[str, Any]]:
    """Parse supplier bill text into structured items.

    OCR often puts the medicine name and the quantity/price on separate lines,
    so both of these shapes are supported::

        Dolo 650 10 30.00
        PARACETAMOL 500
        10 25.00

    Handles OCR-dropped decimals (1250 -> 12.50) and rupee prefixes. A photo of
    a printed GST invoice takes the columnar parser instead, which can return
    two products from one visual row.
    """
    if _looks_like_columnar_bill(text):
        columnar = _parse_columnar_bill(text, catalog_names or [])
        if columnar:
            return columnar

    lines = []
    for raw_line in text.strip().splitlines():
        line = re.sub(r"\s+", " ", raw_line.strip())
        if not line:
            continue
        if re.match(r"^TOTAL(?:\s|:)", line, re.IGNORECASE):
            continue
        lines.append(line)

    inline = re.compile(
        r"^(?P<name>.+?)\s+(?P<qty>\d{1,4})\s+"
        r"(?P<price>(?:₹|Rs\.?\s*)?\d+(?:\.\d{1,2})?)$",
        re.IGNORECASE,
    )
    split = re.compile(
        r"^(?P<qty>\d{1,4})\s+"
        r"(?P<price>(?:₹|Rs\.?\s*)?\d+(?:\.\d{1,2})?)$",
        re.IGNORECASE,
    )

    results: list[dict[str, Any]] = []
    index = 0
    while index < len(lines):
        line = lines[index]
        match = inline.match(line)
        if match:
            results.append(
                {
                    "medicineName": match.group("name").strip(),
                    "quantity": int(match.group("qty")),
                    "sellingPrice": _bill_price(match.group("price")),
                }
            )
            index += 1
            continue

        # Name on one line, quantity + price on the next. The name line may
        # contain a strength ("500") which is not a quantity.
        if index + 1 < len(lines):
            pair = split.match(lines[index + 1])
            if pair and re.search(r"[A-Za-z]", line):
                results.append(
                    {
                        "medicineName": line,
                        "quantity": int(pair.group("qty")),
                        "sellingPrice": _bill_price(pair.group("price")),
                    }
                )
                index += 2
                continue
        index += 1
    return results


async def _bill_catalog_candidates(
    db: Any, text: str
) -> list[dict[str, Any]]:
    """Look up the brands visible in the invoice rows in the master catalogue.

    Only tokens without batch-like digits are queried, so a barcode or batch is
    never mistaken for a product name. Failure to reach the catalogue must not
    stop the scan; the owner can still correct the generic row.
    """
    queries: list[str] = []
    for raw in text.splitlines():
        line = raw.strip()
        has_hsn = bool(re.search(r"\d{5,8}", line))
        has_form = bool(_bill_form(_bill_tokens(line)))
        if (not has_hsn and not has_form) or _BILL_ROW_NOISE.search(line):
            continue
        words = [
            word.upper().rstrip(".")
            for word in re.findall(r"[A-Za-z][A-Za-z0-9\-]{1,}", line)
        ]
        for index, upper in enumerate(words):
            if upper in _BILL_STOP_WORDS or re.search(r"\d", upper):
                continue
            if upper not in queries:
                queries.append(upper)
            # Two-word brands (Met XL, CTD M) cannot be reached by a single
            # prefix when the catalogue has dozens of Met products.
            if index + 1 < len(words):
                following = words[index + 1]
                if (
                    len(following) >= 2
                    and following not in _BILL_STOP_WORDS
                    and not re.search(r"\d", following)
                ):
                    phrase = f"{upper} {following}"
                    if phrase not in queries:
                        queries.append(phrase)
    if not queries:
        return []
    pool = await get_pg_connection(db)
    found: dict[tuple[str, str], dict[str, Any]] = {}
    patterns = [query.lower() + "%" for query in queries[:70]]
    try:
        # One set-based lookup keeps invoice review fast on the 250k+ item
        # catalogue instead of running seventy separate queries.
        rows = await pool.fetch(
            """SELECT name, barcode FROM catalog_items
               WHERE active = TRUE AND lower(name) LIKE ANY($1::text[])
               LIMIT 4000""",
            patterns,
        )
    except Exception:
        logger.exception("catalogue lookup for invoice failed")
        rows = []
    for row in rows:
        name = str(row["name"] or "").strip()
        barcode = str(row["barcode"] or "").strip()
        if name:
            found[(name.lower(), barcode)] = {
                "name": name,
                "barcode": barcode,
            }
    return list(found.values())


async def scan_bill_image(
    db: Any,
    store_id: str,
    actor_id: str,
    data: bytes,
    filename: str = "upload.png",
) -> dict[str, Any]:
    """Read a supplier bill photo or PDF and turn it into editable stock lines.

    Uses the shared OCR (RapidOCR first, Tesseract next, PDF text or page OCR)
    and PR #15's bill parser, which matches each table row against the master
    catalogue so the owner gets real product names to confirm.
    """
    text = await asyncio.to_thread(ocr.read_scan_file_text, filename, data, psm=6)
    catalog_names = await _bill_catalog_candidates(db, text)
    items = _parse_bill_text(text, catalog_names)
    return {
        "rawText": text.strip(),
        "items": items,
        "documentType": "SUPPLIER_INVOICE",
        "reviewRequired": any(item.get("needsReview") for item in items),
        "suggestedBatch": "OCR-" + datetime.now(timezone.utc).strftime("%y%m%d"),
        "ocrEngine": ocr.engine_name(),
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
