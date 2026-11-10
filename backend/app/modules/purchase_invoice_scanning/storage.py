"""Storage management, file validation, and secure retrieval for Module 4."""

import hashlib
import os
from pathlib import Path
import re
from typing import Optional, Tuple
from email.parser import BytesParser
from email.policy import default

from fastapi import HTTPException, Request

# Configuration defaults
MAX_FILE_SIZE_BYTES = 10 * 1024 * 1024  # 10 Megabytes
MAX_UPLOAD_REQUEST_SIZE_BYTES = MAX_FILE_SIZE_BYTES + 64 * 1024
ALLOWED_EXTENSIONS = {".pdf", ".jpg", ".jpeg", ".png", ".webp"}

# Base upload directory relative to backend root
DEFAULT_UPLOAD_DIR = Path(__file__).resolve().parent.parent.parent.parent / "uploads" / "purchase_invoices"


def get_base_upload_dir() -> Path:
    """Return configured or default base upload directory and ensure it exists."""
    upload_dir_env = os.getenv("PURCHASE_INVOICE_UPLOAD_DIR")
    base_dir = Path(upload_dir_env).resolve() if upload_dir_env else DEFAULT_UPLOAD_DIR.resolve()
    base_dir.mkdir(parents=True, exist_ok=True)
    return base_dir


def sanitize_filename(filename: str) -> str:
    """Sanitize filename to prevent directory traversal and remove invalid characters."""
    base_name = Path(filename).name
    cleaned = re.sub(r"[^a-zA-Z0-9_.-]", "_", base_name)
    if not cleaned or cleaned.startswith("."):
        cleaned = f"invoice_{cleaned}" if cleaned else "invoice_file"
    return cleaned


def detect_and_validate_format(file_bytes: bytes, filename: str) -> str:
    """Validate magic bytes, extension, and return canonical MIME content type."""
    if not file_bytes:
        raise HTTPException(
            status_code=400,
            detail={"code": "EMPTY_FILE", "message": "Uploaded file is empty"},
        )

    if len(file_bytes) > MAX_FILE_SIZE_BYTES:
        raise HTTPException(
            status_code=400,
            detail={
                "code": "FILE_TOO_LARGE",
                "message": f"File size ({len(file_bytes)} bytes) exceeds the maximum allowed limit of {MAX_FILE_SIZE_BYTES} bytes (10MB)",
            },
        )

    ext = Path(filename).suffix.lower()
    if ext not in ALLOWED_EXTENSIONS:
        raise HTTPException(
            status_code=400,
            detail={
                "code": "UNSUPPORTED_FILE_TYPE",
                "message": f"Unsupported file extension '{ext}'. Allowed extensions: PDF, JPG, JPEG, PNG, WEBP.",
            },
        )

    # Magic byte verification
    if file_bytes.startswith(b"%PDF-"):
        content_type = "application/pdf"
    elif file_bytes.startswith(b"\xff\xd8\xff"):
        content_type = "image/jpeg"
    elif file_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        content_type = "image/png"
    elif file_bytes.startswith(b"RIFF") and len(file_bytes) >= 12 and file_bytes[8:12] == b"WEBP":
        content_type = "image/webp"
    else:
        raise HTTPException(
            status_code=400,
            detail={
                "code": "CORRUPTED_OR_INVALID_FILE",
                "message": "File header/magic bytes do not match expected format (PDF, JPEG, PNG, WEBP). The file may be corrupted.",
            },
        )

    valid_extensions = {
        "application/pdf": {".pdf"},
        "image/jpeg": {".jpg", ".jpeg"},
        "image/png": {".png"},
        "image/webp": {".webp"},
    }
    if ext not in valid_extensions[content_type]:
        raise HTTPException(
            status_code=400,
            detail={
                "code": "FILE_EXTENSION_MISMATCH",
                "message": f"File extension '{ext}' does not match detected content type '{content_type}'.",
            },
        )
    return content_type


def compute_sha256(content: bytes) -> str:
    """Compute SHA-256 checksum of document bytes."""
    return hashlib.sha256(content).hexdigest()


