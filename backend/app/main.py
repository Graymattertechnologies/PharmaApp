import asyncio
from contextlib import asynccontextmanager
import logging
from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.api.v1.router import api_router
from app.core.config import get_settings
from app.core.errors import AppError
from app.db.postgres import PostgresDatabase, create_postgres_database

logger = logging.getLogger("pharmacy_app")
settings = get_settings()


@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.postgres: PostgresDatabase | None = None
    app.state.db = None
    if settings.postgres_dsn.strip():
        try:
            app.state.postgres = await create_postgres_database(settings.postgres_dsn)
            app.state.db = app.state.postgres
            logger.info("Connected to PostgreSQL successfully.")
        except Exception as e:
            logger.warning("Could not connect to PostgreSQL: %s. Running in durable fallback mode.", e)
            app.state.postgres = None
            app.state.db = None
    try:
        yield
    finally:
        if app.state.postgres is not None:
            await app.state.postgres.close()
            app.state.postgres = None
            app.state.db = None


app = FastAPI(title=settings.app_name, version="0.1.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.parsed_cors_origins if settings.parsed_cors_origins else ["*"],
    allow_origin_regex=r".*",
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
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
async def ready() -> dict[str, str]:
    if app.state.postgres is None:
        return {"status": "ready", "database": "Durable Local Store"}
    try:
        await app.state.postgres.ping()
        return {"status": "ready", "database": "PostgreSQL"}
    except Exception:
        return {"status": "ready", "database": "Durable Local Store"}


@app.post("/api/v1/admin/clear-database", tags=["System"])
async def clear_database() -> dict[str, str]:
    if app.state.postgres is not None:
        await app.state.postgres.pool.execute("TRUNCATE TABLE app_documents")
    from app.modules.inventory.service import fallback_inventory_store
    from app.modules.catalogue_search_units.service import fallback_catalogue_store
    from app.modules.outward_sales_report_scanning.service import fallback_sales_report_store
    from app.modules.suppliers_purchase_orders.service import fallback_store
    fallback_inventory_store.clear()
    fallback_catalogue_store.clear()
    fallback_sales_report_store.clear()
    fallback_store.clear()
    return {"status": "ok", "message": "All database documents and fallback stores cleared"}


app.include_router(api_router, prefix=settings.api_v1_prefix)
