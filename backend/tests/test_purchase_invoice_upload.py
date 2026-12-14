"""Comprehensive tests for Module 4 Phase 3: Invoice Upload, Storage and Preview."""

import io
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock
import pytest
from fastapi import HTTPException
from starlette.requests import Request
from starlette.testclient import TestClient

from app.main import app
from app.modules.purchase_invoice_scanning.models import InvoiceStatus
from app.modules.purchase_invoice_scanning.storage import (
    MAX_FILE_SIZE_BYTES,
    MAX_UPLOAD_REQUEST_SIZE_BYTES,
    compute_sha256,
    detect_and_validate_format,
    extract_upload_payload,
    get_base_upload_dir,
    resolve_safe_file_path,
    sanitize_filename,
    save_invoice_file,
)


from tests.mock_pg import MockPgPool


@pytest.fixture(autouse=True)
def cleanup_temp_invoices():
    """Ensure temporary upload sessions are cleared between tests."""
    from app.modules.purchase_invoice_scanning.router import _temp_invoices
    _temp_invoices.clear()
    yield
    _temp_invoices.clear()


@pytest.fixture
def mock_db(tmp_path, monkeypatch):
    """Create in-memory simulated AsyncDatabase and PgPool for testing endpoints."""
    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(tmp_path))
    monkeypatch.setenv("PURCHASE_INVOICE_TEMP_DIR", str(tmp_path / "temp"))
    db = MagicMock()
    collection = MagicMock()
    db.__getitem__.return_value = collection
    
    storage: dict[str, dict] = {}

    async def mock_insert_one(doc):
        key = doc.get("id") or doc.get("_id")
        storage[key] = doc
        res = MagicMock()
        res.inserted_id = key
        return res

    mock_insert_mock = AsyncMock(side_effect=mock_insert_one)
    collection.insert_one = mock_insert_mock

    async def on_pg_insert(row):
        db.__getitem__("purchase_invoices")
        if hasattr(mock_insert_mock, "side_effect") and isinstance(mock_insert_mock.side_effect, Exception):
            raise mock_insert_mock.side_effect
        await mock_insert_mock(row)

    pg_pool = MockPgPool(insert_callback=on_pg_insert)
    db.pg_pool = pg_pool
    app.state.pg_pool = pg_pool
    app.state.db = db

    async def mock_find_one(query):
        for doc in storage.values():
            match = True
            for k, v in query.items():
                if k == "status" and isinstance(v, dict) and "$ne" in v:
                    if doc.get("status") == v["$ne"]:
                        match = False
                elif doc.get(k) != v:
                    match = False
            if match:
                return doc
        return None

    async def mock_count_documents(query):
        count = 0
        for doc in storage.values():
            match = True
            for k, v in query.items():
                if doc.get(k) != v:
                    match = False
            if match:
                count += 1
        return count

    def mock_find(query):
        matching = []
        for doc in storage.values():
            match = True
            for k, v in query.items():
                if doc.get(k) != v:
                    match = False
            if match:
                matching.append(doc)
        
        class AsyncCursor:
            def __init__(self, items):
                self.items = items
                self.idx = 0
            def __aiter__(self):
                return self
            async def __anext__(self):
                if self.idx < len(self.items):
                    item = self.items[self.idx]
                    self.idx += 1
                    return item
                raise StopAsyncIteration
            def sort(self, *args, **kwargs):
                return self
            def skip(self, *args, **kwargs):
                return self
            def limit(self, *args, **kwargs):
                return self

        return AsyncCursor(matching)

    collection.find_one = AsyncMock(side_effect=mock_find_one)
    collection.count_documents = AsyncMock(side_effect=mock_count_documents)
    collection.find = MagicMock(side_effect=mock_find)

    return db


