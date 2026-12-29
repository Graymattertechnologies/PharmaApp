"""Master catalogue: the shared 256k-product list every shop can search.

Brought in from PR #15. The products live in ``catalog_items`` (seeded once
from ``backend/data/master_catalog.csv``). The difference from PR #15 is where
an import goes: "Add to my shop" creates the medicine in the shop's own
medicines list (``stock_products`` + details), the same list that stock,
batches and billing use, so there is still only one stock list.
"""

from __future__ import annotations

import logging
import re
import uuid
from datetime import datetime, timezone
from typing import Any

from asyncpg.exceptions import UniqueViolationError
from fastapi import HTTPException

from app.core.errors import ApiError
from app.core.search import search_words, sql_search
from app.db.postgres import get_pg_connection
from app.modules.catalog import categories, master
from app.modules.stock import core as stock

logger = logging.getLogger("pharmacy.catalog")

_SEED_BATCH = 5_000

# Master dosage forms -> the app's own form codes (see MedicineForms in Flutter).
_FORM_RULES: list[tuple[str, str]] = [
    (r"capsule|cap\b|softgel", "capsule"),
    (r"tablet|tab\b|caplet|lozenge", "tablet"),
    (r"drop", "drops"),
    (r"syrup|suspension|liquid|solution|elixir|tonic|linctus|oral|emulsion", "syrup"),
    (r"injection|infusion|vial|ampoule|inj\b", "injection"),
    (r"cream|gel|ointment|lotion|balm|paste", "cream_gel"),
    (r"powder|sachet|granule", "powder"),
    (r"inhaler|rotacap|respule|nebul", "inhaler"),
]
_BASE_UNIT = {
    "tablet": "TABLET",
    "capsule": "CAPSULE",
    "syrup": "BOTTLE",
    "drops": "BOTTLE",
    "injection": "VIAL",
    "cream_gel": "TUBE",
    "powder": "SACHET",
    "inhaler": "PIECE",
    "other": "PIECE",
}
_CATEGORY_RULES: list[tuple[str, str]] = [
    (r"skin|derma|sun|acne|hair", "derma"),
    (r"surgical|device|diagnostic|first aid|dressing|orthopaedic|home health", "clinic"),
    (r"oral & personal|baby|mother|adult|sexual", "personal_care"),
    (r"nutrition|protein", "food"),
]


def form_code(dosage_form: str, name: str = "") -> str:
    text = f"{dosage_form} {name}".lower()
    for pattern, code in _FORM_RULES:
        if re.search(pattern, text):
            return code
    return "other"


def shop_category(master_category: str) -> str:
    text = (master_category or "").lower()
    for pattern, code in _CATEGORY_RULES:
        if re.search(pattern, text):
            return code
    return "medicine"


def _row_to_dict(row: Any) -> dict[str, Any]:
    form = form_code(row["dosage_form"] or "", row["name"] or "")
    item = {
        "id": str(row["id"]),
        "category": row["category"],
        "name": row["name"],
        "barcode": row["barcode"] or "",
        "defaultPrice": float(row["default_price"] or 0),
        "reorderLevel": int(row["reorder_level"] or 10),
        "unit": row["unit"] or "pack",
        "prescriptionRequired": bool(row["prescription_required"]),
        "notes": row["notes"] or "",
        "manufacturer": row["manufacturer"] or "",
        "composition": row["composition"] or "",
        "dosageForm": row["dosage_form"] or "",
        "form": form,
        "baseUnit": _BASE_UNIT[form].lower(),
        "pack": row["pack"] or "",
        "source": row["source"] or "",
        "active": bool(row["active"]),
        "createdAt": row["created_at"],
        "updatedAt": row["updated_at"],
    }
    if "in_shop" in row.keys():
        item["inMyShop"] = bool(row["in_shop"])
    return item


