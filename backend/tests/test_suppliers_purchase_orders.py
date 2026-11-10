"""Comprehensive unit and integration tests for Module 4: Suppliers, Purchase Orders & Goods Receipt."""

import pytest
from fastapi.testclient import TestClient

from app.main import app
from tests.fakes.fake_mongo import FakeMongoDatabase

fake_db = FakeMongoDatabase()


@pytest.fixture(autouse=True)
def reset_stores():
    fake_db.clear_all()
    app.state.db = fake_db
    yield
    fake_db.clear_all()
    app.state.db = None


client = TestClient(app)
STORE_ID = "store_test_01"
OTHER_STORE = "store_test_99"


def test_suppliers_po_fails_when_db_not_configured():
    app.state.db = None
    res = client.get(f"/api/v1/stores/{STORE_ID}/suppliers")
    assert res.status_code == 503
    assert res.json()["detail"]["code"] == "DATABASE_NOT_CONFIGURED"


# -----------------------------------------------------------------------------
# 1. SUPPLIER CRUD & SCOPING TESTS
# -----------------------------------------------------------------------------
def test_supplier_crud_and_store_scoping():
    # 1. Create Supplier
    sup_payload = {
        "name": "Sri Venkateswara Pharma Distributors",
        "contact_person": "K. Ramesh",
        "phone": "9848012345",
        "email": "ramesh@svpharma.example.com",
        "payment_terms": "Net 30",
        "city": "Vijayawada",
    }
    res = client.post(f"/api/v1/stores/{STORE_ID}/suppliers", json=sup_payload)
    assert res.status_code == 201
    sup_data = res.json()
    assert sup_data["name"] == sup_payload["name"]
    assert sup_data["code"].startswith("SUP-")
    assert sup_data["active"] is True
    assert sup_data["is_deleted"] is False
    assert "store_id" in sup_data
    assert sup_data["store_id"] == STORE_ID
    sup_id = sup_data["id"]

    # 2. Store Scoping: Other store cannot see this supplier
    res_other = client.get(f"/api/v1/stores/{OTHER_STORE}/suppliers")
    assert res_other.status_code == 200
    assert len(res_other.json()) == 0

    # 3. Retrieve Supplier
    res_get = client.get(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}")
    assert res_get.status_code == 200
    assert res_get.json()["id"] == sup_id

    # 4. Update Supplier
    patch_payload = {"contact_person": "K. Rajesh Kumar", "payment_terms": "Net 15"}
    res_patch = client.patch(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}", json=patch_payload)
    assert res_patch.status_code == 200
    assert res_patch.json()["contact_person"] == "K. Rajesh Kumar"
    assert res_patch.json()["payment_terms"] == "Net 15"

    # 5. Duplicate code conflict
    res_dup = client.post(
        f"/api/v1/stores/{STORE_ID}/suppliers",
        json={**sup_payload, "code": sup_data["code"]},
    )
    assert res_dup.status_code == 409
    assert res_dup.json()["detail"]["code"] == "DUPLICATE_SUPPLIER_CODE"

    # 6. Soft Delete Supplier
    del_res = client.delete(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}")
    assert del_res.status_code == 204
    # Ensure it no longer appears in normal list or get
    assert client.get(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}").status_code == 404