def create_multipart_payload(field_name: str, filename: str, content_type: str, data: bytes, fields: dict = None) -> tuple[bytes, str]:
    boundary = "----WebKitFormBoundaryTest7MA4YWxkTrZu0gW"
    lines = []
    if fields:
        for k, v in fields.items():
            lines.append(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n".encode("utf-8"))
    
    file_header = (
        f"--{boundary}\r\n"
        f"Content-Disposition: form-data; name=\"{field_name}\"; filename=\"{filename}\"\r\n"
        f"Content-Type: {content_type}\r\n\r\n"
    ).encode("utf-8")
    lines.append(file_header + data + b"\r\n")
    lines.append(f"--{boundary}--\r\n".encode("utf-8"))
    
    return b"".join(lines), f"multipart/form-data; boundary={boundary}"


# --- Unit Tests for Storage & Validation ---

def test_sanitize_filename():
    assert sanitize_filename("../../../secret.pdf") == "secret.pdf"
    assert sanitize_filename("my invoice file (1).pdf") == "my_invoice_file__1_.pdf"
    assert sanitize_filename("..hidden.png") == "invoice_..hidden.png"
    assert sanitize_filename("") == "invoice_file"


def test_detect_and_validate_format_valid():
    pdf_bytes = b"%PDF-1.4 header\nsome content\n%%EOF"
    assert detect_and_validate_format(pdf_bytes, "bill.pdf") == "application/pdf"

    jpeg_bytes = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    assert detect_and_validate_format(jpeg_bytes, "camera_photo.jpg") == "image/jpeg"

    png_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
    assert detect_and_validate_format(png_bytes, "scan.png") == "image/png"

    webp_bytes = b"RIFF\x20\x00\x00\x00WEBPVP8 "
    assert detect_and_validate_format(webp_bytes, "snap.webp") == "image/webp"


def test_detect_and_validate_format_rejects_empty():
    with pytest.raises(Exception) as exc_info:
        detect_and_validate_format(b"", "empty.pdf")
    assert "EMPTY_FILE" in str(exc_info.value.detail)


def test_detect_and_validate_format_rejects_unsupported_extension():
    pdf_bytes = b"%PDF-1.4 valid content"
    with pytest.raises(Exception) as exc_info:
        detect_and_validate_format(pdf_bytes, "invoice.exe")
    assert "UNSUPPORTED_FILE_TYPE" in str(exc_info.value.detail)


def test_detect_and_validate_format_rejects_corrupted_magic_bytes():
    fake_pdf = b"NOT_A_REAL_PDF_HEADER"
    with pytest.raises(Exception) as exc_info:
        detect_and_validate_format(fake_pdf, "fake.pdf")
    assert "CORRUPTED_OR_INVALID_FILE" in str(exc_info.value.detail)


def test_detect_and_validate_format_rejects_extension_mismatch():
    with pytest.raises(HTTPException) as exc_info:
        detect_and_validate_format(b"%PDF-1.4 content", "bill.jpg")

    assert exc_info.value.detail["code"] == "FILE_EXTENSION_MISMATCH"


def test_detect_and_validate_format_rejects_oversized_file():
    oversized = b"%PDF-1.4" + b"x" * (MAX_FILE_SIZE_BYTES + 10)
    with pytest.raises(Exception) as exc_info:
        detect_and_validate_format(oversized, "huge.pdf")
    assert "FILE_TOO_LARGE" in str(exc_info.value.detail)


def test_save_invoice_file_and_resolve_safe_path(tmp_path, monkeypatch):
    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(tmp_path))
    pdf_bytes = b"%PDF-1.4 test document content"

    rel_path, safe_name, size, mime = save_invoice_file(
        store_id="store_abc",
        invoice_id="inv_123",
        file_bytes=pdf_bytes,
        original_filename="sample_bill.pdf",
    )

    assert rel_path == "store_abc/inv_123/sample_bill.pdf"
    assert safe_name == "sample_bill.pdf"
    assert size == len(pdf_bytes)
    assert mime == "application/pdf"

    resolved = resolve_safe_file_path(rel_path)
    assert resolved.exists()
    assert resolved.read_bytes() == pdf_bytes


