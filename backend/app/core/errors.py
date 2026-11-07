"""Shared error conventions and domain exceptions."""

from datetime import datetime, timezone
from typing import Any, Optional
from fastapi import HTTPException, status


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

