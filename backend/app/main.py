from contextlib import asynccontextmanager
import asyncio
import os
from typing import Any

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pymongo import AsyncMongoClient

from app.api.v1.router import api_router
from app.core.config import get_settings
from app.db.mongo import create_mongo_client
from app.db.postgres import create_engine_and_sessionmaker
from app.modules.catalogue_search_units.service import SeedCatalogueService
from app.modules.customers_refills_prescriptions.dependencies import ApiError, api_error_handler

settings = get_settings()
database_backend = settings.normalized_database_backend

if os.name == "nt" and database_backend == "postgresql":
    asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())

allow_methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]
allow_headers = [
    "Authorization", "Content-Type", "Idempotency-Key", "X-User-Id",
    "X-Store-Id", "X-Store-Role", "X-Store-Name",
]


@asynccontextmanager
async def lifespan(app: FastAPI):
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

    if database_backend == "postgresql":
        # Do not connect to a database during startup; engine creation is local.
        # The app remains runnable for health checks when DATABASE_URL is absent.
        if settings.database_url.strip():
            engine, sessionmaker = create_engine_and_sessionmaker(settings.database_url)
            app.state.sql_engine = engine
            app.state.sql_sessionmaker = sessionmaker
    elif settings.mongodb_url.strip():
        client: AsyncMongoClient[dict[str, Any]] = create_mongo_client(settings.mongodb_url)
        app.state.mongo_client = client
        app.state.db = client[settings.mongodb_database]

    try:
        yield
    finally:
        if app.state.mongo_client is not None:
            await app.state.mongo_client.close()
        if app.state.sql_engine is not None:
            await app.state.sql_engine.dispose()


app = FastAPI(title=settings.app_name, version="0.1.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.parsed_cors_origins,
    allow_origin_regex=settings.dev_cors_origin_regex if settings.is_dev else None,
    allow_credentials=True,
    allow_methods=allow_methods,
    allow_headers=allow_headers,
)
app.add_exception_handler(ApiError, api_error_handler)


@app.get("/health", tags=["System"])
async def health() -> dict[str, str]:
    return {"status": "ok"}


@app.get("/ready", tags=["System"])
async def ready() -> dict[str, str]:
    if app.state.database_backend == "postgresql":
        if app.state.sql_engine is None:
            raise HTTPException(status_code=503, detail={"code": "DATABASE_NOT_CONFIGURED", "message": "Set DATABASE_URL to enable database access"})
        from sqlalchemy import text

        async with app.state.sql_engine.connect() as connection:
            await connection.execute(text("SELECT 1"))
        return {"status": "ready", "database": "postgresql"}
    if app.state.db is None:
        raise HTTPException(status_code=503, detail={"code": "DATABASE_NOT_CONFIGURED", "message": "Set MONGODB_URL to enable database access"})
    await app.state.mongo_client.admin.command("ping")
    return {"status": "ready", "database": settings.mongodb_database}


app.include_router(api_router, prefix=settings.api_v1_prefix)
