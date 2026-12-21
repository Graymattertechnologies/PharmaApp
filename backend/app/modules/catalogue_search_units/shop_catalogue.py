"""The catalogue as a view of the shop's single stock list.

When a signed-in shop opens the Medicines catalogue, the list *is* the shop's
stock list (``stock_products`` + ``batches``): the same medicines, the same
stock and the same low-stock rule as Home, Low stock and Stock & batches.

Catalogue-only details (generic name, maker, strength, form, category and pack
size) are kept per shop medicine in the ``shop_catalogue`` document collection.
Medicines that have none yet borrow them from a matching entry of the shared
catalogue (``products``), matched by name and strength.
"""

from __future__ import annotations

import re
from datetime import date, datetime, timezone
from typing import Any, Optional

from fastapi import HTTPException

from app.modules.plans.service import check_medicine_limit
from app.modules.stock import core as stock

DETAILS = "shop_catalogue"
_UNIT_WORDS = {"mg", "ml", "g", "gm", "mcg", "iu", "kg", "l", "tab", "tabs", "tablet", "tablets", "cap", "caps"}


def _tokens(text: Any) -> frozenset[str]:
    """Name words with numbers split from units: 'Dolo 650mg' -> {dolo, 650}."""
    raw = re.findall(r"[a-z]+|\d+(?:\.\d+)?", str(text or "").lower())
    out = set()
    for t in raw:
        if t in _UNIT_WORDS:
            continue
        if re.fullmatch(r"\d+\.0+", t):
            t = t.split(".")[0]
        out.add(t)
    return frozenset(out)


def _strength_text(value: Any, unit: Any) -> str:
    if value in (None, ""):
        return ""
    try:
        num = float(value)
        shown = f"{num:g}"
    except (TypeError, ValueError):
        shown = str(value)
    return f"{shown}{(unit or '').strip()}"


def stock_name(brand_name: str, strength_value: Any = None, strength_unit: Any = None) -> str:
    """Name used on bills and the stock list: brand plus strength when missing."""
    brand = (brand_name or "").strip()
    strength = _strength_text(strength_value, strength_unit)
    if strength:
        number = strength.rstrip("%").rstrip("abcdefghijklmnopqrstuvwxyz")
        if number and number not in _tokens(brand):
            return f"{brand} {strength}"
    return brand


def _shared_match(name: str, shared: list[dict]) -> dict | None:
    wanted = _tokens(name)
    if not wanted:
        return None
    for doc in shared:
        if doc.get("status", "active") != "active":
            continue
        have = set(_tokens(doc.get("brand_name")))
        if doc.get("strength_value") not in (None, ""):
            have |= _tokens(_strength_text(doc.get("strength_value"), ""))
        if have == wanted:
            return doc
    return None


async def _rows(conn: Any, store_id: str, product_id: str | None = None) -> list[dict]:
    args: list[Any] = [store_id, stock.DEFAULT_REORDER_LEVEL]
    where = ""
    if product_id:
        args.append(product_id)
        where = " WHERE lower(ids.product_id) = lower($3)"
    products = await conn.fetch(
        f"""WITH ids AS (
                SELECT product_id FROM stock_products WHERE store_id = $1
                UNION SELECT DISTINCT product_id FROM batches WHERE store_id = $1
            )
            SELECT ids.product_id,
                   COALESCE(p.name, ids.product_id) AS name,
                   COALESCE(p.base_unit, 'TABLET') AS base_unit,
                   COALESCE(p.archived, FALSE) AS archived,
                   COALESCE(p.selling_price, 0) AS selling_price,
                   COALESCE(t.reorder_point, $2) AS reorder_level,
                   p.created_at, p.updated_at
              FROM ids
              LEFT JOIN stock_products p ON p.store_id = $1 AND p.product_id = ids.product_id
              LEFT JOIN inventory_thresholds t ON t.store_id = $1 AND t.product_id = ids.product_id
            {where}
             ORDER BY lower(COALESCE(p.name, ids.product_id))""",
        *args,
    )
    batches = await conn.fetch(
        """SELECT product_id, batch_number, expiry_date, current_quantity
             FROM batches WHERE store_id = $1 AND is_active = TRUE
            ORDER BY expiry_date""",
        store_id,
    )
    today = datetime.now(timezone.utc).date()
    by_product: dict[str, list[dict]] = {}
    for b in batches:
        by_product.setdefault(b["product_id"], []).append(dict(b))
    out = []
    for p in products:
        row = dict(p)
        lines = by_product.get(row["product_id"], [])
        # Same rule as Home and the Low stock page: only unexpired stock can be sold.
        sellable = sum(float(b["current_quantity"]) for b in lines if b["expiry_date"] > today)
        row["stocked"] = bool(lines)
        row["current_stock"] = int(sellable)
        row["batches"] = [
            {
                "batch_number": b["batch_number"],
                "expiry_date": b["expiry_date"].isoformat() if isinstance(b["expiry_date"], date) else str(b["expiry_date"]),
                "quantity": int(float(b["current_quantity"])),
            }
            for b in lines
            if float(b["current_quantity"]) > 0
        ]
        out.append(row)
    return out