def test_resolve_safe_file_path_blocks_directory_traversal(tmp_path, monkeypatch):
    monkeypatch.setenv("PURCHASE_INVOICE_UPLOAD_DIR", str(tmp_path))
    with pytest.raises(Exception) as exc_info:
        resolve_safe_file_path("../../../windows/system32/cmd.exe")
    assert "PATH_TRAVERSAL_DETECTED" in str(exc_info.value.detail)


# --- API Endpoint Tests ---

def test_upload_purchase_invoice_pdf_success(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    pdf_content = b"%PDF-1.4 sample supplier invoice\nTotal: 1500\n%%EOF"
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="med_invoice_101.pdf",
        content_type="application/pdf",
        data=pdf_content,
        fields={"supplier_name": "Apollo Dist", "invoice_number": "AP-9921"},
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 201
    data = response.json()
    assert data["store_id"] == "store_01"
    assert data["file_name"] == "med_invoice_101.pdf"
    assert data["content_type"] == "application/pdf"
    assert data["status"] == "UPLOADED"
    assert data["is_duplicate"] is False
    assert data["file_hash"] == compute_sha256(pdf_content)
    assert "/file" in data["preview_url"]
    # Upload must NOT insert records into PostgreSQL
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0
    detail_res = client.get(f"/api/v1/stores/store_01/purchase-invoices/{data['invoice_id']}")
    assert detail_res.status_code == 200
    assert detail_res.json()["invoice_date"] is None


def test_upload_without_invoice_details_keeps_business_fields_empty(mock_db):
    app.state.db = mock_db
    client = TestClient(app)
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 invoice without metadata\n%%EOF",
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 201
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0
    detail_res = client.get(f"/api/v1/stores/store_01/purchase-invoices/{response.json()['invoice_id']}")
    assert detail_res.status_code == 200
    stored_invoice = detail_res.json()
    assert stored_invoice["supplier_name"] is None
    assert stored_invoice["invoice_number"] is None
    assert stored_invoice["invoice_date"] is None
    assert stored_invoice["subtotal"] is None
    assert stored_invoice["total_amount"] is None


def test_manual_invoice_entry_saves_validated_draft_without_stock_changes(mock_db):
    app.state.db = mock_db
    client = TestClient(app)
    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/manual",
        json={
            "supplier_name": "User-entered supplier",
            "supplier_gstin": "29ABCDE1234F1Z5",
            "invoice_number": "INV-USER-001",
            "invoice_date": "2026-10-20",
            "items": [
                {
                    "raw_medicine_name": "User-entered medicine",
                    "batch_number": "BATCH-1",
                    "expiry_date": "2027-10",
                    "quantity": 2,
                    "unit": "box",
                    "pack_size": 10,
                    "unit_cost_price": 25,
                    "tax_rate": 10,
                }
            ],
        },
    )

    assert response.status_code == 201, response.text
    draft = response.json()
    assert draft["supplier_name"] == "User-entered supplier"
    assert draft["invoice_number"] == "INV-USER-001"
    assert draft["status"] == "REVIEW_REQUIRED"
    assert draft["items"][0]["line_total"] == 55
    assert draft["total_amount"] == 55
    collection = mock_db.__getitem__.return_value
    stored = collection.insert_one.await_args.args[0]
    assert stored["stock_posted_at"] is None
    assert mock_db.__getitem__.call_args_list
    assert all(call.args[0] == "purchase_invoices" for call in mock_db.__getitem__.call_args_list)


def test_manual_invoice_entry_rejects_invalid_totals(mock_db):
    app.state.db = mock_db
    client = TestClient(app)
    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/manual",
        json={
            "supplier_name": "Entered supplier",
            "invoice_number": "INV-USER-002",
            "total_amount": 1000,
            "items": [
                {
                    "raw_medicine_name": "Entered medicine",
                    "batch_number": "BATCH-2",
                    "expiry_date": "2027-10",
                    "quantity": 1,
                    "unit": "strip",
                    "pack_size": 1,
                    "unit_cost_price": 10,
                }
            ],
        },
    )

    assert response.status_code == 422
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0


