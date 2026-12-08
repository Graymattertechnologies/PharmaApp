"""FastAPI dependencies for this module.

Sign-in uses the app's real bearer token (M1). A shop owner may open only their own
shop; a super admin may open any shop. Without a bearer token, development builds
still accept the X-Dev-* headers so the module's own tests and tools keep working.
"""

from dataclasses import dataclass
from datetime import datetime

from fastapi import Depends, Path, Request
from fastapi.security import HTTPAuthorizationCredentials

from app.common.deps import get_current_user as get_signed_in_user

from app.core.config import Settings, get_settings

from .errors import ApiError
from .repository import InMemoryTaskStateRepo, PostgresTaskStateRepo, TaskStateRepo
from .service import IST
from .sources import TaskSource, make_default_sources, make_unavailable_sources


@dataclass
class CurrentUser:
    user_id: str
    role: str  # "owner" or "staff"
    store_ids: frozenset[str]
    all_stores: bool = False  # super admin


async def get_current_user(request: Request, settings: Settings = Depends(get_settings)) -> CurrentUser:
    """The signed-in user (bearer token), or the X-Dev-* headers in development."""
    auth = request.headers.get("authorization") or ""
    if auth.lower().startswith("bearer "):
        creds = HTTPAuthorizationCredentials(scheme="Bearer", credentials=auth[7:].strip())
        account = await get_signed_in_user(request, creds)
        role = str(account.get("role") or "")
        if role == "SUPER_ADMIN":
            return CurrentUser(user_id=str(account["sub"]), role="owner", store_ids=frozenset(), all_stores=True)
        store = str(account.get("storeId") or "")
        return CurrentUser(
            user_id=str(account["sub"]),
            role="owner" if role == "SHOP_OWNER" else "staff",
            store_ids=frozenset({store} if store else ()),
        )
    if not settings.is_dev:
        raise ApiError(401, "AUTH_NOT_CONFIGURED", "Sign-in is not available yet for this environment.")
    role = request.headers.get("X-Dev-Role", "owner")
    if role not in ("owner", "staff"):
        raise ApiError(403, "ROLE_FORBIDDEN", "Unknown role.")
    stores = request.headers.get("X-Dev-Stores", "demo-store")
    return CurrentUser(
        user_id=request.headers.get("X-Dev-User", "dev-user"),
        role=role,
        store_ids=frozenset(s.strip() for s in stores.split(",") if s.strip()),
    )


def require_store_access(
    store_id: str = Path(..., min_length=1, max_length=64),
    user: CurrentUser = Depends(get_current_user),
) -> CurrentUser:
    """Server-side check that the signed-in user may use this store. Never trust the URL alone.

    max_length=64 fits store IDs from the merged M1 store module, which uses
    UUID strings (36 characters).
    """
    if not user.all_stores and store_id not in user.store_ids:
        raise ApiError(403, "STORE_FORBIDDEN", "You do not have access to this store.")
    return user


def get_now() -> datetime:
    return datetime.now(IST)


def get_pool(request: Request):
    """The shared Postgres pool, or None when no database is configured."""
    return getattr(request.app.state, "pg_pool", None)


def get_sources(request: Request) -> list[TaskSource]:
    """Real Postgres sources when the pool is up; otherwise an empty list, which the
    service treats as every source unavailable - an honest state, never demo data."""
    pool = getattr(request.app.state, "pg_pool", None)
    if pool is None:
        return make_unavailable_sources()
    return make_default_sources(pool)


_memory_repo = InMemoryTaskStateRepo()


def get_repo(request: Request) -> TaskStateRepo:
    """Postgres when POSTGRES_URL is set, otherwise an in-memory store so local work still runs.

    The dashboard_task_state table must already exist: create it with `alembic upgrade head`.
    """
    pool = getattr(request.app.state, "pg_pool", None)
    if pool is None:
        return _memory_repo
    return PostgresTaskStateRepo(pool)
