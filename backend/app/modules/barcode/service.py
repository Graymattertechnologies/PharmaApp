"""Local-first barcode product lookup.

The shop catalogue is authoritative. External free services are consulted only
when the scanned GTIN is absent locally, and successful results are cached in
PostgreSQL so a repeat scan is instant. Nothing here creates stock or trusts an
external name automatically: the owner confirms the prefilled form.
"""

from __future__ import annotations

import asyncio
import json
import re
from datetime import datetime, timezone
from typing import Any

import httpx

from app.core.config import get_settings
from app.core.errors import ApiError
from app.db.postgres import get_pg_connection

_GTIN_LENGTHS = {8, 12, 13, 14}
_CACHE_TTL_DAYS = 30


def normalize_code(raw: str) -> tuple[str, str]:
    """Return (normalised value, kind) for a GTIN or a generic QR payload."""
    value = (raw or "").strip()
    if not value:
        raise ApiError(400, "BARCODE_REQUIRED", "Enter or scan a barcode")
    if len(value) > 160:
        raise ApiError(400, "BARCODE_TOO_LONG", "That barcode is too long")
    digits = re.sub(r"\D", "", value)
    if digits and len(digits) in _GTIN_LENGTHS and len(value) <= 24:
        return digits, "gtin"
    return value, "qr"


def _catalog_item(row: Any) -> dict[str, Any]:
    return {
        "id": str(row["id"]),
        "name": row["name"],
        "barcode": row["barcode"],
        "category": row["category"],
        "manufacturer": row["manufacturer"],
        "composition": row["composition"],
        "dosageForm": row["dosage_form"],
        "pack": row["pack"],
        "unit": row["unit"],
        "price": float(row["default_price"] or 0),
        "prescriptionRequired": bool(row["prescription_required"]),
        "source": row["source"] or "shop catalogue",
    }


def _inventory_item(row: Any) -> dict[str, Any]:
    """One batch of this medicine in the shop's single stock list."""
    return {
        "id": str(row["id"]),
        "productId": row["product_id"],
        "name": row["name"],
        "barcode": row["barcode"],
        "batchNumber": row["batch_number"],
        "expiryDate": row["expiry_date"].isoformat() if row["expiry_date"] else None,
        "quantity": int(row["quantity"] or 0),
        "unit": (row["base_unit"] or "").lower(),
        "price": float(row["selling_price"] or 0),
    }


def _open_food_facts(payload: dict[str, Any]) -> dict[str, Any] | None:
    product = payload.get("product") if isinstance(payload, dict) else None
    if not isinstance(product, dict):
        return None
    name = (
        product.get("product_name")
        or product.get("generic_name")
        or product.get("abbreviated_product_name")
    )
    if not name:
        return None
    return {
        "source": "openfoodfacts",
        "name": str(name).strip(),
        "brand": str(product.get("brands") or "").strip() or None,
        "quantity": str(product.get("quantity") or "").strip() or None,
        "category": str(product.get("categories") or "").strip() or None,
        "imageUrl": product.get("image_front_small_url")
        or product.get("image_url"),
        "verified": False,
        "note": "Community product record; confirm the pack before saving.",
    }


def _upcitemdb(payload: dict[str, Any]) -> dict[str, Any] | None:
    items = payload.get("items") if isinstance(payload, dict) else None
    if not isinstance(items, list) or not items:
        return None
    item = items[0]
    if not isinstance(item, dict) or not item.get("title"):
        return None
    images = item.get("images")
    return {
        "source": "upcitemdb",
        "name": str(item["title"]).strip(),
        "brand": str(item.get("brand") or "").strip() or None,
        "quantity": None,
        "category": str(item.get("category") or "").strip() or None,
        "imageUrl": images[0] if isinstance(images, list) and images else None,
        "verified": False,
        "note": "General retail record; does not prove medicine composition.",
    }


def _external_payload(results: list[dict[str, Any]]) -> dict[str, Any]:
    return {
        "external": results,
        "fetchedAt": datetime.now(timezone.utc).isoformat(),
    }


async def _get_json(client: httpx.AsyncClient, url: str) -> dict[str, Any] | None:
    try:
        response = await client.get(url)
        if response.status_code == 200:
            data = response.json()
            return data if isinstance(data, dict) else None
    except (httpx.HTTPError, ValueError):
        return None
    return None


