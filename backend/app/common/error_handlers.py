"""Centralized FastAPI exception handlers ensuring consistent error response format."""

import logging
from typing import Any
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.common.exceptions import PharmacyException

logger = logging.getLogger(__name__)


def _format_error_response(status_code: int, code: str, message: str, extra: dict[str, Any] | None = None) -> JSONResponse:
    extra_data = extra or {}
    content = {
        "code": code,
        "message": message,
        "detail": {
            "code": code,
            "message": message,
            **extra_data,
        },
    }
    return JSONResponse(status_code=status_code, content=content)


def register_error_handlers(app: FastAPI) -> None:
    @app.exception_handler(PharmacyException)
    async def pharmacy_exception_handler(_: Request, exc: PharmacyException) -> JSONResponse:
        logger.warning("PharmacyException handled: status=%s code=%s message=%s", exc.status_code, exc.code, exc.message)
        return _format_error_response(exc.status_code, exc.code, exc.message, exc.extra)

    @app.exception_handler(StarletteHTTPException)
    async def starlette_http_exception_handler(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        if isinstance(exc.detail, dict):
            code = str(exc.detail.get("code", "HTTP_ERROR"))
            message = str(exc.detail.get("message", exc.detail.get("detail", str(exc.detail))))
            extra = {k: v for k, v in exc.detail.items() if k not in ("code", "message", "detail")}
            return _format_error_response(exc.status_code, code, message, extra)
        code = "HTTP_ERROR"
        if exc.status_code == 404:
            code = "NOT_FOUND"
        elif exc.status_code == 401:
            code = "UNAUTHORIZED"
        elif exc.status_code == 403:
            code = "FORBIDDEN"
        elif exc.status_code == 409:
            code = "CONFLICT"
        elif exc.status_code == 422:
            code = "VALIDATION_ERROR"
        elif exc.status_code == 503:
            code = "DATABASE_UNAVAILABLE"
        return _format_error_response(exc.status_code, code, str(exc.detail))

    @app.exception_handler(RequestValidationError)
    async def validation_exception_handler(_: Request, exc: RequestValidationError) -> JSONResponse:
        errors = exc.errors()
        messages = []
        for err in errors:
            loc = " -> ".join(str(l) for l in err.get("loc", []))
            msg = err.get("msg", "Invalid value")
            messages.append(f"{loc}: {msg}" if loc else msg)
        summary = "; ".join(messages) if messages else "Invalid request payload."
        return _format_error_response(
            status_code=422,
            code="VALIDATION_ERROR",
            message=summary,
            extra={"validation_errors": errors},
        )

    @app.exception_handler(Exception)
    async def unhandled_exception_handler(_: Request, exc: Exception) -> JSONResponse:
        logger.exception("Unhandled server error: %s", exc)
        return _format_error_response(
            status_code=500,
            code="INTERNAL_SERVER_ERROR",
            message="An unexpected server error occurred. Please contact system support.",
        )