def test_purchase_invoice_ocr_returns_not_configured_without_state_changes(mock_db, monkeypatch):
    monkeypatch.setattr("app.modules.purchase_invoice_scanning.ocr.local_ocr_available", lambda: False)
    from app.core.config import get_settings
    curr_settings = get_settings()
    monkeypatch.setattr(curr_settings, "nvidia_api_key", "")
    monkeypatch.setattr(curr_settings, "openai_api_key", "")
    app.state.db = mock_db
    response = TestClient(app).post(
        "/api/v1/stores/store_01/purchase-invoices/invoice-1/process"
    )

    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "OCR_NOT_CONFIGURED"
    mock_db.__getitem__.assert_not_called()


def test_upload_rejects_invalid_invoice_date_without_creating_record(mock_db):
    app.state.db = mock_db
    client = TestClient(app)
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invalid_date.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 valid test content",
        fields={"invoice_date": "not-a-date"},
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 400
    assert response.json()["detail"]["code"] == "INVALID_INVOICE_DATE"
    mock_db.__getitem__.return_value.insert_one.assert_not_awaited()


def test_upload_purchase_invoice_camera_photo_jpeg(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    # Simulated camera photo JPEG
    jpeg_content = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00" + b"CAMERA_IMAGE_DATA_12345"
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="camera_capture_001.jpg",
        content_type="image/jpeg",
        data=jpeg_content,
        fields={"supplier_name": "Balaji Pharma"},
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 201
    data = response.json()
    assert data["content_type"] == "image/jpeg"
    assert data["file_name"] == "camera_capture_001.jpg"
    assert data["status"] == "UPLOADED"


def test_upload_purchase_invoice_camera_photo_png(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    png_content = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + b"PNG_RAW_IMAGE_DATA"
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="gallery_photo.png",
        content_type="image/png",
        data=png_content,
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 201
    assert response.json()["content_type"] == "image/png"


def test_upload_detects_duplicate_document(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    pdf_content = b"%PDF-1.4 identical invoice content\n%%EOF"
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_dup.pdf",
        content_type="application/pdf",
        data=pdf_content,
    )

    # First upload
    res1 = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    assert res1.status_code == 201
    assert res1.json()["is_duplicate"] is False

    # Second upload with identical bytes while the first is still an unsaved
    # review draft: the draft is replaced so the same photo can be scanned again.
    res2 = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    assert res2.status_code == 201
    assert res2.json()["invoice_id"] != res1.json()["invoice_id"]
    from app.modules.purchase_invoice_scanning.router import _temp_invoices
    assert res1.json()["invoice_id"] not in _temp_invoices
    assert res2.json()["invoice_id"] in _temp_invoices
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0


def test_upload_rejects_document_already_saved(mock_db, monkeypatch):
    """A bill that was confirmed and saved can never be uploaded again."""
    app.state.db = mock_db
    client = TestClient(app)

    async def saved_invoice(_pool, _store_id, _file_hash):
        return {"id": "PINV-2026-SAVED1"}

    import importlib

    router_module = importlib.import_module("app.modules.purchase_invoice_scanning.router")
    monkeypatch.setattr(router_module, "find_invoice_by_file_hash", saved_invoice)
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_saved.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 already saved invoice\n%%EOF",
    )
    res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    assert res.status_code == 409
    assert res.json()["detail"]["code"] == "DUPLICATE_INVOICE_FILE"
    assert res.json()["detail"]["invoice_id"] == "PINV-2026-SAVED1"


def test_upload_rejects_duplicate_supplier_invoice_reference(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    first_payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_first.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 first document\n%%EOF",
        fields={"supplier_name": "Example Supplier", "invoice_number": "SUP-100"},
    )
    first_response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=first_payload,
        headers={"Content-Type": content_type},
    )
    assert first_response.status_code == 201

    second_payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_second.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 second document\n%%EOF",
        fields={"supplier_name": "Example Supplier", "invoice_number": "SUP-100"},
    )
    second_response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=second_payload,
        headers={"Content-Type": content_type},
    )

    assert second_response.status_code == 409
    assert second_response.json()["detail"]["code"] == "DUPLICATE_INVOICE_REFERENCE"
    assert second_response.json()["detail"]["invoice_id"] == first_response.json()["invoice_id"]
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0