def test_supplier_deletion_with_dependencies_and_error_handling():
    # 1. 404 for non-existent supplier ID
    res_404 = client.delete(f"/api/v1/stores/{STORE_ID}/suppliers/non-existent-sup-999")
    assert res_404.status_code == 404
    assert res_404.json()["detail"]["code"] == "SUPPLIER_NOT_FOUND"

    # 2. Create a supplier
    sup_res = client.post(
        f"/api/v1/stores/{STORE_ID}/suppliers",
        json={"name": "Dependency Test Pharma", "contact_person": "Mr. Sharma", "phone": "9876543210"},
    )
    assert sup_res.status_code == 201
    sup_id = sup_res.json()["id"]

    # 3. Create a draft PO for this supplier
    po_payload = {
        "supplier_id": sup_id,
        "items": [
            {"product_id": "PRD-1", "product_name": "Paracetamol 500mg", "ordered_quantity": 20, "unit_rate_paise": 1500}
        ],
        "notes": "Testing supplier dependency check",
    }
    po_res = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders", json=po_payload)
    assert po_res.status_code == 201
    po_id = po_res.json()["id"]

    # 4. Deleting supplier with active draft PO must fail with 400
    del_blocked = client.delete(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}")
    assert del_blocked.status_code == 400
    assert del_blocked.json()["detail"]["code"] == "SUPPLIER_HAS_ACTIVE_ORDERS"

    # 5. Cancel the purchase order
    cancel_res = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/cancel")
    assert cancel_res.status_code == 200
    assert cancel_res.json()["status"] == "Cancelled"

    # 6. Now supplier deletion succeeds because PO is cancelled (historical/closed)
    del_ok = client.delete(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}")
    assert del_ok.status_code == 204

    # 7. Trying to delete again yields 404
    del_again = client.delete(f"/api/v1/stores/{STORE_ID}/suppliers/{sup_id}")
    assert del_again.status_code == 404
    assert del_again.json()["detail"]["code"] == "SUPPLIER_NOT_FOUND"

    # 8. Cancelled purchase order still retains historical integrity
    po_get = client.get(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}")
    assert po_get.status_code == 200
    assert po_get.json()["supplier_id"] == sup_id


