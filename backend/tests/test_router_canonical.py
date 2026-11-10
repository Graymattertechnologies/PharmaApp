"""Tests ensuring single canonical API v1 router registration and route deduplication."""

import pytest
from app.api.v1.router import api_router
from app.main import app


def test_canonical_router_registered_once() -> None:
    """Verifies that all expected module routes are registered under /api/v1 and no duplicates exist."""
    routes = [route.path for route in app.routes]

    # Verify root / health endpoints
    assert "/health" in routes
    assert "/ready" in routes

    # Verify /api/v1 prefix routes
    api_v1_routes = [r for r in routes if r.startswith("/api/v1")]
    assert len(api_v1_routes) > 0

    # Verify core module prefixes are mounted
    assert "/api/v1/products" in api_v1_routes
    assert "/api/v1/products/search" in api_v1_routes
    assert "/api/v1/products/convert" in api_v1_routes
    assert "/api/v1/stores/{store_id}/inventory/connectivity" in api_v1_routes
    assert "/api/v1/stores/{store_id}/inventory/{product_id}/batches" in api_v1_routes
    assert "/api/v1/stores/{store_id}/inventory/receive" in api_v1_routes
    assert "/api/v1/stores/{store_id}/inventory/deduct" in api_v1_routes
    assert "/api/v1/stores/{store_id}/suppliers" in api_v1_routes
    assert "/api/v1/stores/{store_id}/purchase-orders" in api_v1_routes

    # Check for duplicate route signatures (path + methods)
    route_methods = []
    for route in app.routes:
        methods = getattr(route, "methods", set())
        for m in methods:
            if m not in ("HEAD", "OPTIONS"):
                route_methods.append((route.path, m))

    assert len(route_methods) == len(set(route_methods)), f"Duplicate routes found: {route_methods}"


def test_deprecated_api_router_import_warning() -> None:
    """Confirms that importing from app.api.router emits a DeprecationWarning."""
    with pytest.deprecated_call():
        import importlib
        import app.api.router

        importlib.reload(app.api.router)
        assert app.api.router.api_router is not None

