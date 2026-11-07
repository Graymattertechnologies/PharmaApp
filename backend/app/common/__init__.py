"""Common shared infrastructure: exceptions, pagination, audit, auth, logging."""

from app.common.audit import get_audit_fields_on_create, get_audit_fields_on_update, get_soft_delete_fields, store_query
from app.common.auth import get_current_user, verify_store_access
from app.common.error_handlers import register_error_handlers
from app.common.exceptions import (
    ConflictException,
    DatabaseNotConfiguredException,
    DatabaseUnavailableException,
    DuplicateRecordException,
    ForbiddenException,
    NotFoundException,
    PharmacyException,
    UnauthorizedException,
    ValidationException,
)
from app.common.logging import get_logger
from app.common.pagination import PaginatedResponse, PaginationParams

__all__ = [
    "PharmacyException",
    "DatabaseNotConfiguredException",
    "DatabaseUnavailableException",
    "NotFoundException",
    "UnauthorizedException",
    "ForbiddenException",
    "ConflictException",
    "DuplicateRecordException",
    "ValidationException",
    "register_error_handlers",
    "PaginationParams",
    "PaginatedResponse",
    "get_audit_fields_on_create",
    "get_audit_fields_on_update",
    "get_soft_delete_fields",
    "store_query",
    "get_current_user",
    "verify_store_access",
    "get_logger",
]

