from __future__ import annotations

from typing import Any

from fastapi import Depends, Request
from sqlalchemy.ext.asyncio import AsyncSession

from app.modules.customers_refills_prescriptions.domain import READ_ROLES, WRITE_ROLES
from app.modules.customers_refills_prescriptions.interfaces import (
    AuthContext,
    CatalogueService,
    InventoryService,
    LedgerEntry,
    NotificationService,
    StoreProfile,
    UdhaarService,
)
from app.modules.customers_refills_prescriptions.repository import DocumentRepository, Repository
from app.modules.customers_refills_prescriptions.postgres_repository import PostgresRepository
from app.db.postgres import get_db_session
from app.core.config import get_settings


class ApiError(Exception):
    def __init__(self, status_code: int, detail: str, code: str) -> None:
        self.status_code = status_code
        self.detail = detail
        self.code = code
        super().__init__(detail)


async def api_error_handler(request: Request, exc: ApiError) -> Any:
    from fastapi.responses import JSONResponse

    return JSONResponse(status_code=exc.status_code, content={"detail": exc.detail, "code": exc.code})


def get_repository(
    request: Request, session: AsyncSession | None = Depends(get_db_session)
) -> Repository:
    repo = getattr(request.app.state, "module8_repository", None)
    if repo is not None:
        return repo
    if getattr(request.app.state, "database_backend", "postgresql") == "postgresql":
        if session is None:
            raise ApiError(503, "PostgreSQL is not configured", "DATABASE_NOT_CONFIGURED")
        return PostgresRepository(session)
    db = getattr(request.app.state, "db", None)
    if db is None:
        raise ApiError(503, "PostgreSQL is not configured", "DATABASE_NOT_CONFIGURED")
    repo = DocumentRepository(db)
    request.app.state.module8_repository = repo
    return repo


async def require_store_access(store_id: str, request: Request) -> AuthContext:
    # Set by app.common.shop_guard, which has already checked the shop.
    signed_in = getattr(request.state, "signed_in", None)
    if signed_in is not None:
        return AuthContext(user_id=str(signed_in["sub"]), store_id=store_id, role="owner")
    provider = getattr(request.app.state, "store_access_provider", None)
    if provider is not None:
        context = await provider.authorize(
            store_id,
            request.headers.get("X-User-Id"),
            request.headers.get("Authorization"),
        )
        if context.store_id != store_id:
            raise ApiError(403, "You cannot access this store", "STORE_FORBIDDEN")
        return context
    settings = getattr(request.app.state, "settings", get_settings())
    if not settings.is_dev:
        raise ApiError(503, "Store authorization is not configured", "AUTHORIZATION_UNAVAILABLE")
    role = request.headers.get("X-Store-Role", "owner")
    user_id = request.headers.get("X-User-Id", "dev-user")
    return AuthContext(user_id=user_id, store_id=store_id, role=role)


def ensure_read(context: AuthContext) -> None:
    if context.role not in READ_ROLES:
        raise ApiError(403, "You do not have permission to view this store", "FORBIDDEN")


def ensure_write(context: AuthContext) -> None:
    if context.role not in WRITE_ROLES:
        raise ApiError(403, "You do not have permission to modify customers", "FORBIDDEN")


async def get_store_profile(store_id: str, request: Request) -> StoreProfile:
    provider = getattr(request.app.state, "store_access_provider", None)
    if provider is not None:
        profile = await provider.get_store_profile(store_id)
        if profile is None:
            raise ApiError(404, "Store not found", "STORE_NOT_FOUND")
        return profile
    pool = getattr(request.app.state, "pg_pool", None)
    if pool is not None:
        name = await pool.fetchval("SELECT shop_name FROM shops WHERE id::text = $1", store_id)
        if name is None:
            raise ApiError(404, "Store not found", "STORE_NOT_FOUND")
        return StoreProfile(store_id=store_id, name=name)
    name = request.headers.get("X-Store-Name", "Pharmacy")
    return StoreProfile(store_id=store_id, name=name)


def get_catalogue_service(request: Request) -> CatalogueService:
    service = getattr(request.app.state, "catalogue_service", None)
    if service is None:
        raise ApiError(503, "Catalogue module is not available", "CATALOGUE_UNAVAILABLE")
    return service


def get_inventory_service(request: Request) -> InventoryService:
    service = getattr(request.app.state, "inventory_service", None)
    if service is None:
        raise ApiError(503, "Inventory module is not available", "INVENTORY_UNAVAILABLE")
    return service


class _UnavailableUdhaarService:
    """Fallback used until Module 9 (Udhaar) is registered.

    Balance reads return zero so customer screens work standalone. Recording an
    opening balance genuinely needs the ledger, so that reports a clear 503.
    """

    async def get_outstanding_balance(self, store_id: str, customer_id: str) -> float:
        return 0.0

    async def create_opening_balance(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: float,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry:
        raise ApiError(
            503,
            "Udhaar module is not available; cannot record an opening balance",
            "UDHAAR_UNAVAILABLE",
        )


def get_udhaar_service(
    request: Request, session: AsyncSession | None = Depends(get_db_session)
) -> UdhaarService:
    service = getattr(request.app.state, "udhaar_service", None)
    if getattr(request.app.state, "database_backend", "postgresql") == "postgresql":
        if session is None:
            if getattr(request.app.state, "sql_sessionmaker", None) is None:
                return _UnavailableUdhaarService()
            raise ApiError(503, "PostgreSQL is not configured", "DATABASE_NOT_CONFIGURED")
        from app.modules.udhaar_credit_payments.postgres_service import PostgresUdhaarService

        return PostgresUdhaarService(session)
    if service is None:
        return _UnavailableUdhaarService()
    return service


def get_notification_service(request: Request) -> NotificationService:
    service = getattr(request.app.state, "notification_service", None)
    if service is None:
        raise ApiError(503, "WhatsApp module is not available", "NOTIFICATION_UNAVAILABLE")
    return service
