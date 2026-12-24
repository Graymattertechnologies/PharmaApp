import asyncio
from contextlib import asynccontextmanager
import logging
from typing import Any

from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.api.router import api_router
from app.common.error_handlers import register_error_handlers
from app.core.config import get_settings
from app.core.database import close_database_engine, get_async_engine, ping_database
from app.core.errors import AppError, install_error_handlers
from app.db.postgres import (
    PostgresDatabase,
    close_postgres_pool,
    create_engine_and_sessionmaker,
    create_postgres_database,
    create_postgres_pool,
    database_name,
    create_pg_pool,
    close_pg_pool,
)
from app.modules.catalogue_search_units.service import SeedCatalogueService
from app.modules.notifications import jobs as alert_jobs
from app.modules.notifications.service import ensure_tables as ensure_notification_tables
from app.modules.plans.service import ensure_plan_table
from app.modules.purchase_invoice_scanning.bill_store import ensure_bill_tables
from app.modules.customers_refills_prescriptions.dependencies import (
    ApiError as Group3ApiError,
    api_error_handler as group3_api_error_handler,
)

settings = get_settings()
logger = logging.getLogger("pharmacy.api")
database_backend = settings.normalized_database_backend

allow_methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]
allow_headers = [
    "Authorization",
    "Content-Type",
    "Idempotency-Key",
    "If-None-Match",
    "X-Request-Id",
    "X-User-Id",
    "X-User-Role",
    "X-Store-Id",
    "X-Acting-Store",
    "X-Store-Ids",
    "X-Store-Role",
    "X-Store-Name",
]


@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.postgres: PostgresDatabase | None = None
    app.state.pg_pool = None
    app.state.db_engine = None
    app.state.db = None
    app.state.sql_engine = None
    app.state.sql_sessionmaker = None
    app.state.database_backend = database_backend
    app.state.settings = settings
    app.state.catalogue_service = SeedCatalogueService()
    app.state.store_access_provider = None
    app.state.inventory_service = None
    app.state.notification_service = None

    alert_task: asyncio.Task[None] | None = None
    if settings.asyncpg_url.strip():
        try:
            app.state.postgres = await create_postgres_database(settings.asyncpg_url)
            app.state.db = app.state.postgres
        except Exception as e:
            logger.warning("Could not connect to PostgreSQL document store: %s. Running in durable fallback mode.", e)
            app.state.postgres = None

    if settings.effective_database_url.strip():
        try:
            app.state.pg_pool = await create_postgres_pool()
        except Exception:
            logger.exception("Could not connect to PostgreSQL pool")
        if app.state.pg_pool is not None:
            try:
                await ensure_plan_table(app.state.pg_pool)
            except Exception:
                logger.exception("Could not set up the plans table")
            try:
                await ensure_notification_tables(app.state.pg_pool)
                if settings.alert_jobs_enabled:
                    alert_task = asyncio.create_task(alert_jobs.run_forever(app.state.pg_pool))
            except Exception:
                logger.exception("Could not set up alerts")
        try:
            app.state.db_engine = get_async_engine(settings.sqlalchemy_database_url)
        except Exception:
            logger.exception("Could not initialize SQLAlchemy engine")
        try:
            engine, sessionmaker = create_engine_and_sessionmaker(settings.effective_database_url)
            app.state.sql_engine = engine
            app.state.sql_sessionmaker = sessionmaker
        except Exception:
            logger.exception("Could not initialize Group 3 SQLAlchemy engine")
        try:
            # Initialize psycopg pool for Module 4 (Purchase Invoice Scanning & Inward)
            app.state.m4_pg_pool = await create_pg_pool(settings.effective_database_url)
            # If app.state.pg_pool is None or not set, assign m4_pg_pool so Module 4 helper can find it
            if not getattr(app.state, "pg_pool", None):
                app.state.pg_pool = app.state.m4_pg_pool
        except Exception as exc:
            logger.warning("Could not initialize Module 4 psycopg pool: %s", exc)
        if getattr(app.state, "m4_pg_pool", None) is not None:
            try:
                await ensure_bill_tables(app.state.m4_pg_pool)
            except Exception:
                logger.exception("Could not set up the supplier bill checks")
    else:
        logger.error(
            "DATABASE_URL is not configured; database routes will return 503"
        )

    try:
        yield
    finally:
        if alert_task is not None:
            alert_task.cancel()
            await asyncio.gather(alert_task, return_exceptions=True)
        if getattr(app.state, "postgres", None) is not None:
            await app.state.postgres.close()
            app.state.postgres = None
        app.state.db = None
        if getattr(app.state, "sql_engine", None) is not None:
            await app.state.sql_engine.dispose()
        if getattr(app.state, "m4_pg_pool", None) is not None:
            await close_pg_pool(app.state.m4_pg_pool)
        await close_postgres_pool()
        await close_database_engine()


