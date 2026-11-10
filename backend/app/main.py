from contextlib import asynccontextmanager
import logging
from typing import Any

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware

from app.api.router import api_router
from app.core.config import get_settings
from app.core.database import close_database_engine, get_async_engine, ping_database
from app.core.errors import install_error_handlers
from app.db.postgres import (
    close_postgres_pool,
    create_engine_and_sessionmaker,
    create_postgres_pool,
    database_name,
)
from app.modules.catalogue_search_units.service import SeedCatalogueService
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
    "X-User-Id",
    "X-Store-Id",
    "X-Store-Role",
    "X-Store-Name",
]


@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.pg_pool = None
    app.state.db_engine = None
    app.state.mongo_client = None
    app.state.db = None
    app.state.sql_engine = None
    app.state.sql_sessionmaker = None
    app.state.database_backend = database_backend
    app.state.settings = settings
    app.state.catalogue_service = SeedCatalogueService()
    app.state.store_access_provider = None
    app.state.inventory_service = None
    app.state.notification_service = None

    if settings.effective_database_url.strip():
        try:
            app.state.pg_pool = await create_postgres_pool()
        except Exception:
            logger.exception("Could not connect to PostgreSQL pool")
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
    else:
        logger.error(
            "DATABASE_URL is not configured; database routes will return 503"
        )

    try:
        yield
    finally:
        if getattr(app.state, "mongo_client", None) is not None:
            await app.state.mongo_client.close()
        if getattr(app.state, "sql_engine", None) is not None:
            await app.state.sql_engine.dispose()
        await close_postgres_pool()
        await close_database_engine()


app = FastAPI(title=settings.app_name, version="0.1.0", lifespan=lifespan)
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


@app.get("/health", tags=["System"])
async def health() -> dict[str, str]:
    return {"status": "ok"}


@app.get("/ready", tags=["System"])
async def ready() -> dict[str, Any]:
    pool = getattr(app.state, "pg_pool", None)
    engine = getattr(app.state, "db_engine", None)
    sql_engine = getattr(app.state, "sql_engine", None)

    if pool is None and engine is None and sql_engine is None:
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


# Mount routes under both /api and /api/v1 for seamless cross-module compatibility
app.include_router(api_router, prefix=settings.api_prefix)
if settings.api_v1_prefix != settings.api_prefix:
    app.include_router(api_router, prefix=settings.api_v1_prefix)
