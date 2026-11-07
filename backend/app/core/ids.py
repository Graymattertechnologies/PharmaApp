"""Standardized entity ID generators for the pharmacy application."""

import uuid
from datetime import datetime, timezone


def generate_id(prefix: str, length: int = 8) -> str:
    """Generate a prefixed uppercase unique identifier."""
    token = uuid.uuid4().hex[:length].upper()
    return f"{prefix}{token}"


def generate_report_id() -> str:
    """Generate a sales report identifier, e.g. REP-A1B2C3D4."""
    return generate_id("REP-", length=8)


def generate_line_id() -> str:
    """Generate a line item identifier, e.g. LINE-9X8Y7Z."""
    return generate_id("LINE-", length=6)


def generate_audit_id() -> str:
    """Generate an audit trail record identifier, e.g. AUD-XXXXXXXX."""
    return generate_id("AUD-", length=8)


def generate_movement_id() -> str:
    """Generate a stock movement identifier, e.g. MOV-20261106-XXXXXXXX."""
    date_str = datetime.now(timezone.utc).strftime("%Y%m%d")
    token = uuid.uuid4().hex[:6].upper()
    return f"MOV-{date_str}-{token}"

