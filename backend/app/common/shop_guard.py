"""One sign-in and shop check for every address that works on a shop's data.

Attached to the routers in ``app/api/router.py``. A shop owner reaches only their
own shop; a Super Admin reaches any real shop. The result is left on
``request.state`` so the modules stop trusting ``X-User-Id`` / ``X-Store-Id``
style headers, which anyone can type.
"""

from typing import Any

from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials

from app.common.deps import bearer_scheme, get_current_user
from app.core.config import get_settings
from app.core.errors import ApiError


async def require_shop_access(
    request: Request,
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
) -> None:
    pool = getattr(request.app.state, "pg_pool", None)
    if pool is None and get_settings().is_dev:
        return  # unit tests and tools without a database: nobody can sign in

    user: dict[str, Any] = await get_current_user(request, credentials)
    own = str(user.get("storeId") or "")
    is_admin = user.get("role") == "SUPER_ADMIN"
    asked = {
        str(value)
        for value in (
            request.path_params.get("store_id"),
            request.query_params.get("store_id"),
            request.query_params.get("storeId"),
        )
        if value
    }
    for store_id in asked:
        if not is_admin:
            if store_id != own:
                raise ApiError(403, "SHOP_ACCESS_DENIED", "You cannot access another shop")
        elif not await pool.fetchval("SELECT 1 FROM shops WHERE id::text = $1", store_id):
            raise ApiError(404, "SHOP_NOT_FOUND", "Shop not found")

    store_id = next(iter(asked), own)
    request.state.signed_in = user
    request.state.shop_id = store_id
    # Shape read by app.common.auth (suppliers and purchase orders).
    request.state.user = {
        "user_id": str(user["sub"]),
        "username": str(user["sub"]),
        "store_id": store_id,
        "role": "superadmin" if is_admin else "owner",
        "is_admin": is_admin,
    }


async def require_chosen_shop(request: Request, _: None = Depends(require_shop_access)) -> str | None:
    """The shop to work on, for addresses without a shop in the path."""
    if getattr(request.state, "signed_in", None) is None:
        return None
    if not request.state.shop_id:
        raise ApiError(400, "SHOP_REQUIRED", "Choose a shop before continuing")
    return request.state.shop_id
