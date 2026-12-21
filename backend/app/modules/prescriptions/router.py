from typing import Any

from fastapi import APIRouter, Depends

from app.common.deps import get_current_user, get_db
from app.core.errors import ApiError
from app.db.serialize import serialize
from app.modules.prescriptions import service

router = APIRouter(prefix="/prescriptions", tags=["Prescriptions"])



async def _resolve_shop_id(
    user: dict[str, Any], shop_id: str | None, requested: str | None = None
) -> str:
    """Owners only ever see their own shop; admins must name the shop."""
    if user.get("role") != "SUPER_ADMIN":
        own = str(user.get("storeId") or "")
        if shop_id and own and shop_id != own:
            raise ApiError(400, "SHOP_SCOPE_MISMATCH", "Shop scope mismatch")
        if not own:
            raise ApiError(400, "SHOP_ID_REQUIRED", "shopId is required")
        return own
    resolved = str(requested or shop_id or user.get("storeId") or "")
    if not resolved:
        raise ApiError(400, "SHOP_ID_REQUIRED", "shopId is required")
    return resolved


@router.get("")
async def list_prescriptions(
    shopId: str | None = None,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    shop_id = await _resolve_shop_id(user, shopId)
    return serialize(await service.find_by_shop(db, shop_id))


