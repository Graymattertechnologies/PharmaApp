from __future__ import annotations

from pathlib import Path
from shutil import rmtree
from uuid import uuid4

import pytest

BASE = "/api/v1/stores/s1"


@pytest.fixture
def prescription_storage_root(monkeypatch):
    from app.modules.customers_refills_prescriptions import prescription_storage

    root = Path(__file__).resolve().parent.parent / "test_artifacts" / f"prescriptions-{uuid4().hex}"
    root.mkdir(parents=True)
    monkeypatch.setattr(prescription_storage, "_storage_root", lambda: root)
    yield root
    rmtree(root)


def _make_customer(client, *, name="Ramesh Babu", mobile="9876543210", key="c1") -> str:
    response = client.post(
        f"{BASE}/customers",
        json={"name": name, "mobile": mobile},
        headers={"Idempotency-Key": key},
    )
    return response.json()["id"]


def test_prescription_stub_records_with_photo_upload_disabled(client):
    customer_id = _make_customer(client)
    response = client.post(
        f"{BASE}/customers/{customer_id}/prescriptions", json={"notes": "Dr Rao advise"}
    )
    assert response.status_code == 202
    body = response.json()
    assert body["status"] == "phase2_stub"
    assert body["photo_upload_enabled"] is False
    assert body["notes"] == "Dr Rao advise"


def test_prescription_stub_requires_existing_customer(client):
    response = client.post(
        f"{BASE}/customers/unknown/prescriptions", json={"notes": "x"}
    )
    assert response.status_code == 404
    assert response.json()["code"] == "CUSTOMER_NOT_FOUND"


def test_upload_view_and_replace_prescriptions_are_customer_scoped(client, prescription_storage_root):
    customer_a = _make_customer(client, name="Customer A", mobile="9876543210", key="customer-a")
    customer_b = _make_customer(client, name="Customer B", mobile="9876543211", key="customer-b")
    stub = client.post(
        f"{BASE}/customers/{customer_a}/prescriptions", json={"notes": "Keep this note"}
    )
    assert stub.status_code == 202
    prescription_id = stub.json()["id"]

    image_a = b"\xff\xd8\xffcustomer-a-photo"
    image_b = b"\x89PNG\r\n\x1a\ncustomer-b-photo"
    uploaded_a = client.post(
        f"{BASE}/customers/{customer_a}/prescriptions/photo",
        files={"file": ("a.jpg", image_a, "image/jpeg")},
    )
    uploaded_b = client.post(
        f"{BASE}/customers/{customer_b}/prescriptions/photo",
        files={"file": ("b.png", image_b, "image/png")},
    )
    assert uploaded_a.status_code == uploaded_b.status_code == 200
    assert uploaded_a.json()["customer_id"] == customer_a
    assert uploaded_b.json()["customer_id"] == customer_b
    assert uploaded_a.json()["id"] == prescription_id
    assert uploaded_a.json()["notes"] == "Keep this note"

    view_a = client.get(f"{BASE}/customers/{customer_a}/prescriptions/photo")
    view_b = client.get(f"{BASE}/customers/{customer_b}/prescriptions/photo")
    assert view_a.status_code == view_b.status_code == 200
    assert view_a.content == image_a
    assert view_b.content == image_b
    assert view_a.headers["content-type"] == "image/jpeg"
    assert view_b.headers["content-type"] == "image/png"
    assert client.get(f"{BASE}/customers/{customer_a}/prescriptions").json()[0]["photo_upload_enabled"]
    assert client.get(f"{BASE}/customers/{customer_b}/prescriptions").json()[0]["photo_upload_enabled"]

    replacement = b"\xff\xd8\xffreplacement-photo"
    replaced = client.post(
        f"{BASE}/customers/{customer_a}/prescriptions/photo",
        files={"file": ("replacement.jpeg", replacement, "image/jpeg")},
    )
    assert replaced.status_code == 200
    assert replaced.json()["id"] == prescription_id
    assert len(client.get(f"{BASE}/customers/{customer_a}/prescriptions").json()) == 1
    assert client.get(f"{BASE}/customers/{customer_a}/prescriptions/photo").content == replacement
    assert client.get(f"{BASE}/customers/{customer_b}/prescriptions/photo").content == image_b


def test_upload_rejects_non_image_file(client, prescription_storage_root):
    customer_id = _make_customer(client)
    response = client.post(
        f"{BASE}/customers/{customer_id}/prescriptions/photo",
        files={"file": ("fake.jpg", b"not an image", "image/jpeg")},
    )
    assert response.status_code == 422
    assert response.json()["code"] == "INVALID_PRESCRIPTION_IMAGE"
