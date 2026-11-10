"""Scaffold tests for Module 4: Purchase Invoice Scanning & Inward."""

from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.modules.purchase_invoice_scanning.router import router as purchase_invoice_router
from tests.mock_pg import MockPgPool


def create_test_app() -> FastAPI:
    test_app = FastAPI()
    test_app.state.pg_pool = None
    test_app.include_router(purchase_invoice_router, prefix="/api/v1")
    return test_app


def test_purchase_invoice_router_connectivity_without_db() -> None:
    """Verifies that the endpoint returns 503 when PostgreSQL is not configured."""
    app = create_test_app()
    with TestClient(app) as client:
        response = client.get("/api/v1/stores/demo-store/purchase-invoices/connectivity")
    assert response.status_code == 503
    data = response.json()
    assert data["detail"]["code"] == "DATABASE_NOT_CONFIGURED"
    assert "PostgreSQL is not configured" in data["detail"]["message"]


def test_purchase_invoice_router_connectivity_with_db() -> None:
    """Verifies that the endpoint confirms route-ready status when PostgreSQL is configured."""
    app = create_test_app()
    app.state.pg_pool = MockPgPool()
    with TestClient(app) as client:
        response = client.get("/api/v1/stores/demo-store/purchase-invoices/connectivity")
    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "route-ready"
    assert data["module"] == "purchase_invoice_scanning"
    assert data["database"] == "postgresql"