# Form implied by the unit stock is counted in, for medicines with no saved form.
_FORM_BY_UNIT = {
    "capsule": "capsule", "bottle": "syrup", "ml": "syrup", "vial": "injection", "ampoule": "injection",
    "tube": "cream_gel", "gm": "cream_gel", "sachet": "powder",
}


def form_for_unit(unit: str | None) -> str:
    return _FORM_BY_UNIT.get((unit or "").strip().lower(), "tablet")


def _to_out(row: dict, details: dict | None, shared: dict | None) -> dict:
    info = details or shared or {}
    # The stock list's unit is what stock is counted in, so it wins.
    base_unit = (row.get("base_unit") or info.get("base_unit") or "tablet").lower()
    iso = lambda v: v.isoformat() if isinstance(v, datetime) else v  # noqa: E731
    return {
        "id": row["product_id"],
        "catalogue_scope": "shop",
        "brand_name": row["name"],
        "generic_name": info.get("generic_name"),
        "manufacturer": info.get("manufacturer"),
        "strength_value": info.get("strength_value"),
        "strength_unit": info.get("strength_unit"),
        "form": info.get("form") or form_for_unit(base_unit),
        "category": info.get("category") or "medicine",
        "base_unit": base_unit,
        "status": "inactive" if row["archived"] else "active",
        "unit_conversions": info.get("unit_conversions") or [],
        "current_stock": row["current_stock"],
        "low_stock_threshold": int(float(row["reorder_level"] or 0)),
        "stocked": row["stocked"],
        "selling_price": float(row.get("selling_price") or 0),
        "batches": row["batches"],
        "created_at": iso(row.get("created_at")),
        "updated_at": iso(row.get("updated_at")),
    }