def save_invoice_file(
    store_id: str,
    invoice_id: str,
    file_bytes: bytes,
    original_filename: str,
) -> Tuple[str, str, int, str]:
    """Securely write file to tenant-isolated storage path.
    
    Returns:
        (relative_storage_path, safe_filename, file_size_bytes, content_type)
    """
    safe_name = sanitize_filename(original_filename)
    content_type = detect_and_validate_format(file_bytes, safe_name)
    base_dir = get_base_upload_dir()

    # Isolated directory per store and invoice
    target_dir = base_dir / sanitize_filename(store_id) / sanitize_filename(invoice_id)
    target_dir.mkdir(parents=True, exist_ok=True)

    target_path = target_dir / safe_name
    target_path.write_bytes(file_bytes)

    # Store relative path for database portability
    relative_path = f"{sanitize_filename(store_id)}/{sanitize_filename(invoice_id)}/{safe_name}"
    return relative_path, safe_name, len(file_bytes), content_type


DEFAULT_TEMP_DIR = Path(__file__).resolve().parent.parent.parent.parent / "uploads" / "temp"


def get_base_temp_dir() -> Path:
    """Return configured or default base temporary upload directory and ensure it exists."""
    temp_dir_env = os.getenv("PURCHASE_INVOICE_TEMP_DIR")
    base_dir = Path(temp_dir_env).resolve() if temp_dir_env else DEFAULT_TEMP_DIR.resolve()
    base_dir.mkdir(parents=True, exist_ok=True)
    return base_dir


def save_temp_invoice_file(
    store_id: str,
    temp_id: str,
    file_bytes: bytes,
    original_filename: str,
) -> Tuple[str, str, int, str]:
    """Write uploaded file to temporary staging storage (no database record created)."""
    safe_name = sanitize_filename(original_filename)
    content_type = detect_and_validate_format(file_bytes, safe_name)
    base_dir = get_base_temp_dir()

    target_dir = base_dir / sanitize_filename(store_id) / sanitize_filename(temp_id)
    target_dir.mkdir(parents=True, exist_ok=True)

    target_path = target_dir / safe_name
    target_path.write_bytes(file_bytes)

    relative_path = f"temp/{sanitize_filename(store_id)}/{sanitize_filename(temp_id)}/{safe_name}"
    return relative_path, safe_name, len(file_bytes), content_type


def promote_temp_invoice_file(
    temp_relative_path: str,
    store_id: str,
    invoice_id: str,
) -> str:
    """Move file from temporary storage to permanent invoice storage upon final confirmation."""
    import shutil
    base_upload_dir = get_base_upload_dir()
    base_temp_dir = get_base_temp_dir()

    clean_rel = temp_relative_path.removeprefix("temp/").removeprefix("temp\\")
    src_file = (base_temp_dir / clean_rel).resolve()

    if not src_file.exists():
        direct = (base_upload_dir / temp_relative_path).resolve()
        if direct.exists():
            return temp_relative_path
        raise HTTPException(
            status_code=404,
            detail={"code": "TEMP_FILE_NOT_FOUND", "message": "Temporary file not found"},
        )

    safe_store = sanitize_filename(store_id)
    safe_inv = sanitize_filename(invoice_id)
    target_dir = base_upload_dir / safe_store / safe_inv
    target_dir.mkdir(parents=True, exist_ok=True)
    target_file = target_dir / src_file.name

    shutil.move(str(src_file), str(target_file))

    try:
        parent_dir = src_file.parent
        if parent_dir.exists() and not list(parent_dir.iterdir()):
            parent_dir.rmdir()
    except Exception:
        pass

    return f"{safe_store}/{safe_inv}/{src_file.name}"


def cleanup_temp_invoice_file(temp_relative_path: str) -> None:
    """Safely delete a temporary invoice file and its parent session directory."""
    base_temp_dir = get_base_temp_dir()
    clean_rel = temp_relative_path.removeprefix("temp/").removeprefix("temp\\")
    src_file = (base_temp_dir / clean_rel).resolve()
    if src_file.is_relative_to(base_temp_dir) and src_file.exists():
        parent_dir = src_file.parent
        src_file.unlink(missing_ok=True)
        try:
            if parent_dir.exists() and not list(parent_dir.iterdir()):
                parent_dir.rmdir()
        except Exception:
            pass


