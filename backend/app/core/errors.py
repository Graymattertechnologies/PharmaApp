"""Shared error conventions and domain exceptions."""

from datetime import datetime, timezone
import logging
from typing import Any, Optional
import uuid

from fastapi import FastAPI, HTTPException, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

logger = logging.getLogger("pharmacy.api")

_STATUS_CODES = {
    400: "BAD_REQUEST",
    401: "UNAUTHENTICATED",
    403: "FORBIDDEN",
    404: "NOT_FOUND",
    405: "METHOD_NOT_ALLOWED",
    409: "CONFLICT",
    422: "VALIDATION_ERROR",
    429: "RATE_LIMITED",
    503: "SERVICE_UNAVAILABLE",
}


class AppError(Exception):
    """Base application exception."""

    def __init__(
        self,
        message: str,
        code: str = "INTERNAL_ERROR",
        status_code: int = status.HTTP_500_INTERNAL_SERVER_ERROR,
        details: Optional[dict[str, Any]] = None,
    ):
        super().__init__(message)
        self.message = message
        self.code = code
        self.status_code = status_code
        self.details = details or {}
        self.timestamp = datetime.now(timezone.utc).isoformat()

    def to_dict(self) -> dict[str, Any]:
        return {
            "error": {
                "code": self.code,
                "message": self.message,
                "details": self.details,
                "timestamp": self.timestamp,
            }
        }

    def to_http_exception(self) -> HTTPException:
        return HTTPException(
            status_code=self.status_code,
            detail={
                "code": self.code,
                "message": self.message,
                "details": self.details,
                "timestamp": self.timestamp,
            },
        )


class NotFoundError(AppError):
    def __init__(self, resource: str, identifier: str):
        super().__init__(
            message=f"{resource} with identifier '{identifier}' was not found.",
            code="NOT_FOUND",
            status_code=status.HTTP_404_NOT_FOUND,
            details={"resource": resource, "identifier": identifier},
        )


class ConflictError(AppError):
    def __init__(self, message: str, details: Optional[dict[str, Any]] = None):
        super().__init__(
            message=message,
            code="CONFLICT",
            status_code=status.HTTP_409_CONFLICT,
            details=details,
        )


class ValidationError(AppError):
    def __init__(self, message: str, details: Optional[dict[str, Any]] = None):
        super().__init__(
            message=message,
            code="VALIDATION_ERROR",
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            details=details,
        )


class InsufficientStockError(AppError):
    def __init__(self, medicine_name: str, requested: int, available: int):
        super().__init__(
            message=(
                f"Insufficient stock for {medicine_name}: "
                f"requested {requested} base units, but only {available} are available."
            ),
            code="INSUFFICIENT_STOCK",
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            details={
                "medicine_name": medicine_name,
                "requested": requested,
                "available": available,
            },
        )


class IdempotencyMismatchError(AppError):
    def __init__(self, key: str):
        super().__init__(
            message=f"Idempotency key '{key}' was already used with a different request payload.",
            code="IDEMPOTENCY_KEY_REUSE_PAYLOAD_MISMATCH",
            status_code=status.HTTP_409_CONFLICT,
            details={"idempotency_key": key},
        )


class ApiError(Exception):
    """Raised by services to return the shared error envelope."""

    def __init__(
        self,
        status_code: int,
        code: str,
        message: str,
        field_errors: dict[str, str] | None = None,
    ) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.code = code
        self.message = message
        self.field_errors = field_errors


def default_code(status_code: int) -> str:
    return _STATUS_CODES.get(status_code, "INTERNAL_ERROR")


def error_response(
    status_code: int,
    code: str,
    message: str,
    field_errors: dict[str, str] | None = None,
    detail: Any = None,
) -> JSONResponse:
    resolved_detail = detail if detail is not None else {"code": code, "message": message}
    return JSONResponse(
        status_code=status_code,
        content={
            "statusCode": status_code,
            "code": code,
            "message": message,
            "fieldErrors": field_errors,
            "requestId": str(uuid.uuid4()),
            "detail": resolved_detail,
        },
    )


def install_error_handlers(app: FastAPI) -> None:
    @app.exception_handler(AppError)
    async def _app_error(_request: Request, exc: AppError) -> JSONResponse:
        return JSONResponse(status_code=exc.status_code, content=exc.to_dict())

    @app.exception_handler(ApiError)
    async def _api_error(_request: Request, exc: ApiError) -> JSONResponse:
        return error_response(exc.status_code, exc.code, exc.message, exc.field_errors)

    @app.exception_handler(RequestValidationError)
    async def _validation_error(request: Request, exc: RequestValidationError) -> JSONResponse:
        if request.url.path.startswith("/api/v1/"):
            return JSONResponse(
                status_code=422,
                content={"detail": [{"loc": e.get("loc"), "msg": e.get("msg"), "type": e.get("type")} for e in exc.errors()]},
            )
        field_errors: dict[str, str] = {}
        for error in exc.errors():
            location = [str(part) for part in error.get("loc", ()) if part not in ("body", "query", "path")]
            field = location[-1] if location else "field"
            field_errors[field] = str(error.get("msg", "Invalid value"))
        return error_response(400, "VALIDATION_ERROR", "Validation failed", field_errors)

    @app.exception_handler(StarletteHTTPException)
    async def _http_error(_request: Request, exc: StarletteHTTPException) -> JSONResponse:
        detail = exc.detail
        if isinstance(detail, dict) and "code" in detail:
            return error_response(
                exc.status_code,
                str(detail.get("code")),
                str(detail.get("message", "Request failed")),
                detail=detail,
            )
        message = detail if isinstance(detail, str) else "Request failed"
        return error_response(
            exc.status_code,
            default_code(exc.status_code),
            message,
            detail=detail,
        )

    @app.exception_handler(Exception)
    async def _unhandled(_request: Request, exc: Exception) -> JSONResponse:
        logger.exception("Unhandled error", exc_info=exc)
        return error_response(500, "INTERNAL_ERROR", "Something went wrong")
