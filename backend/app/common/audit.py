"""Audit stamping and soft-delete conventions for database operations."""

from datetime import datetime, timezone
from typing import Any, Dict, Optional


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


def now_utc_iso() -> str:
    return now_utc().isoformat()


def get_audit_fields_on_create(store_id: str, user_id: str = "system") -> Dict[str, Any]:
    """Generates standard audit fields required for any newly created record."""
    now = now_utc()
    return {
        "store_id": store_id,
        "created_by": user_id,
        "created_date": now,
        "modified_by": user_id,
        "modified_date": now,
        "is_deleted": False,
    }


def get_audit_fields_on_update(user_id: str = "system") -> Dict[str, Any]:
    """Generates standard audit fields required on record update."""
    return {
        "modified_by": user_id,
        "modified_date": now_utc(),
    }


def get_soft_delete_fields(user_id: str = "system") -> Dict[str, Any]:
    """Generates fields for logical/soft deletion."""
    return {
        "is_deleted": True,
        "modified_by": user_id,
        "modified_date": now_utc(),
    }


def store_query(store_id: str, extra: Optional[Dict[str, Any]] = None, include_deleted: bool = False) -> Dict[str, Any]:
    """Builds a document filter scoped by store_id and excluding logically deleted records."""
    query: Dict[str, Any] = {"store_id": store_id}
    if not include_deleted:
        query["is_deleted"] = {"$ne": True}
    if extra:
        query.update(extra)
    return query