def resolve_safe_file_path(relative_path: str) -> Path:
    """Resolve and verify that a file path exists safely inside the upload or temp root."""
    base_upload_dir = get_base_upload_dir()
    base_temp_dir = get_base_temp_dir()

    if relative_path.startswith("temp/") or relative_path.startswith("temp\\"):
        clean_rel = relative_path.removeprefix("temp/").removeprefix("temp\\")
        resolved = (base_temp_dir / clean_rel).resolve()
        if not resolved.is_relative_to(base_temp_dir):
            raise HTTPException(
                status_code=403,
                detail={"code": "PATH_TRAVERSAL_DETECTED", "message": "Access denied: Invalid file path"},
            )
        if not resolved.is_file():
            raise HTTPException(
                status_code=404,
                detail={"code": "FILE_NOT_FOUND", "message": "The requested invoice file does not exist on storage"},
            )
        return resolved

    resolved = (base_upload_dir / relative_path).resolve()
    if not resolved.is_relative_to(base_upload_dir):
        # Fallback check in temp dir
        temp_candidate = (base_temp_dir / relative_path).resolve()
        if temp_candidate.is_relative_to(base_temp_dir) and temp_candidate.is_file():
            return temp_candidate
        raise HTTPException(
            status_code=403,
            detail={"code": "PATH_TRAVERSAL_DETECTED", "message": "Access denied: Invalid file path"},
        )

    if not resolved.is_file():
        temp_candidate = (base_temp_dir / relative_path).resolve()
        if temp_candidate.is_relative_to(base_temp_dir) and temp_candidate.is_file():
            return temp_candidate
        raise HTTPException(
            status_code=404,
            detail={"code": "FILE_NOT_FOUND", "message": "The requested invoice file does not exist on storage"},
        )

    return resolved


async def extract_upload_payload(request: Request) -> Tuple[bytes, str, dict[str, str]]:
    """Extract uploaded bytes, filename, and form fields supporting both multipart and raw streaming."""
    raw_content_type = request.headers.get("content-type", "").strip()

    content_length = request.headers.get("content-length")
    if content_length is not None:
        try:
            if int(content_length) > MAX_UPLOAD_REQUEST_SIZE_BYTES:
                raise HTTPException(
                    status_code=413,
                    detail={
                        "code": "REQUEST_TOO_LARGE",
                        "message": "Upload request exceeds the allowed size limit",
                    },
                )
        except ValueError:
            pass

    body = bytearray()
    async for chunk in request.stream():
        if len(body) + len(chunk) > MAX_UPLOAD_REQUEST_SIZE_BYTES:
            raise HTTPException(
                status_code=413,
                detail={
                    "code": "REQUEST_TOO_LARGE",
                    "message": "Upload request exceeds the allowed size limit",
                },
            )
        body.extend(chunk)
    body_bytes = bytes(body)

    # 1. Direct binary upload (e.g. mobile photo stream or direct raw file PUT/POST)
    if not raw_content_type.startswith("multipart/form-data"):
        filename = (
            request.headers.get("x-file-name")
            or request.query_params.get("filename")
            or "invoice_document"
        )
        return body_bytes, filename, dict(request.query_params)

    # 2. Standard multipart/form-data upload
    header_block = f"Content-Type: {raw_content_type}\r\n\r\n".encode("utf-8")
    msg = BytesParser(policy=default).parsebytes(header_block + body_bytes)

    file_bytes: Optional[bytes] = None
    filename: Optional[str] = None
    fields: dict[str, str] = {}

    for part in msg.iter_parts():
        disp = part.get("Content-Disposition", "")
        name_match = re.search(r'name="([^"]+)"', disp)
        filename_match = re.search(r'filename="([^"]+)"', disp)
        
        if filename_match:
            filename = filename_match.group(1)
            file_bytes = part.get_payload(decode=True) or b""
        elif name_match:
            payload = part.get_payload(decode=True)
            if payload is not None:
                fields[name_match.group(1)] = payload.decode("utf-8", errors="replace").strip()

    if file_bytes is None:
        raise HTTPException(
            status_code=400,
            detail={"code": "MISSING_FILE_FIELD", "message": "Multipart request did not contain a file part"},
        )

    return file_bytes, filename or "invoice_upload", fields


def remove_invoice_file(relative_path: str) -> None:
    """Remove a stored invoice file without allowing paths outside the upload root."""
    base_dir = get_base_upload_dir()
    resolved = (base_dir / relative_path).resolve()
    if not resolved.is_relative_to(base_dir):
        raise HTTPException(
            status_code=403,
            detail={"code": "PATH_TRAVERSAL_DETECTED", "message": "Access denied: Invalid file path"},
        )
    resolved.unlink(missing_ok=True)
