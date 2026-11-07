"""Core shared utilities and conventions for Pharmacy Modular Monolith."""

from app.core.config import get_settings
from app.core.errors import (
    AppError,
    NotFoundError,
    ConflictError,
    ValidationError,
    InsufficientStockError,
    IdempotencyMismatchError,
)
from app.core.pagination import PaginationParams, PaginatedResponse
from app.core.ids import (
    generate_id,
    generate_report_id,
    generate_line_id,
    generate_audit_id,
    generate_movement_id,
)
from app.core.logging import get_logger, setup_logging
from app.core.audit import AuditFields, AuditAction, AuditHistoryEntry, now_utc_iso

__all__ = [
    "get_settings",
    "AppError",
    "NotFoundError",
    "ConflictError",
    "ValidationError",
    "InsufficientStockError",
    "IdempotencyMismatchError",
    "PaginationParams",
    "PaginatedResponse",
    "generate_id",
    "generate_report_id",
    "generate_line_id",
    "generate_audit_id",
    "generate_movement_id",
    "get_logger",
    "setup_logging",
    "AuditFields",
    "AuditAction",
    "AuditHistoryEntry",
    "now_utc_iso",
]

