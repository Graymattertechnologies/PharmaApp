"""Shared audit fields and logical deletion (soft-delete) conventions."""

from datetime import datetime, timezone
from enum import Enum
from typing import Any, Optional
from pydantic import BaseModel, Field


def now_utc_iso() -> str:
    """Return current UTC timestamp in ISO 8601 format."""
    return datetime.now(timezone.utc).isoformat()


class AuditAction(str, Enum):
    CREATE = "CREATE"
    UPDATE = "UPDATE"
    SOFT_DELETE = "SOFT_DELETE"
    STATUS_CHANGE = "STATUS_CHANGE"
    LINE_RESOLVED = "LINE_RESOLVED"
    STOCK_DEDUCTED = "STOCK_DEDUCTED"


class AuditFields(BaseModel):
    """Standard audit fields required across business entities."""

    store_id: str = Field(default="main_store", description="Store identifier for multi-store scoping")
    created_by: str = Field(default="system", description="User or agent who created the record")
    created_date: str = Field(default_factory=now_utc_iso, description="UTC ISO timestamp of creation")
    modified_by: Optional[str] = Field(default=None, description="User or agent who last modified the record")
    modified_date: Optional[str] = Field(default=None, description="UTC ISO timestamp of last modification")
    is_deleted: bool = Field(default=False, description="Logical deletion flag (soft delete)")


class AuditHistoryEntry(BaseModel):
    """Immutable audit trail log entry for entity updates and deletions."""

    audit_id: str
    entity_type: str
    entity_id: str
    action: AuditAction
    performed_by: str
    performed_at: str = Field(default_factory=now_utc_iso)
    details: Optional[str] = None
    changes: Optional[dict[str, Any]] = None
    previous_state: Optional[dict[str, Any]] = None
    new_state: Optional[dict[str, Any]] = None