async def _external_lookup(code: str) -> list[dict[str, Any]]:
    settings = get_settings()
    if not settings.barcode_external_lookup:
        return []
    timeout = max(2.0, min(float(settings.barcode_lookup_timeout_seconds), 12.0))
    headers = {"User-Agent": "MediManage/1.0 (pharmacy catalogue lookup)"}
    endpoints = [
        (
            "https://world.openfoodfacts.org/api/v3/product/"
            f"{code}.json?product_type=all",
            _open_food_facts,
        ),
        (
            "https://api.upcitemdb.com/prod/trial/lookup?upc=" + code,
            _upcitemdb,
        ),
    ]
    async with httpx.AsyncClient(
        timeout=httpx.Timeout(timeout), headers=headers, follow_redirects=True
    ) as client:
        responses = await asyncio.gather(
            *(_get_json(client, url) for url, _ in endpoints),
            return_exceptions=True,
        )
    found: list[dict[str, Any]] = []
    for (_, parser), response in zip(endpoints, responses):
        if isinstance(response, dict):
            parsed = parser(response)
            if parsed:
                found.append(parsed)
    return found


async def _read_cache(pool: Any, code: str) -> list[dict[str, Any]] | None:
    row = await pool.fetchrow(
        """SELECT payload, fetched_at FROM barcode_lookup_cache WHERE code = $1""",
        code,
    )
    if row is None:
        return None
    fetched = row["fetched_at"]
    if fetched is not None:
        age_days = (datetime.now(timezone.utc) - fetched).total_seconds() / 86400
        if age_days > _CACHE_TTL_DAYS:
            return None
    payload = row["payload"]
    if isinstance(payload, str):
        try:
            payload = json.loads(payload)
        except ValueError:
            return None
    if not isinstance(payload, dict):
        return None
    external = payload.get("external")
    return external if isinstance(external, list) else None


async def _write_cache(pool: Any, code: str, results: list[dict[str, Any]]) -> None:
    await pool.execute(
        """INSERT INTO barcode_lookup_cache (code, payload, fetched_at)
           VALUES ($1, $2::jsonb, NOW())
           ON CONFLICT (code) DO UPDATE
             SET payload = EXCLUDED.payload, fetched_at = NOW()""",
        code,
        json.dumps(_external_payload(results)),
    )


async def lookup(
    db: Any, user: dict[str, Any], raw_code: str, store_id: str | None
) -> dict[str, Any]:
    code, kind = normalize_code(raw_code)
    role = str(user.get("role") or "")
    own_store = str(user.get("storeId") or "")
    if store_id and role != "SUPER_ADMIN" and store_id != own_store:
        raise ApiError(403, "SHOP_ACCESS_DENIED", "You cannot access another shop")
    pool = await get_pg_connection(db)

    catalog_row = await pool.fetchrow(
        """SELECT id, name, barcode, category, manufacturer, composition,
                  dosage_form, pack, unit, default_price,
                  prescription_required, source
             FROM catalog_items WHERE barcode = $1 LIMIT 1""",
        code,
    )
    scoped_store = store_id or own_store
    inventory_rows = []
    if scoped_store:
        inventory_rows = await pool.fetch(
            """SELECT b.id, p.product_id, p.name, p.barcode, p.base_unit,
                      b.batch_number, b.expiry_date, b.current_quantity AS quantity,
                      COALESCE(NULLIF(b.mrp, 0), p.selling_price) AS selling_price
                 FROM stock_products p
                 JOIN batches b ON b.store_id = p.store_id AND b.product_id = p.product_id
                WHERE p.store_id = $1 AND p.barcode = $2
                  AND COALESCE(p.archived, FALSE) = FALSE
                  AND b.is_active = TRUE AND b.current_quantity > 0
                ORDER BY b.expiry_date NULLS LAST
                LIMIT 20""",
            scoped_store,
            code,
        )

    external: list[dict[str, Any]] = []
    cached = False
    if kind == "gtin" and catalog_row is None:
        cached_external = await _read_cache(pool, code)
        if cached_external is not None:
            external = cached_external
            cached = True
        else:
            external = await _external_lookup(code)
            if external:
                await _write_cache(pool, code, external)

    catalog = _catalog_item(catalog_row) if catalog_row is not None else None
    inventory = [_inventory_item(row) for row in inventory_rows]
    found = catalog is not None or bool(inventory) or bool(external)
    if catalog is not None:
        message = "Found in the master catalogue."
    elif inventory:
        message = "Found in your stock."
    elif external:
        message = "Found an external product record. Confirm the pack before saving."
    elif kind == "qr":
        message = "This QR payload is not a product GTIN. Enter the pack details manually."
    else:
        message = "No product record found. Enter the pack details manually."

    return {
        "barcode": code,
        "kind": kind,
        "found": found,
        "cached": cached,
        "catalog": catalog,
        "inventory": inventory,
        "external": external,
        "message": message,
    }
