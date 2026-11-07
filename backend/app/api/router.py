"""DEPRECATED: Canonical router is backend/app/api/v1/router.py.

This module re-exports the canonical API v1 router for backward compatibility.
Do not register new routes here; register them in app.api.v1.router.
"""

import warnings
from app.api.v1.router import api_router

warnings.warn(
    "Importing from app.api.router is deprecated. Import from app.api.v1.router instead.",
    DeprecationWarning,
    stacklevel=2,
)

__all__ = ["api_router"]
