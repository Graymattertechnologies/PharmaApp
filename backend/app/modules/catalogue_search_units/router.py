"""FastAPI router for Module 3: Medicine Catalogue, Search and Units."""

from typing import Any, List, Optional
from fastapi import APIRouter, HTTPException, Query, Request
from fastapi.security import HTTPAuthorizationCredentials

from app.common.deps import get_current_user
from app.common.store_scope import resolve_store_id
from app.modules.catalogue_search_units.shop_catalogue import ShopCatalogue

from app.modules.catalogue_search_units.schemas import (
    CreateMedicineResponse,
    MedicineCreate,
    MedicineOut,
    MedicineUpdate,
    UnitConversionRequest,
    UnitConversionResponse,
)
from app.modules.catalogue_search_units.service import (
    CatalogueError,
    CatalogueService,
    ConversionError,
    loose_unit_price,
    rank_medicines,
    packs_to_units,
    units_to_packs,
)

router = APIRouter(prefix="/products", tags=["Medicine Catalogue (Module 3)"])


def _get_service(request: Request) -> CatalogueService:
    return CatalogueService(db=getattr(request.app.state, "db", None))


async def _shop(request: Request) -> ShopCatalogue | None:
    """The signed-in shop's catalogue, which is its stock list.

    Requests without a sign-in (and tests without PostgreSQL) keep the shared
    catalogue below.
    """
    auth = request.headers.get("authorization") or ""
    if not auth.lower().startswith("bearer "):
        return None
    db: Any = getattr(request.app.state, "db", None)
    pool = getattr(db, "pool", None) if db is not None else None
    if pool is None or not callable(getattr(pool, "acquire", None)):
        return None
    creds = HTTPAuthorizationCredentials(scheme="Bearer", credentials=auth[7:].strip())
    user = await get_current_user(request, creds)
    requested = request.query_params.get("storeId")
    if user.get("role") != "SHOP_OWNER" and not requested:
        return None
    store_id = await resolve_store_id(db, user, requested)
    return ShopCatalogue(db, store_id)


@router.post("", response_model=CreateMedicineResponse, status_code=201)
async def create_medicine(body: MedicineCreate, request: Request):
    shop = await _shop(request)
    if shop is not None:
        return await shop.create(body.model_dump())
    service = _get_service(request)
    try:
        data = body.model_dump()
        result = await service.create_medicine(data)
        return result
    except CatalogueError as e:
        raise HTTPException(status_code=422, detail=str(e))
    except ConversionError as e:
        raise HTTPException(status_code=422, detail=str(e))


@router.get("", response_model=List[MedicineOut])
async def list_medicines(
    request: Request,
    status: str = Query(default="active", description="Filter by status: active, inactive, all"),
    scope: Optional[str] = Query(default=None, description="Catalogue scope"),
    category: Optional[str] = Query(default=None, description="Filter by category"),
    form: Optional[str] = Query(default=None, description="Filter by form"),
    limit: int = Query(default=100, ge=1, le=200),
):
    shop = await _shop(request)
    if shop is not None:
        return (await shop.list(status=status, category=category, form=form))[:limit]
    service = _get_service(request)
    docs = await service.list_medicines(status=status, scope=scope, category=category, form=form, limit=limit)
    return docs


@router.get("/search", response_model=List[MedicineOut])
async def search_medicines(
    request: Request,
    q: Optional[str] = Query(default=None, description="Search by name, generic name, product ID or manufacturer"),
    status: str = Query(default="active"),
    scope: Optional[str] = Query(default=None),
    category: Optional[str] = Query(default=None),
    form: Optional[str] = Query(default=None),
    limit: int = Query(default=50, ge=1, le=100),
):
    shop = await _shop(request)
    if shop is not None:
        meds = await shop.list(status=status, category=category, form=form)
        if q and q.strip():
            meds = rank_medicines(meds, q)
        return meds[:limit]
    service = _get_service(request)
    return await service.search_medicines(query=q, status=status, scope=scope, category=category, form=form, limit=limit)


@router.post("/convert", response_model=UnitConversionResponse)
async def convert_units(body: UnitConversionRequest):
    """Utility endpoint for other modules (POS, PO, Sales Scanning) to convert packs and units."""
    try:
        if body.from_unit.lower() == "pack":
            converted = packs_to_units(body.quantity, body.factor)
            price_each = float(loose_unit_price(body.pack_price, body.factor)) if body.pack_price else None
            return UnitConversionResponse(
                input_quantity=body.quantity,
                converted_quantity=converted,
                packs=body.quantity,
                loose_units=converted,
                loose_unit_price=price_each,
                summary_text=f"{body.quantity} packs = {converted} base units (factor: {body.factor})",
            )
        else:
            packs, remainder = units_to_packs(body.quantity, body.factor)
            price_each = float(loose_unit_price(body.pack_price, body.factor)) if body.pack_price else None
            summary = f"{packs} packs + {remainder} loose units" if remainder else f"{packs} packs"
            return UnitConversionResponse(
                input_quantity=body.quantity,
                converted_quantity=packs,
                packs=packs,
                loose_units=remainder,
                loose_unit_price=price_each,
                summary_text=summary,
            )
    except ConversionError as e:
        raise HTTPException(status_code=422, detail=str(e))


@router.get("/{product_id}", response_model=MedicineOut)
async def get_medicine_detail(product_id: str, request: Request):
    shop = await _shop(request)
    if shop is not None:
        med = await shop.get(product_id)
    else:
        med = await _get_service(request).get_medicine(product_id)
    if not med:
        raise HTTPException(status_code=404, detail="Medicine not found.")
    return med


@router.patch("/{product_id}", response_model=MedicineOut)
@router.put("/{product_id}", response_model=MedicineOut)
async def update_medicine(product_id: str, body: MedicineUpdate, request: Request):
    shop = await _shop(request)
    if shop is not None:
        return await shop.update(product_id, body.model_dump(exclude_unset=True))
    service = _get_service(request)
    try:
        changes = body.model_dump(exclude_unset=True)
        return await service.update_medicine(product_id, changes)
    except CatalogueError as e:
        raise HTTPException(status_code=422, detail=str(e))
    except ConversionError as e:
        raise HTTPException(status_code=422, detail=str(e))


@router.post("/{product_id}/deactivate", response_model=MedicineOut)
async def deactivate_medicine(product_id: str, request: Request):
    shop = await _shop(request)
    if shop is not None:
        return await shop.set_active(product_id, False)
    service = _get_service(request)
    return await service.deactivate_medicine(product_id)


@router.post("/{product_id}/reactivate", response_model=MedicineOut)
async def reactivate_medicine(product_id: str, request: Request):
    shop = await _shop(request)
    if shop is None:
        raise HTTPException(status_code=400, detail="Sign in to a shop to reactivate a medicine.")
    return await shop.set_active(product_id, True)
