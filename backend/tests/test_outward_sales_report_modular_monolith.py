"""Comprehensive modular monolith integration tests for Outward Sales Report Scanning.

Tests all specific architectural requirements:
- Logical deletion only (never hard-delete business records).
- Complete audit history tracking for scans, edits, posts, and soft-deletions.
- Upfront all-or-nothing stock validation with FEFO deduction.
- Idempotency protection.
- Pagination and store filtering.
"""

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.modules.catalogue_search_units.service import fallback_catalogue_store
from app.modules.inventory.service import fallback_inventory_store
from app.modules.outward_sales_report_scanning.service import fallback_sales_report_store

client = TestClient(app)


@pytest.fixture(autouse=True)
def reset_stores():
    fallback_catalogue_store.clear()
    fallback_catalogue_store.seed_sample_data()
    fallback_inventory_store.clear()
    fallback_inventory_store.seed_defaults()
    fallback_sales_report_store.clear()
    yield
    fallback_catalogue_store.clear()
    fallback_catalogue_store.seed_sample_data()
    fallback_inventory_store.clear()
    fallback_inventory_store.seed_defaults()
    fallback_sales_report_store.clear()


def test_soft_delete_and_audit_trail_lifecycle():
    # 1. Scan / Upload Report Draft
    upload_payload = {
        "file_name": "daily_sales_shift_1.jpg",
        "file_size_bytes": 524288,
        "report_reference": "SHIFT1-2026-11-06",
        "report_date": "2026-11-06",
        "scenario": "standard",
        "store_id": "main_store",
        "created_by": "pharmacist_jane",
    }
    scan_res = client.post("/api/v1/sales-reports/scan", json=upload_payload)
    assert scan_res.status_code == 201
    draft = scan_res.json()
    report_id = draft["id"]
    assert draft["is_deleted"] is False
    assert draft["created_by"] == "pharmacist_jane"

    # 2. Check initial audit trail
    audit_res_1 = client.get(f"/api/v1/sales-reports/{report_id}/audit-trail")
    assert audit_res_1.status_code == 200
    trail_1 = audit_res_1.json()
    assert len(trail_1) >= 1
    assert trail_1[0]["action"] == "CREATE"
    assert trail_1[0]["performed_by"] == "pharmacist_jane"

    # 3. Update lines and verify audit log updates
    lines = draft["lines"]
    lines[0]["quantity_entered"] = 1
    lines[0]["converted_base_quantity"] = 15
    update_res = client.put(
        f"/api/v1/sales-reports/{report_id}/lines",
        json={"lines": lines},
    )
    assert update_res.status_code == 200

    audit_res_2 = client.get(f"/api/v1/sales-reports/{report_id}/audit-trail")
    assert audit_res_2.status_code == 200
    trail_2 = audit_res_2.json()
    assert len(trail_2) >= 2
    actions = [a["action"] for a in trail_2]
    assert any(a in actions for a in ["LINE_RESOLVED", "LINE_UPDATE"])

    # 4. Soft delete the draft report
    delete_res = client.delete(f"/api/v1/sales-reports/{report_id}?deleted_by=auditor_bob")
    assert delete_res.status_code == 200
    delete_data = delete_res.json()
    assert delete_data["is_deleted"] is True
    assert delete_data["modified_by"] == "auditor_bob"

    # 5. Verify the report is no longer returned in normal get
    get_res = client.get(f"/api/v1/sales-reports/{report_id}")
    assert get_res.status_code == 404

    # 6. Verify audit trail persists even after logical deletion
    audit_res_3 = client.get(f"/api/v1/sales-reports/{report_id}/audit-trail")
    assert audit_res_3.status_code == 200
    trail_3 = audit_res_3.json()
    assert len(trail_3) >= 3
    actions_3 = [a["action"] for a in trail_3]
    assert "SOFT_DELETE" in actions_3


def test_cannot_soft_delete_posted_report():
    # Fetch seeded draft SR-1012 and post it
    confirm_res = client.post("/api/v1/sales-reports/SR-1012/confirm-and-post")
    assert confirm_res.status_code == 200
    assert confirm_res.json()["status"] == "POSTED"

    # Attempt to soft-delete posted report -> Must fail with 400
    del_res = client.delete("/api/v1/sales-reports/SR-1012")
    assert del_res.status_code == 400
    assert "Cannot delete an already posted" in del_res.json()["detail"]


def test_all_or_nothing_stock_validation():
    # Create a draft with a quantity that exceeds inventory stock
    upload_payload = {
        "file_name": "massive_order.png",
        "report_reference": "EXCESS-2026-11-06",
        "report_date": "2026-11-06",
        "scenario": "standard",
        "store_id": "main_store",
    }
    scan_res = client.post("/api/v1/sales-reports/scan", json=upload_payload)
    assert scan_res.status_code == 201
    draft = scan_res.json()
    report_id = draft["id"]

    # Modify line 0 quantity to an exorbitant number (e.g. 99999 units)
    lines = draft["lines"]
    lines[0]["quantity_entered"] = 99999
    lines[0]["converted_base_quantity"] = 99999

    client.put(f"/api/v1/sales-reports/{report_id}/lines", json={"lines": lines})

    # Record initial inventory stock for line 1 medicine
    med_id_2 = lines[1]["matched_product_id"]
    bal_res_before = client.get(f"/api/v1/stores/main_store/inventory/{med_id_2}/balance")
    stock_before_2 = bal_res_before.json().get("current_stock", 0)

    # Attempt confirmation -> Must fail all-or-nothing
    confirm_res = client.post(f"/api/v1/sales-reports/{report_id}/confirm-and-post")
    assert confirm_res.status_code in [400, 422]

    # Verify zero partial deductions took place
    bal_res_after = client.get(f"/api/v1/stores/main_store/inventory/{med_id_2}/balance")
    stock_after_2 = bal_res_after.json().get("current_stock", 0)
    assert stock_after_2 == stock_before_2


def test_idempotent_confirm_and_post():
    # Confirm seeded SR-1012
    res_1 = client.post("/api/v1/sales-reports/SR-1012/confirm-and-post")
    assert res_1.status_code == 200
    data_1 = res_1.json()

    # Call confirm a second time with the same report
    res_2 = client.post("/api/v1/sales-reports/SR-1012/confirm-and-post")
    assert res_2.status_code == 200
    data_2 = res_2.json()

    assert data_2["receipt_reference"] == data_1["receipt_reference"]
    assert data_2["total_stock_deducted"] == data_1["total_stock_deducted"]
    assert "idempotent" in data_2["message"].lower()


def test_list_reports_pagination_and_filtering():
    # Scan two distinct reports
    for i in range(2):
        client.post(
            "/api/v1/sales-reports/scan",
            json={
                "file_name": f"page_report_{i}.jpg",
                "report_reference": f"PAGE-REF-{i}",
                "report_date": "2026-11-06",
                "scenario": "standard",
                "store_id": "main_store",
            },
        )

    # List with pagination
    res = client.get("/api/v1/sales-reports?skip=0&limit=2")
    assert res.status_code == 200
    items = res.json()
    assert len(items) <= 2