# -----------------------------------------------------------------------------
# 2. PURCHASE ORDER LIFECYCLE & VALIDATIONS
# -----------------------------------------------------------------------------
def test_purchase_order_lifecycle():
    # 1. Setup Active Supplier
    sup_res = client.post(
        f"/api/v1/stores/{STORE_ID}/suppliers",
        json={"name": "Apollo Wholesale", "contact_person": "V. Suresh", "phone": "9440167890"},
    )
    sup_id = sup_res.json()["id"]

    # 2. Negative validation: invalid supplier
    bad_sup_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders",
        json={
            "supplier_id": "non-existent-sup",
            "items": [{"product_id": "MED-000101", "product_name": "Dolo", "ordered_quantity": 10, "unit_rate_paise": 100}],
        },
    )
    assert bad_sup_res.status_code == 400
    assert bad_sup_res.json()["detail"]["code"] == "INVALID_SUPPLIER"

    # 3. Negative validation: invalid quantity or rate
    bad_qty_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders",
        json={
            "supplier_id": sup_id,
            "items": [{"product_id": "MED-000101", "product_name": "Dolo", "ordered_quantity": 0, "unit_rate_paise": 100}],
        },
    )
    assert bad_qty_res.status_code == 422

    # 4. Valid PO Creation in DRAFT state
    po_payload = {
        "supplier_id": sup_id,
        "items": [
            {
                "product_id": "MED-000101",
                "product_name": "Dolo 650mg",
                "ordered_quantity": 100,
                "unit": "strip",
                "unit_rate_paise": 3250,  # Rs 32.50
            },
            {
                "product_id": "MED-000102",
                "product_name": "Augmentin 625 Duo",
                "ordered_quantity": 50,
                "unit": "strip",
                "unit_rate_paise": 17500,  # Rs 175.00
            },
        ],
        "notes": "Urgent seasonal refill",
    }
    po_res = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders", json=po_payload)
    assert po_res.status_code == 201
    po = po_res.json()
    assert po["status"] == "Draft"
    assert po["total_ordered_units"] == 150
    assert po["total_received_units"] == 0
    # Expected: (100 * 3250) + (50 * 17500) = 325000 + 875000 = 1200000 paise (Rs 12,000)
    assert po["estimated_total_paise"] == 1200000
    assert po["is_deleted"] is False
    po_id = po["id"]

    # 5. Invariant check: Cannot record goods receipt while PO is in DRAFT state
    receipt_attempt = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/receipts",
        json={
            "items": [
                {
                    "product_id": "MED-000101",
                    "product_name": "Dolo 650mg",
                    "received_now": 50,
                    "damaged_or_short": 0,
                    "batch_number": "DL-99",
                    "expiry_date": "2028-12",
                }
            ],
            "verified_by": "Aditya (Pharmacist)",
        },
    )
    assert receipt_attempt.status_code == 400
    assert receipt_attempt.json()["detail"]["code"] == "INVALID_PO_STATE"

    # 6. Transition Draft -> Sent
    send_res = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/send")
    assert send_res.status_code == 200
    assert send_res.json()["status"] == "Sent"
    assert send_res.json()["sent_at"] is not None

    # 7. Check Audit Trail
    audit_res = client.get(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/audit-history")
    assert audit_res.status_code == 200
    actions = [a["action"] for a in audit_res.json()]
    assert "PO_CREATED" in actions
    assert "PO_SENT" in actions


# -----------------------------------------------------------------------------
# 3. LINE ITEM MANAGEMENT TESTS
# -----------------------------------------------------------------------------
def test_purchase_order_line_item_management():
    sup_res = client.post(
        f"/api/v1/stores/{STORE_ID}/suppliers",
        json={"name": "PharmaSource", "contact_person": "Anita", "phone": "9848123456"},
    )
    sup_id = sup_res.json()["id"]

    # Create Draft PO with 1 item
    po_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders",
        json={
            "supplier_id": sup_id,
            "items": [
                {"product_id": "MED-000101", "product_name": "Dolo 650mg", "ordered_quantity": 50, "unit_rate_paise": 3000}
            ],
        },
    )
    po_id = po_res.json()["id"]

    # 1. Add line item
    add_item_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/items",
        json={
            "product_id": "MED-000103",
            "product_name": "Pan 40",
            "ordered_quantity": 40,
            "unit": "strip",
            "unit_rate_paise": 4500,
        },
    )
    assert add_item_res.status_code == 200
    po_updated = add_item_res.json()
    assert len(po_updated["items"]) == 2
    assert po_updated["total_ordered_units"] == 90
    assert po_updated["estimated_total_paise"] == (50 * 3000) + (40 * 4500)

    # 2. Update line item (modify item at index 0)
    upd_item_res = client.patch(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/items/0",
        json={"ordered_quantity": 80, "unit_rate_paise": 2800},
    )
    assert upd_item_res.status_code == 200
    po_upd2 = upd_item_res.json()
    assert po_upd2["items"][0]["ordered_quantity"] == 80
    assert po_upd2["items"][0]["line_total_paise"] == 80 * 2800

    # 3. Remove line item (remove index 1)
    del_item_res = client.delete(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/items/1")
    assert del_item_res.status_code == 200
    po_upd3 = del_item_res.json()
    assert len(po_upd3["items"]) == 1

    # 4. Cannot remove the only remaining line item
    del_last_res = client.delete(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/items/0")
    assert del_last_res.status_code == 400
    assert del_last_res.json()["detail"]["code"] == "CANNOT_REMOVE_LAST_ITEM"


# -----------------------------------------------------------------------------
# 4. GOODS RECEIPT, INVENTORY & IDEMPOTENCY TESTS
# -----------------------------------------------------------------------------
def test_goods_receipt_posting_and_idempotency():
    # 1. Setup Supplier & Sent PO
    sup_res = client.post(
        f"/api/v1/stores/{STORE_ID}/suppliers",
        json={"name": "Balaji Drug Agencies", "contact_person": "M. Srinivas", "phone": "9885054321"},
    )
    sup_id = sup_res.json()["id"]

    po_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders",
        json={
            "supplier_id": sup_id,
            "items": [
                {"product_id": "MED-000103", "product_name": "Pan 40", "ordered_quantity": 100, "unit_rate_paise": 5000}
            ],
        },
    )
    po_id = po_res.json()["id"]
    client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/send")

    # 2. Record Partial Goods Receipt (60 strips received, 5 damaged/short -> 55 accepted)
    receipt_payload = {
        "invoice_number": "INV-2026-9912",
        "items": [
            {
                "product_id": "MED-000103",
                "product_name": "Pan 40",
                "received_now": 60,
                "damaged_or_short": 5,
                "batch_number": "PN-2026-X",
                "expiry_date": "2028-09",
                "damage_reason": "5 boxes crushed in transport transit",
            }
        ],
        "verified_by": "Aditya (Pharmacist)",
    }
    idempotency_key = "idemp_receipt_test_001"
    gr_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/receipts",
        json=receipt_payload,
        headers={"Idempotency-Key": idempotency_key},
    )
    assert gr_res.status_code == 201
    gr = gr_res.json()
    assert gr["po_status_after_receipt"] == "Partially Received"
    assert len(gr["stock_movements"]) == 1
    # Stock movement quantity must be exactly accepted quantity: 60 - 5 = 55
    assert gr["stock_movements"][0]["quantity"] == 55
    assert gr["stock_movements"][0]["batch_number"] == "PN-2026-X"

    # 3. Verify Idempotency: Repeating exact request returns cached 200 without duplication
    gr_repeat = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/receipts",
        json=receipt_payload,
        headers={"Idempotency-Key": idempotency_key},
    )
    assert gr_repeat.status_code == 200
    assert gr_repeat.json()["id"] == gr["id"]

    po_status = client.get(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}").json()
    assert po_status["total_received_units"] == 60  # Only counted once

    # 4. Fulfill Remainder (40 strips received)
    second_gr = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/receipts",
        json={
            "invoice_number": "INV-2026-9915",
            "items": [
                {
                    "product_id": "MED-000103",
                    "product_name": "Pan 40",
                    "received_now": 40,
                    "damaged_or_short": 0,
                    "batch_number": "PN-2026-Y",
                    "expiry_date": "2028-11",
                }
            ],
            "verified_by": "Aditya (Pharmacist)",
        },
    )
    assert second_gr.status_code == 201
    assert second_gr.json()["po_status_after_receipt"] == "Received"

    # Check updated PO status
    po_final = client.get(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}").json()
    assert po_final["status"] == "Received"
    assert po_final["total_received_units"] == 100

    # 5. Invariant check: Cannot cancel PO that already has recorded goods receipts
    cancel_attempt = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/cancel")
    assert cancel_attempt.status_code == 400
    assert cancel_attempt.json()["detail"]["code"] == "PO_HAS_RECEIPTS"