async def seed(db: Any, *, force: bool = False) -> dict[str, int]:
    """Load the merged CSV into catalog_items. Idempotent unless ``force``."""
    if not master.available():
        raise ApiError(
            500,
            "CATALOG_DATA_MISSING",
            "Master catalogue file is missing (backend/data/master_catalog.csv)",
        )
    pool = await get_pg_connection(db)
    if force:
        await pool.execute("TRUNCATE catalog_items")
    existing = await pool.fetchval("SELECT COUNT(*) FROM catalog_items")
    if existing and not force:
        return {"seeded": 0, "existing": int(existing), "total": master.total()}

    total = 0
    async with pool.acquire() as conn:
        async with conn.transaction():
            for batch in master.record_batches(_SEED_BATCH):
                await conn.copy_records_to_table(
                    "catalog_items", records=batch, columns=master.COPY_COLUMNS
                )
                total += len(batch)
    logger.info("seeded %s catalogue items from %s", total, master.MASTER_CSV.name)
    return {"seeded": total, "existing": 0, "total": master.total()}


async def ensure_seeded(db: Any) -> None:
    pool = await get_pg_connection(db)
    if await pool.fetchval("SELECT EXISTS (SELECT 1 FROM catalog_items)"):
        return
    if not master.available():
        logger.error("catalogue is empty and %s is missing", master.MASTER_CSV)
        return
    await seed(db)


async def list_categories(db: Any) -> list[dict[str, Any]]:
    await ensure_seeded(db)
    pool = await get_pg_connection(db)
    rows = await pool.fetch(
        """SELECT category, COUNT(*) AS item_count
             FROM catalog_items WHERE active = TRUE
            GROUP BY category"""
    )
    order = categories.order()
    found = [
        {
            "category": row["category"],
            "itemCount": int(row["item_count"]),
            "description": categories.CATEGORY_DESCRIPTIONS.get(row["category"], ""),
            "prescriptionHeavy": categories.is_prescription(row["category"]),
        }
        for row in rows
    ]
    found.sort(key=lambda item: order.get(item["category"], 999))
    return found


def _filters(
    category: str | None, search: str | None, include_inactive: bool, args: list[Any]
) -> str:
    where = "TRUE" if include_inactive else "c.active = TRUE"
    if category:
        args.append(category)
        where += f" AND c.category = ${len(args)}"
    if search and search.strip():
        term = search.strip()
        digits = re.sub(r"\D", "", term)
        if digits and len(digits) >= 8 and len(digits) == len(term):
            # A scanned barcode: exact match only.
            args.append(digits)
            where += f" AND c.barcode = ${len(args)}"
        else:
            # Each word must appear somewhere, so "meftal forte" finds
            # Meftal-Forte and "dolo 650" finds Dolo-650: hyphens, dots and
            # word order no longer matter.
            if search_words(term):
                where += " AND " + sql_search(
                    term, ["c.name", "c.composition", "c.manufacturer"], args
                )
            else:
                args.append(f"%{term}%")
                n = f"${len(args)}"
                where += (
                    f" AND (c.name ILIKE {n} OR c.composition ILIKE {n}"
                    f" OR c.manufacturer ILIKE {n})"
                )
    return where


async def list_items(
    db: Any,
    *,
    category: str | None = None,
    search: str | None = None,
    include_inactive: bool = False,
    limit: int = 50,
    offset: int = 0,
    store_id: str | None = None,
) -> list[dict[str, Any]]:
    await ensure_seeded(db)
    pool = await get_pg_connection(db)
    args: list[Any] = []
    where = _filters(category, search, include_inactive, args)
    in_shop = "FALSE AS in_shop"
    if store_id:
        args.append(store_id)
        in_shop = (
            "EXISTS (SELECT 1 FROM stock_products p"
            f" WHERE p.store_id = ${len(args)} AND COALESCE(p.archived, FALSE) = FALSE"
            " AND (lower(p.name) = lower(c.name)"
            " OR (c.barcode IS NOT NULL AND p.barcode = c.barcode))) AS in_shop"
        )
    order = "c.name"
    if search and search.strip():
        words = search_words(search)
        args.append((words[0] if words else search.strip().lower()) + "%")
        # Names that start with what was typed come first.
        order = f"(lower(c.name) LIKE ${len(args)}) DESC, c.name"
    args.append(max(1, min(limit, 200)))
    args.append(max(0, offset))
    rows = await pool.fetch(
        f"SELECT c.*, {in_shop} FROM catalog_items c WHERE {where}"
        f" ORDER BY {order} LIMIT ${len(args) - 1} OFFSET ${len(args)}",
        *args,
    )
    return [_row_to_dict(row) for row in rows]