app = FastAPI(title=settings.app_name, version="0.1.0", lifespan=lifespan)
register_error_handlers(app)
install_error_handlers(app)
app.add_exception_handler(Group3ApiError, group3_api_error_handler)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.parsed_cors_origins,
    allow_origin_regex=settings.dev_cors_origin_regex if settings.is_dev else None,
    allow_credentials=True,
    allow_methods=allow_methods,
    allow_headers=allow_headers,
)


@app.exception_handler(AppError)
async def handle_app_error(_: Request, exc: AppError) -> JSONResponse:
    return JSONResponse(status_code=exc.status_code, content=exc.to_dict())


@app.get("/health", tags=["System"])
async def health() -> dict[str, str]:
    return {"status": "ok"}


@app.get(settings.api_v1_prefix, tags=["System"])
async def api_root() -> dict[str, str]:
    """Human-friendly landing response for the versioned API prefix."""
    return {
        "name": settings.app_name,
        "version": "v1",
        "status": "ok",
        "docs": "/docs",
        "health": "/health",
        "readiness": "/ready",
    }


@app.get("/ready", tags=["System"])
async def ready() -> dict[str, Any]:
    pool = getattr(app.state, "pg_pool", None)
    engine = getattr(app.state, "db_engine", None)
    sql_engine = getattr(app.state, "sql_engine", None)
    postgres_db = getattr(app.state, "postgres", None)

    if pool is None and engine is None and sql_engine is None and postgres_db is None:
        code = (
            "DATABASE_NOT_CONFIGURED"
            if not settings.effective_database_url.strip()
            else "DATABASE_UNAVAILABLE"
        )
        raise HTTPException(
            status_code=503,
            detail={
                "code": code,
                "message": "PostgreSQL is not connected. Configure DATABASE_URL and start PostgreSQL.",
            },
        )

    if postgres_db is not None:
        try:
            await postgres_db.ping()
            return {"status": "ready", "database": "PostgreSQL"}
        except Exception:
            logger.exception("PostgreSQL document store readiness check failed")

    if pool is not None:
        try:
            async with pool.acquire() as connection:
                await connection.fetchval("SELECT 1")
            return {
                "status": "ready",
                "database": database_name(settings.effective_database_url),
            }
        except Exception:
            logger.exception("PostgreSQL pool readiness check failed")

    if engine is not None:
        health_info = await ping_database(engine)
        if health_info.get("status") == "healthy":
            return {"status": "ready", "database": "postgresql"}

    if sql_engine is not None:
        try:
            from sqlalchemy import text

            async with sql_engine.connect() as connection:
                await connection.execute(text("SELECT 1"))
            return {"status": "ready", "database": "postgresql"}
        except Exception:
            logger.exception("SQLAlchemy engine readiness check failed")

    raise HTTPException(
        status_code=503,
        detail={
            "code": "DATABASE_UNAVAILABLE",
            "message": "PostgreSQL readiness check failed.",
        },
    )


# Mount routes under /, /api, and /api/v1 for seamless cross-module and offline-sync compatibility
app.include_router(api_router)
if settings.api_prefix:
    app.include_router(api_router, prefix=settings.api_prefix)
if settings.api_v1_prefix and settings.api_v1_prefix != settings.api_prefix:
    app.include_router(api_router, prefix=settings.api_v1_prefix)