# -----------------------------------------------------------------------------
# 5. PURCHASE ORDER CANCELLATION & IMMUTABILITY
# -----------------------------------------------------------------------------
def test_purchase_order_cancellation():
    sup_res = client.post(
        f"/api/v1/stores/{STORE_ID}/suppliers",
        json={"name": "Reddy & Sons", "contact_person": "P. Venkat", "phone": "9700098765"},
    )
    sup_id = sup_res.json()["id"]

    po_res = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders",
        json={
            "supplier_id": sup_id,
            "items": [{"product_id": "MED-000106", "product_name": "Telma 40", "ordered_quantity": 20, "unit_rate_paise": 8000}],
        },
    )
    po_id = po_res.json()["id"]

    # 1. Cancel Draft PO
    cancel_res = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/cancel")
    assert cancel_res.status_code == 200
    assert cancel_res.json()["status"] == "Cancelled"

    # 2. Cannot send a cancelled PO
    send_attempt = client.post(f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/send")
    assert send_attempt.status_code == 400

    # 3. Cannot modify items on a cancelled PO
    add_item_attempt = client.post(
        f"/api/v1/stores/{STORE_ID}/purchase-orders/{po_id}/items",
        json={"product_id": "MED-000107", "product_name": "Cipro 500", "ordered_quantity": 10, "unit_rate_paise": 2000},
    )
    assert add_item_attempt.status_code == 400