async def count_items(
    db: Any,
    *,
    category: str | None = None,
    search: str | None = None,
    include_inactive: bool = False,
) -> int:
    pool = await get_pg_connection(db)
    args: list[Any] = []
    where = _filters(category, search, include_inactive, args)
    return int(await pool.fetchval(f"SELECT COUNT(*) FROM catalog_items c WHERE {where}", *args))


def _uuid(value: str) -> str:
    try:
        return str(uuid.UUID(str(value)))
    except ValueError:
        raise ApiError(400, "VALIDATION_ERROR", "Invalid catalogue item id") from None


async def find_item(db: Any, item_id: str) -> dict[str, Any]:
    pool = await get_pg_connection(db)
    row = await pool.fetchrow("SELECT * FROM catalog_items WHERE id = $1", _uuid(item_id))
    if row is None:
        raise ApiError(404, "CATALOG_ITEM_NOT_FOUND", "Catalogue item not found")
    return _row_to_dict(row)


async def find_by_barcode(db: Any, code: str) -> dict[str, Any] | None:
    pool = await get_pg_connection(db)
    row = await pool.fetchrow(
        "SELECT * FROM catalog_items WHERE barcode = $1 AND active = TRUE", code
    )
    return _row_to_dict(row) if row else None


async def create_item(db: Any, payload: dict[str, Any], actor_id: str) -> dict[str, Any]:
    name = str(payload.get("name") or "").strip()
    category = str(payload.get("category") or "").strip()
    barcode = str(payload.get("barcode") or "").strip() or None
    if len(name) < 2:
        raise ApiError(400, "VALIDATION_ERROR", "Item name is required")
    if len(category) < 2:
        raise ApiError(400, "VALIDATION_ERROR", "Category is required")
    pool = await get_pg_connection(db)
    if barcode is not None and await pool.fetchval(
        "SELECT id FROM catalog_items WHERE barcode = $1", barcode
    ):
        raise ApiError(409, "BARCODE_EXISTS", "That barcode is already in the catalogue")
    row = await pool.fetchrow(
        """INSERT INTO catalog_items
             (category, name, barcode, default_price, reorder_level, unit,
              prescription_required, notes, manufacturer, composition,
              dosage_form, pack, source, created_by)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, 'manual', $13)
           RETURNING *""",
        category,
        name,
        barcode,
        float(payload.get("defaultPrice") or 0),
        int(payload.get("reorderLevel") or 10),
        str(payload.get("unit") or "pack"),
        bool(payload.get("prescriptionRequired")),
        str(payload.get("notes") or ""),
        str(payload.get("manufacturer") or ""),
        str(payload.get("composition") or ""),
        str(payload.get("dosageForm") or ""),
        str(payload.get("pack") or ""),
        actor_id or None,
    )
    return _row_to_dict(row)


