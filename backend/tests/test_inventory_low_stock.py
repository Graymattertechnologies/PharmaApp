"""Automated integration tests for Phase 7: Low Stock Alerts, Reorder Thresholds & Safety Stock Rules."""

from datetime import datetime, timedelta, timezone
import pytest
from fastapi.testclient import TestClient


# ==============================================================================
# Threshold Configuration & Validation Tests
# ==============================================================================

def test_threshold_override_persistence_and_retrieval(live_client: TestClient):
    """Test custom threshold configuration persistence and retrieval."""
    store_id = "test-store-p7"
    prod_id = "prod-dolo-650"

    # 1. Retrieve default thresholds when unconfigured
    default_res = live_client.get(f"/api/v1/stores/{store_id}/inventory/thresholds/{prod_id}")
    assert default_res.status_code == 200
    default_data = default_res.json()
    assert default_data["product_id"] == prod_id
    # Defaults follow the app-wide reorder level of the single stock list (10).
    assert default_data["reorder_point"] == 10.0
    assert default_data["safety_stock_level"] == 5.0
    assert default_data["reorder_quantity"] == 20.0

    # 2. Update with store-specific thresholds
    update_res = live_client.post(
        f"/api/v1/stores/{store_id}/inventory/thresholds/{prod_id}",
        json={
            "reorder_point": 80.0,
            "safety_stock_level": 30.0,
            "reorder_quantity": 200.0,
            "lead_time_days": 4,
            "max_stock_level": 500.0,
            "notes": "High demand analgesic in monsoon season",
        },
    )
    assert update_res.status_code == 200
    saved = update_res.json()
    assert saved["store_id"] == store_id
    assert saved["product_id"] == prod_id
    assert saved["reorder_point"] == 80.0
    assert saved["safety_stock_level"] == 30.0
    assert saved["reorder_quantity"] == 200.0
    assert saved["lead_time_days"] == 4
    assert saved["notes"] == "High demand analgesic in monsoon season"

    # 3. Retrieve stored configuration
    get_res = live_client.get(f"/api/v1/stores/{store_id}/inventory/thresholds/{prod_id}")
    assert get_res.status_code == 200
    fetched = get_res.json()
    assert fetched["reorder_point"] == 80.0
    assert fetched["safety_stock_level"] == 30.0
    assert fetched["reorder_quantity"] == 200.0


def test_threshold_validation_rejects_safety_greater_than_reorder(live_client: TestClient):
    """Test validator rejects safety_stock_level > reorder_point."""
    store_id = "test-store-p7"
    prod_id = "prod-invalid-thresh"

    res = live_client.post(
        f"/api/v1/stores/{store_id}/inventory/thresholds/{prod_id}",
        json={
            "reorder_point": 30.0,
            "safety_stock_level": 50.0,  # Invalid: safety cannot exceed reorder point
            "reorder_quantity": 100.0,
        },
    )
    assert res.status_code in (400, 422)


# ==============================================================================
# Stock Alert Severities & Calculations Tests
# ==============================================================================


# ==============================================================================
# Regulatory Safeguard: Expired Stock Exclusion
# ==============================================================================


# ==============================================================================
# Filtering & Store Isolation Tests
# ==============================================================================


def test_low_stock_store_isolation(live_client: TestClient):
    """Test store isolation: threshold overrides in Store 1 do not bleed into Store 2."""
    store1 = "test-store-p7"
    store2 = "other-store-p7"
    prod_id = "prod-isolated-med"

    # Configure custom threshold in Store 1
    live_client.post(
        f"/api/v1/stores/{store1}/inventory/thresholds/{prod_id}",
        json={
            "reorder_point": 99.0,
            "safety_stock_level": 40.0,
            "reorder_quantity": 250.0,
            "notes": "Store 1 specific setting",
        },
    )

    # Store 1 should have custom threshold
    s1_res = live_client.get(f"/api/v1/stores/{store1}/inventory/thresholds/{prod_id}")
    assert s1_res.status_code == 200
    assert s1_res.json()["reorder_point"] == 99.0
    assert s1_res.json()["reorder_quantity"] == 250.0

    # Store 2 should return default threshold (unconfigured)
    s2_res = live_client.get(f"/api/v1/stores/{store2}/inventory/thresholds/{prod_id}")
    assert s2_res.status_code == 200
    # Defaults follow the app-wide reorder level of the single stock list (10).
    assert s2_res.json()["reorder_point"] == 10.0  # default
    assert s2_res.json()["reorder_quantity"] == 20.0  # default
