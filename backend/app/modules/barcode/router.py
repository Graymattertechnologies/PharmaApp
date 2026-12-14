from typing import Any

from fastapi import APIRouter, Depends, Query

from app.common.deps import get_current_user, get_db
from app.db.serialize import serialize
from app.modules.barcode import service

router = APIRouter(prefix="/barcode", tags=["Barcode lookup"])


@router.get("/lookup")
async def lookup(
    code: str = Query(min_length=1, max_length=160),
    storeId: str | None = Query(default=None, max_length=64),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    role = str(user.get("role") or "")
    if role not in ("SHOP_OWNER", "SUPER_ADMIN"):
        from app.core.errors import ApiError

        raise ApiError(403, "FORBIDDEN_ROLE", "Only shop staff can look up stock barcodes")
    return serialize(await service.lookup(db, user, code, storeId))
