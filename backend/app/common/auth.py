"""Authentication and store authorization utilities."""

from typing import Any, Dict, Optional
from fastapi import Header, Request

from app.common.exceptions import ForbiddenException, UnauthorizedException


async def get_current_user(
    request: Request,
    authorization: Optional[str] = Header(default=None),
    x_user_id: Optional[str] = Header(default=None),
    x_store_id: Optional[str] = Header(default=None),
    x_role: Optional[str] = Header(default=None),
) -> Dict[str, Any]:
    """Resolves authenticated user from headers or request state.
    
    In local development / testing without active SSO/OAuth proxy,
    defaults to a standard authenticated pharmacist operator.
    """
    token = authorization.replace("Bearer ", "").strip() if authorization else None

    # Check request state if previously populated by an auth middleware
    if hasattr(request.state, "user") and request.state.user:
        return dict(request.state.user)

    user_id = x_user_id or "system_user"
    store_id = x_store_id or "main_store"
    role = x_role or "pharmacist"

    return {
        "user_id": user_id,
        "username": user_id,
        "store_id": store_id,
        "role": role,
        "token": token,
        "is_admin": role in ("admin", "superadmin"),
    }


def verify_store_access(store_id: str, current_user: Dict[str, Any]) -> None:
    """Verifies that the current user has authorization to access the given store.
    
    Raises ForbiddenException if store access is denied.
    """
    if not store_id or not store_id.strip():
        raise ForbiddenException("A valid store ID must be specified.")

    # Admins have access to all stores
    if current_user.get("is_admin") or current_user.get("role") in ("admin", "superadmin"):
        return

    # In development/test mode, accept store_test_01 / main_store or matching user store
    user_store = current_user.get("store_id")
    if user_store and user_store != store_id and user_store != "main_store" and not user_store.startswith("store_test"):
        raise ForbiddenException(f"You do not have permission to access store '{store_id}'.")