def test_upload_normalizes_supplier_invoice_reference_before_duplicate_check(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    first_payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_normalized_first.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 normalized first\n%%EOF",
        fields={"supplier_name": "Example Supplier", "invoice_number": "SUP-200"},
    )
    first_response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=first_payload,
        headers={"Content-Type": content_type},
    )
    assert first_response.status_code == 201

    second_payload, content_type = create_multipart_payload(
        field_name="file",
        filename="invoice_normalized_second.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 normalized second\n%%EOF",
        fields={"supplier_name": " Example Supplier ", "invoice_number": " SUP-200 "},
    )
    second_response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=second_payload,
        headers={"Content-Type": content_type},
    )

    assert second_response.status_code == 409
    assert second_response.json()["detail"]["code"] == "DUPLICATE_INVOICE_REFERENCE"
    assert second_response.json()["detail"]["invoice_id"] == first_response.json()["invoice_id"]
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0


def test_upload_cancel_removes_temp_stored_file(mock_db, tmp_path):
    app.state.db = mock_db
    client = TestClient(app)
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="cancel_failure.pdf",
        content_type="application/pdf",
        data=b"%PDF-1.4 test cancel cleanup\n%%EOF",
    )

    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    assert upload_res.status_code == 201
    inv_id = upload_res.json()["invoice_id"]
    from app.modules.purchase_invoice_scanning.router import _temp_invoices
    file_path = Path(_temp_invoices[inv_id]["file_path"])
    assert file_path.exists()

    cancel_res = client.post(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/cancel")
    assert cancel_res.status_code == 200
    assert not file_path.exists()
    assert inv_id not in _temp_invoices
    assert mock_db.__getitem__.return_value.insert_one.await_count == 0


def test_upload_rejects_oversized_request_before_parsing(mock_db):
    app.state.db = mock_db
    client = TestClient(app)
    oversized_body = b"%PDF-1.4" + b"x" * MAX_UPLOAD_REQUEST_SIZE_BYTES

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=oversized_body,
        headers={
            "Content-Type": "application/pdf",
            "X-File-Name": "oversized.pdf",
        },
    )

    assert response.status_code == 413
    assert response.json()["detail"]["code"] == "REQUEST_TOO_LARGE"


@pytest.mark.anyio
async def test_upload_stream_limit_applies_without_content_length():
    body = b"%PDF-1.4" + b"x" * MAX_UPLOAD_REQUEST_SIZE_BYTES
    scope = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": "POST",
        "scheme": "http",
        "path": "/upload",
        "raw_path": b"/upload",
        "query_string": b"",
        "headers": [
            (b"content-type", b"application/pdf"),
            (b"x-file-name", b"oversized.pdf"),
        ],
        "client": ("test", 123),
        "server": ("test", 80),
    }

    async def receive():
        return {"type": "http.request", "body": body, "more_body": False}

    request = Request(scope, receive)
    with pytest.raises(HTTPException) as exc_info:
        await extract_upload_payload(request)

    assert exc_info.value.status_code == 413
    assert exc_info.value.detail["code"] == "REQUEST_TOO_LARGE"