class ShopCatalogue:
    def __init__(self, db: Any, store_id: str):
        self.db = db
        self.store_id = store_id
        self.pool = stock.pool_of(db)

    async def _details(self) -> dict[str, dict]:
        docs = await self.db[DETAILS].find({"store_id": self.store_id}).to_list(None)
        return {d["product_id"]: d for d in docs if d.get("product_id")}

    async def _shared(self) -> list[dict]:
        return await self.db["products"].find({}).to_list(None)

    async def list(self, status: str = "active", category: str | None = None, form: str | None = None) -> list[dict]:
        async with self.pool.acquire() as conn:
            rows = await _rows(conn, self.store_id)
        details = await self._details()
        shared = await self._shared()
        out = []
        for row in rows:
            med = _to_out(row, details.get(row["product_id"]), _shared_match(row["name"], shared))
            if status != "all" and med["status"] != status:
                continue
            if category and med["category"] != category:
                continue
            if form and med["form"] != form:
                continue
            out.append(med)
        return out

    async def get(self, product_id: str) -> Optional[dict]:
        async with self.pool.acquire() as conn:
            rows = await _rows(conn, self.store_id, product_id)
        if not rows:
            return None
        row = rows[0]
        details = await self.db[DETAILS].find_one({"store_id": self.store_id, "product_id": row["product_id"]})
        shared = None if details else _shared_match(row["name"], await self._shared())
        return _to_out(row, details, shared)

    async def _check_unique(self, name: str, exclude: str | None = None) -> None:
        for med in await self.list(status="active"):
            if med["id"] != exclude and med["brand_name"].strip().lower() == name.strip().lower():
                raise HTTPException(status_code=409, detail=f"{name} is already in your medicines.")

    async def _save_details(self, product_id: str, data: dict) -> None:
        keys = ("generic_name", "manufacturer", "strength_value", "strength_unit", "form", "category", "base_unit", "unit_conversions")
        fields = {k: data[k] for k in keys if k in data}
        fields["unit_conversions"] = [
            c if isinstance(c, dict) else dict(c) for c in fields.get("unit_conversions") or []
        ] if "unit_conversions" in fields else None
        if fields["unit_conversions"] is None:
            fields.pop("unit_conversions")
        await self.db[DETAILS].update_one(
            {"store_id": self.store_id, "product_id": product_id},
            {"$set": {
                **fields,
                "id": f"{self.store_id}:{product_id}",
                "store_id": self.store_id,
                "product_id": product_id,
                "updated_at": datetime.now(timezone.utc).isoformat(),
            }},
            upsert=True,
        )

    async def create(self, data: dict) -> dict:
        name = stock_name(data["brand_name"], data.get("strength_value"), data.get("strength_unit"))
        await self._check_unique(name)
        async with self.pool.acquire() as conn:
            async with conn.transaction():
                pid = await stock.ensure_product(
                    conn,
                    self.store_id,
                    name=name,
                    base_unit=data.get("base_unit") or "TABLET",
                    reorder_level=data.get("low_stock_threshold"),
                )
        await self._save_details(pid, data)
        return {"id": pid, "brand_name": name, "warnings": []}

    async def update(self, product_id: str, changes: dict) -> dict:
        current = await self.get(product_id)
        if current is None:
            raise HTTPException(status_code=404, detail="Medicine not found.")
        pid = current["id"]
        if {"brand_name", "strength_value", "strength_unit"} & changes.keys():
            brand = changes.get("brand_name") or current["brand_name"]
            name = stock_name(
                brand,
                changes.get("strength_value", current.get("strength_value")),
                changes.get("strength_unit", current.get("strength_unit")),
            )
            await self._check_unique(name, exclude=pid)
            async with self.pool.acquire() as conn:
                await conn.execute(
                    "UPDATE stock_products SET name = $3, updated_at = now() WHERE store_id = $1 AND product_id = $2",
                    self.store_id, pid, name[:160],
                )
        if changes.get("low_stock_threshold") is not None:
            async with self.pool.acquire() as conn:
                await stock.set_reorder_level(conn, self.store_id, pid, int(changes["low_stock_threshold"]))
        if changes.get("base_unit"):
            async with self.pool.acquire() as conn:
                await conn.execute(
                    "UPDATE stock_products SET base_unit = $3, updated_at = now() WHERE store_id = $1 AND product_id = $2",
                    self.store_id, pid, str(changes["base_unit"]).upper(),
                )
                # Its batches are counted in the same unit.
                await conn.execute(
                    "UPDATE batches SET base_unit = $3, updated_at = now() WHERE store_id = $1 AND product_id = $2",
                    self.store_id, pid, str(changes["base_unit"]).upper(),
                )
        # Keep details borrowed from the shared catalogue when only some fields change.
        merged = {k: current.get(k) for k in ("generic_name", "manufacturer", "strength_value", "strength_unit", "form", "category", "base_unit", "unit_conversions")}
        merged.update(changes)
        await self._save_details(pid, merged)
        return await self.get(pid)  # type: ignore[return-value]

    async def set_active(self, product_id: str, active: bool) -> dict:
        current = await self.get(product_id)
        if current is None:
            raise HTTPException(status_code=404, detail="Medicine not found.")
        async with self.pool.acquire() as conn:
            if active and not await conn.fetchval(
                "SELECT EXISTS(SELECT 1 FROM stock_products WHERE store_id = $1 AND product_id = $2 AND NOT archived)",
                self.store_id, current["id"],
            ):
                await check_medicine_limit(conn, self.store_id)
            await conn.execute(
                """INSERT INTO stock_products (store_id, product_id, name, base_unit, selling_price, archived, created_at, updated_at)
                   VALUES ($1, $2, $3, $4, 0, $5, now(), now())
                   ON CONFLICT (store_id, product_id) DO UPDATE SET archived = $5, updated_at = now()""",
                self.store_id, current["id"], current["brand_name"], current["base_unit"].upper(), not active,
            )
        return await self.get(current["id"])  # type: ignore[return-value]
