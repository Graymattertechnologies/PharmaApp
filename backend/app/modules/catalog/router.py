"""Master catalogue routes (from PR #15), mounted at /api/catalog."""

import csv
import io
from typing import Any

from fastapi import APIRouter, Depends, Query, Request, Response

from app.common.deps import get_current_user, get_db
from app.common.store_scope import resolve_store_id
from app.core.errors import ApiError
from app.db.serialize import serialize
from app.modules.audit import service as audit
from app.modules.catalog import master, service
from app.modules.catalog.schemas import CatalogImportIn, CatalogItemIn, CatalogItemPatch

router = APIRouter(prefix="/catalog", tags=["Master catalogue"])


def _require_admin(user: dict[str, Any]) -> None:
    if user.get("role") != "SUPER_ADMIN":
        raise ApiError(403, "FORBIDDEN", "Only the super admin can manage the catalogue")


async def _optional_store(db: Any, user: dict[str, Any], store_id: str | None) -> str | None:
    """The shop to mark "already added" against; none for an admin browsing."""
    try:
        return await resolve_store_id(db, user, store_id)
    except ApiError:
        return None


@router.get("/summary")
async def summary(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    await service.ensure_seeded(db)
    total = await service.count_items(db)
    return serialize({"total": total, "sourceRows": master.total()})


@router.get("/categories")
async def list_categories(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    return serialize({"categories": await service.list_categories(db)})


@router.get("/items")
async def list_items(
    category: str | None = Query(default=None, max_length=80),
    search: str | None = Query(default=None, max_length=80),
    includeInactive: bool = Query(default=False),
    storeId: str | None = Query(default=None, max_length=64),
    offset: int = Query(default=0, ge=0),
    limit: int = Query(default=50, ge=1, le=200),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    if includeInactive:
        _require_admin(user)
    store_id = await _optional_store(db, user, storeId)
    items = await service.list_items(
        db,
        category=category,
        search=search,
        include_inactive=includeInactive,
        limit=limit,
        offset=offset,
        store_id=store_id,
    )
    total = await service.count_items(
        db, category=category, search=search, include_inactive=includeInactive
    )
    return serialize({"items": items, "total": total, "limit": limit, "offset": offset})


@router.get("/items/{item_id}")
async def get_item(
    item_id: str,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    return serialize({"item": await service.find_item(db, item_id)})


@router.post("/import", status_code=201)
async def import_items(
    payload: CatalogImportIn,
    request: Request,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    """Add master products to the shop's own medicines list (no stock yet)."""
    store_id = await resolve_store_id(db, user, payload.storeId)
    result = await service.import_items(
        db, store_id, str(user["sub"]), payload.itemIds, shop_db=request.app.state.db
    )
    await audit.record(
        db,
        actor_user_id=str(user["sub"]),
        actor_role=str(user.get("role") or "SHOP_OWNER"),
        store_id=store_id,
        action="owner.catalog.import",
        target_type="catalog_item",
        target_id=",".join(payload.itemIds[:5]),
        result="SUCCESS",
    )
    return serialize(result)


# The most rows one download holds. The whole catalogue is about 2.5 lakh
# products, far too big for a phone; narrow it by category or search.
EXPORT_MAX_ROWS = 5000
_EXPORT_PAGE = 200


@router.get("/export")
async def export_catalog(
    category: str | None = Query(default=None, max_length=80),
    search: str | None = Query(default=None, max_length=120),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Response:
    """The medicines matching the catalogue screen's category and search, as CSV.

    Holds at most EXPORT_MAX_ROWS rows. X-Total-Count says how many matched,
    so the app can say when the file holds only the first part.
    """
    await service.ensure_seeded(db)
    total = await service.count_items(db, category=category, search=search)
    items: list[dict[str, Any]] = []
    while len(items) < min(total, EXPORT_MAX_ROWS):
        page = await service.list_items(
            db, category=category, search=search, limit=_EXPORT_PAGE, offset=len(items)
        )
        if not page:
            break
        items.extend(page[: EXPORT_MAX_ROWS - len(items)])
    buffer = io.StringIO()
    # Excel reads the file as UTF-8 (rupee sign, Indian-language names) only
    # with this mark at the start.
    buffer.write("\ufeff")
    writer = csv.writer(buffer)
    writer.writerow(["Name", "Category", "Barcode", "MRP", "Manufacturer", "Composition", "Form"])
    for item in items:
        writer.writerow(
            [
                item["name"],
                item["category"],
                item["barcode"],
                item["defaultPrice"],
                item["manufacturer"],
                item["composition"],
                item["dosageForm"],
            ]
        )
    return Response(
        content=buffer.getvalue(),
        media_type="text/csv",
        headers={
            "Content-Disposition": 'attachment; filename="catalogue.csv"',
            "X-Total-Count": str(total),
            "Access-Control-Expose-Headers": "X-Total-Count",
        },
    )


@router.post("/items", status_code=201)
async def create_item(
    payload: CatalogItemIn,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    _require_admin(user)
    item = await service.create_item(db, payload.model_dump(), str(user["sub"]))
    return serialize({"item": item})


@router.patch("/items/{item_id}")
async def update_item(
    item_id: str,
    payload: CatalogItemPatch,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    _require_admin(user)
    item = await service.update_item(db, item_id, payload.model_dump(exclude_unset=True))
    return serialize({"item": item})


@router.delete("/items/{item_id}")
async def deactivate_item(
    item_id: str,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    _require_admin(user)
    item = await service.deactivate_item(db, item_id)
    return serialize({"item": item, "message": "Catalogue item disabled"})
