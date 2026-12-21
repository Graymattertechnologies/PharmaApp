from typing import Any

from fastapi import APIRouter, Depends, Query

from app.common.deps import get_current_user, get_db
from app.common.store_scope import resolve_store_id
from app.db.serialize import serialize
from app.modules.customers import service

router = APIRouter(prefix="/customers", tags=["Customers"])


@router.get("")
async def list_customers(
    storeId: str | None = Query(default=None),
    search: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return serialize({"items": await service.list_customers(db, store_id, search)})


@router.get("/{customer_id}")
async def get_customer(
    customer_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return serialize(await service.customer_detail(db, store_id, customer_id))


