"""Deleting a saved bill: only bills that were never confirmed can go."""

from pathlib import Path

import pytest
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.db import is_confirmed_invoice
from app.modules.purchase_invoice_scanning.router import _temp_invoices
from tests.mock_pg import MockPgPool
from tests.test_purchase_invoice_upload import create_multipart_payload

STORE = "store_01"
BASE = f"/api/v1/stores/{STORE}/purchase-invoices"


@pytest.fixture
def env(tmp_path, monkeypatch):
    upload_dir = tmp_path / "uploads"
    temp_dir = upload_dir / "temp"
    temp_dir.mkdir(parents=True)
    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(upload_dir))
    monkeypatch.setenv("PURCHASE_INVOICE_TEMP_DIR", str(temp_dir))
    pool = MockPgPool()
    # Earlier tests can leave another pool on the app; use this one for both slots.
    previous = {name: getattr(app.state, name, None) for name in ("pg_pool", "m4_pg_pool")}
    app.state.pg_pool = pool
    app.state.m4_pg_pool = pool
    _temp_invoices.clear()
    yield TestClient(app), pool, upload_dir
    _temp_invoices.clear()
    for name, value in previous.items():
        setattr(app.state, name, value)


def _saved_bill(pool: MockPgPool, upload_dir: Path, invoice_id: str, **extra) -> Path:
    stored = upload_dir / STORE / invoice_id / "bill.jpg"
    stored.parent.mkdir(parents=True)
    stored.write_bytes(b"photo")
    pool.invoices[invoice_id] = {
        "id": invoice_id,
        "store_id": STORE,
        "supplier_name": "Test Agencies",
        "invoice_number": f"N-{invoice_id}",
        "status": "UPLOADED",
        "payment_status": "UNPAID",
        "ocr_image_url": f"{STORE}/{invoice_id}/bill.jpg",
        **extra,
    }
    pool.items.append({"purchase_invoice_id": invoice_id, "product_name": "Test Tab"})
    return stored


def test_an_unconfirmed_bill_and_its_file_are_deleted(env) -> None:
    client, pool, upload_dir = env
    stored = _saved_bill(pool, upload_dir, "PINV-DRAFT-1")

    res = client.delete(f"{BASE}/PINV-DRAFT-1")

    assert res.status_code == 200, res.text
    assert res.json()["status"] == "DELETED"
    assert "PINV-DRAFT-1" not in pool.invoices
    assert pool.items == []
    assert not stored.exists()


@pytest.mark.parametrize(
    "extra",
    [
        {"payment_status": "CONFIRMED"},
        {"status": "CONFIRMED"},
        {"payment_status": "POSTED"},
        {"confirmed_at": "2026-12-10T06:40:50+00:00"},
        {"stock_posted_at": "2026-12-10T06:40:52+00:00"},
    ],
)
def test_a_confirmed_bill_is_kept(env, extra) -> None:
    client, pool, upload_dir = env
    stored = _saved_bill(pool, upload_dir, "PINV-DONE-1", **extra)

    res = client.delete(f"{BASE}/PINV-DONE-1")

    assert res.status_code == 409
    assert res.json()["detail"]["code"] == "INVOICE_ALREADY_CONFIRMED"
    assert "PINV-DONE-1" in pool.invoices
    assert stored.exists()


def test_another_shop_cannot_delete_the_bill(env) -> None:
    client, pool, upload_dir = env
    _saved_bill(pool, upload_dir, "PINV-DRAFT-2")

    res = client.delete("/api/v1/stores/other_store/purchase-invoices/PINV-DRAFT-2")

    assert res.status_code in (403, 404)
    assert "PINV-DRAFT-2" in pool.invoices


def test_an_unsaved_upload_is_deleted_too(env) -> None:
    client, pool, _ = env
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="bill.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 delete me\n%%EOF",
    )
    upload = client.post(f"{BASE}/upload", content=payload, headers={"Content-Type": content_type})
    assert upload.status_code == 201, upload.text
    invoice_id = upload.json()["invoice_id"]
    temp_file = Path(_temp_invoices[invoice_id]["file_path"])

    res = client.delete(f"{BASE}/{invoice_id}")

    assert res.status_code == 200
    assert invoice_id not in _temp_invoices
    assert not temp_file.exists()


def test_deleting_lets_the_same_photo_be_uploaded_again(env) -> None:
    client, pool, upload_dir = env
    data = b"%PDF-1.4 same photo\n%%EOF"
    import hashlib

    _saved_bill(pool, upload_dir, "PINV-DRAFT-3", idempotency_key=hashlib.sha256(data).hexdigest())
    payload, content_type = create_multipart_payload(
        field_name="file", filename="bill.pdf", content_type="application/pdf", data=data
    )
    blocked = client.post(f"{BASE}/upload", content=payload, headers={"Content-Type": content_type})
    assert blocked.status_code == 409
    assert blocked.json()["detail"]["invoice_id"] == "PINV-DRAFT-3"

    assert client.delete(f"{BASE}/PINV-DRAFT-3").status_code == 200
    again = client.post(f"{BASE}/upload", content=payload, headers={"Content-Type": content_type})
    assert again.status_code == 201, again.text


def test_confirmed_check_reads_every_marker() -> None:
    assert not is_confirmed_invoice({"status": "UPLOADED", "payment_status": "UNPAID"})
    assert is_confirmed_invoice({"status": "UPLOADED", "payment_status": "CONFIRMED"})
    assert is_confirmed_invoice({"stock_posted_at": "2026-12-10"})