def test_upload_rejects_unsupported_file_type(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="malicious.exe",
        content_type="application/x-msdownload",
        data=b"MZ\x90\x00binary content",
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 400
    assert response.json()["detail"]["code"] == "UNSUPPORTED_FILE_TYPE"


def test_upload_rejects_corrupted_file(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="corrupted.pdf",
        content_type="application/pdf",
        data=b"THIS_IS_CORRUPT_NOT_PDF",
    )

    response = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )

    assert response.status_code == 400
    assert response.json()["detail"]["code"] == "CORRUPTED_OR_INVALID_FILE"


def test_preview_stored_invoice_file_stream(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    pdf_content = b"%PDF-1.4 preview test stream\n%%EOF"
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="stream_test.pdf",
        content_type="application/pdf",
        data=pdf_content,
    )

    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]

    # Retrieve file preview
    preview_res = client.get(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/file")
    assert preview_res.status_code == 200
    assert preview_res.content == pdf_content
    assert preview_res.headers["content-type"] == "application/pdf"
    assert "inline" in preview_res.headers.get("content-disposition", "")


def test_preview_file_not_found(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    response = client.get("/api/v1/stores/store_01/purchase-invoices/non_existent_id/file")
    assert response.status_code == 404
    assert response.json()["detail"]["code"] == "INVOICE_NOT_FOUND"


def test_list_and_get_purchase_invoices(mock_db):
    app.state.db = mock_db
    client = TestClient(app)

    pdf_content = b"%PDF-1.4 item listing test\n%%EOF"
    payload, content_type = create_multipart_payload(
        field_name="file",
        filename="list_test.pdf",
        content_type="application/pdf",
        data=pdf_content,
        fields={"supplier_name": "Apollo Care", "invoice_number": "INV-7711"},
    )

    upload_res = client.post(
        "/api/v1/stores/store_01/purchase-invoices/upload",
        content=payload,
        headers={"Content-Type": content_type},
    )
    inv_id = upload_res.json()["invoice_id"]

    # List endpoint before confirmation: should NOT list unconfirmed temp invoice from DB
    list_res = client.get("/api/v1/stores/store_01/purchase-invoices/")
    assert list_res.status_code == 200
    assert list_res.json()["total_count"] == 0

    # Detail endpoint: accessible as active temp session
    detail_res = client.get(f"/api/v1/stores/store_01/purchase-invoices/{inv_id}")
    assert detail_res.status_code == 200
    detail_data = detail_res.json()
    assert detail_data["id"] == inv_id
    assert detail_data["supplier_name"] == "Apollo Care"
    assert detail_data["invoice_number"] == "INV-7711"
    assert detail_data["invoice_date"] is None
    assert detail_data["status"] == "UPLOADED"

    # Update draft items
    update_res = client.put(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}",
        json={
            "invoice_number": "INV-7711",
            "invoice_date": "2026-10-22",
            "total_amount": 168.0,
            "items": [
                {
                    "raw_medicine_name": "Paracetamol 500mg",
                    "batch_number": "B123",
                    "expiry_date": "2027-12-31",
                    "quantity": 10.0,
                    "unit": "strips",
                    "pack_size": 1.0,
                    "mrp": 20.0,
                    "unit_cost_price": 15.0,
                    "tax_rate": 12.0,
                    "line_total": 168.0,
                }
            ],
        },
    )
    assert update_res.status_code == 200

    # Confirm invoice to persist into DB
    confirm_res = client.post(
        f"/api/v1/stores/store_01/purchase-invoices/{inv_id}/confirm",
        json={"idempotency_key": "inward-confirm-uuid-7711"},
    )
    assert confirm_res.status_code == 200
    assert confirm_res.json()["status"] == "CONFIRMED"

    # After confirmation, it appears in permanent database list
    list_after = client.get("/api/v1/stores/store_01/purchase-invoices/")
    assert list_after.status_code == 200
    assert list_after.json()["total_count"] == 1
    assert any(item["id"] == inv_id for item in list_after.json()["items"])
