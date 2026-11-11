"""Standard application exceptions with machine-readable codes and HTTP status mapping."""

from typing import Any, Optional


class PharmacyException(Exception):
    """Base exception for application business and infrastructure errors."""

    status_code: int = 400
    code: str = "BAD_REQUEST"

    def __init__(
        self,
        message: str,
        code: Optional[str] = None,
        status_code: Optional[int] = None,
        extra: Optional[dict[str, Any]] = None,
    ):
        super().__init__(message)
        self.message = message
        if code is not None:
            self.code = code
        if status_code is not None:
            self.status_code = status_code
        self.extra = extra or {}

    def to_dict(self) -> dict[str, Any]:
        result: dict[str, Any] = {
            "code": self.code,
            "message": self.message,
            "detail": {
                "code": self.code,
                "message": self.message,
                **self.extra,
            },
        }
        return result


class DatabaseNotConfiguredException(PharmacyException):
    status_code = 503
    code = "DATABASE_NOT_CONFIGURED"

    def __init__(self, message: str = "Database connection is not configured. Set DATABASE_URL to enable database access."):
        super().__init__(message=message, code=self.code, status_code=self.status_code)


class DatabaseUnavailableException(PharmacyException):
    status_code = 503
    code = "DATABASE_UNAVAILABLE"

    def __init__(self, message: str = "Database is unreachable or currently unavailable."):
        super().__init__(message=message, code=self.code, status_code=self.status_code)


class NotFoundException(PharmacyException):
    status_code = 404
    code = "NOT_FOUND"

    def __init__(self, message: str = "Requested resource not found.", code: Optional[str] = None):
        super().__init__(message=message, code=code or self.code, status_code=self.status_code)


class UnauthorizedException(PharmacyException):
    status_code = 401
    code = "UNAUTHORIZED"

    def __init__(self, message: str = "Authentication required.", code: Optional[str] = None):
        super().__init__(message=message, code=code or self.code, status_code=self.status_code)


class ForbiddenException(PharmacyException):
    status_code = 403
    code = "FORBIDDEN"

    def __init__(self, message: str = "Access to requested store or resource is forbidden.", code: Optional[str] = None):
        super().__init__(message=message, code=code or self.code, status_code=self.status_code)


class ConflictException(PharmacyException):
    status_code = 409
    code = "CONFLICT"

    def __init__(self, message: str = "Resource conflict occurred.", code: Optional[str] = None):
        super().__init__(message=message, code=code or self.code, status_code=self.status_code)


class DuplicateRecordException(ConflictException):
    code = "DUPLICATE_RECORD"

    def __init__(self, message: str = "A record with this identifier or unique field already exists.", code: Optional[str] = None):
        super().__init__(message=message, code=code or self.code)


class ValidationException(PharmacyException):
    status_code = 422
    code = "VALIDATION_ERROR"

    def __init__(self, message: str = "Invalid input data.", code: Optional[str] = None, extra: Optional[dict[str, Any]] = None):
        super().__init__(message=message, code=code or self.code, status_code=self.status_code, extra=extra)


class InsufficientStockException(PharmacyException):
    status_code = 422
    code = "INSUFFICIENT_STOCK"

    def __init__(
        self,
        message: str = "Insufficient stock to complete deduction.",
        product_id: Optional[str] = None,
        available_stock: Optional[int] = None,
        required_stock: Optional[int] = None,
        generic_name: Optional[str] = None,
    ):
        extra = {}
        if product_id:
            extra["product_id"] = product_id
        if available_stock is not None:
            extra["available_stock"] = available_stock
        if required_stock is not None:
            extra["required_stock"] = required_stock
        if generic_name:
            extra["generic_name"] = generic_name
        super().__init__(message=message, code=self.code, status_code=self.status_code, extra=extra)