async def update_item(db: Any, item_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    mapping = {
        "category": "category",
        "name": "name",
        "barcode": "barcode",
        "defaultPrice": "default_price",
        "reorderLevel": "reorder_level",
        "unit": "unit",
        "prescriptionRequired": "prescription_required",
        "notes": "notes",
        "manufacturer": "manufacturer",
        "composition": "composition",
        "dosageForm": "dosage_form",
        "pack": "pack",
        "active": "active",
    }
    set_parts: list[str] = []
    args: list[Any] = []
    for key, column in mapping.items():
        if key not in payload or payload[key] is None:
            continue
        value = payload[key]
        if key == "barcode":
            value = str(value).strip() or None
        args.append(value)
        set_parts.append(f"{column} = ${len(args)}")
    if not set_parts:
        return await find_item(db, item_id)
    args.extend([datetime.now(timezone.utc), _uuid(item_id)])
    pool = await get_pg_connection(db)
    try:
        row = await pool.fetchrow(
            f"""UPDATE catalog_items SET {', '.join(set_parts)}, updated_at = ${len(args) - 1}
                 WHERE id = ${len(args)} RETURNING *""",
            *args,
        )
    except UniqueViolationError as exc:
        raise ApiError(409, "BARCODE_EXISTS", "That barcode is already used") from exc
    if row is None:
        raise ApiError(404, "CATALOG_ITEM_NOT_FOUND", "Catalogue item not found")
    return _row_to_dict(row)


async def deactivate_item(db: Any, item_id: str) -> dict[str, Any]:
    """Soft-disable instead of deleting, so shops that added it keep working."""
    return await update_item(db, item_id, {"active": False})


def _strength(composition: str) -> tuple[float | None, str | None]:
    match = re.search(r"(\d+(?:\.\d+)?)\s*(mg|mcg|g|ml|iu|%)", composition or "", re.IGNORECASE)
    if not match:
        return None, None
    return float(match.group(1)), match.group(2).lower()


def _generic(composition: str) -> str:
    return re.sub(r"\s*\([^)]*\)", "", composition or "").strip()[:160]


async def import_items(
    db: Any,
    store_id: str,
    actor_id: str,
    item_ids: list[str],
    *,
    shop_db: Any = None,
) -> dict[str, Any]:
    """Add chosen master products to the shop's own medicines list.

    No stock is invented: the medicine starts with 0 in stock, and the owner
    records real batches from the supplier bill or the shelf.
    """
    from app.modules.catalogue_search_units.shop_catalogue import ShopCatalogue

    await ensure_seeded(db)
    if not item_ids:
        raise ApiError(400, "VALIDATION_ERROR", "Choose at least one item")
    if len(item_ids) > 500:
        raise ApiError(400, "VALIDATION_ERROR", "Add up to 500 items at a time")
    pool = await get_pg_connection(db)
    rows = await pool.fetch(
        "SELECT * FROM catalog_items WHERE id = ANY($1::uuid[]) AND active = TRUE",
        [_uuid(item_id) for item_id in item_ids],
    )
    if not rows:
        raise ApiError(404, "CATALOG_ITEM_NOT_FOUND", "No matching catalogue items")

    shop = ShopCatalogue(shop_db if shop_db is not None else db, store_id)
    created: list[dict[str, Any]] = []
    skipped: list[dict[str, Any]] = []
    for row in rows:
        name = str(row["name"]).strip()[:160]
        form = form_code(row["dosage_form"] or "", name)
        barcode = (row["barcode"] or "").strip() or None
        async with pool.acquire() as conn:
            existing = await stock.find_product(conn, store_id, name=name)
            if existing is None and barcode:
                existing = await conn.fetchrow(
                    "SELECT product_id FROM stock_products"
                    " WHERE store_id = $1 AND barcode = $2 AND COALESCE(archived, FALSE) = FALSE",
                    store_id,
                    barcode,
                )
        if existing is not None:
            skipped.append({"name": name, "code": "ALREADY_IN_SHOP", "message": "Already in your medicines"})
            continue
        strength_value, strength_unit = _strength(row["composition"] or "")
        try:
            result = await shop.create(
                {
                    "brand_name": name,
                    "generic_name": _generic(row["composition"] or "") or None,
                    "manufacturer": (row["manufacturer"] or "")[:160] or None,
                    # The master name already carries the strength ("Dolo 650 Tablet").
                    "strength_value": None,
                    "strength_unit": None,
                    "form": form,
                    "category": shop_category(row["category"]),
                    "base_unit": _BASE_UNIT[form],
                    "unit_conversions": [],
                    "low_stock_threshold": int(row["reorder_level"] or 10),
                }
            )
        except HTTPException as exc:
            skipped.append({"name": name, "code": "NOT_ADDED", "message": str(exc.detail)})
            continue
        async with pool.acquire() as conn:
            await stock.ensure_product(
                conn,
                store_id,
                name=result["brand_name"],
                product_id=result["id"],
                barcode=barcode,
                selling_price=float(row["default_price"] or 0),
            )
        created.append(
            {
                "productId": result["id"],
                "name": result["brand_name"],
                "form": form,
                "baseUnit": _BASE_UNIT[form].lower(),
                "strength": f"{strength_value:g} {strength_unit}" if strength_value else "",
            }
        )
    return {"created": created, "skipped": skipped, "createdCount": len(created)}
