"""API v1 router proxying the canonical application router."""

from app.api.router import api_router

__all__ = ["api_router"]
