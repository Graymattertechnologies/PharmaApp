"""Private, customer-scoped storage for prescription image uploads."""

from __future__ import annotations

import asyncio
import hashlib
import os
import re
from pathlib import Path
from uuid import uuid4

from app.core.config import get_settings

MAX_PRESCRIPTION_BYTES = 10 * 1024 * 1024
_PHOTO_REF = re.compile(r"^[0-9a-f]{32}\.(jpg|png)$")
_PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def _storage_root() -> Path:
    configured = Path(get_settings().prescription_storage_dir)
    if not configured.is_absolute():
        configured = Path(__file__).resolve().parents[3] / configured
    return configured.resolve()


def _scoped_dir(store_id: str, customer_id: str) -> Path:
    root = _storage_root()
    store_key = hashlib.sha256(store_id.encode("utf-8")).hexdigest()
    customer_key = hashlib.sha256(customer_id.encode("utf-8")).hexdigest()
    return root / store_key / customer_key


def validate_image(data: bytes, filename: str | None) -> str:
    if not data:
        raise ValueError("The selected image is empty")
    if len(data) > MAX_PRESCRIPTION_BYTES:
        raise ValueError("Prescription image must be 10 MB or smaller")
    extension = Path(filename or "").suffix.lower()
    if data.startswith(b"\xff\xd8\xff") and extension in {".jpg", ".jpeg"}:
        return "jpg"
    if data.startswith(_PNG_SIGNATURE) and extension == ".png":
        return "png"
    raise ValueError("Choose a valid JPG, JPEG, or PNG image")


async def save_photo(store_id: str, customer_id: str, filename: str | None, data: bytes) -> str:
    extension = validate_image(data, filename)
    photo_ref = f"{uuid4().hex}.{extension}"
    directory = _scoped_dir(store_id, customer_id)
    target = directory / photo_ref
    directory.mkdir(parents=True, exist_ok=True)

    def write() -> None:
        temporary = directory / f".{photo_ref}.tmp"
        try:
            with temporary.open("xb") as file:
                file.write(data)
                file.flush()
                os.fsync(file.fileno())
            temporary.replace(target)
        finally:
            if temporary.exists():
                temporary.unlink()

    await asyncio.to_thread(write)
    return photo_ref


async def delete_photo(store_id: str, customer_id: str, photo_ref: str) -> None:
    path = _photo_path(store_id, customer_id, photo_ref)
    await asyncio.to_thread(path.unlink, missing_ok=True)


async def restore_photo(store_id: str, customer_id: str, photo_ref: str, data: bytes) -> None:
    path = _photo_path(store_id, customer_id, photo_ref)
    await asyncio.to_thread(path.parent.mkdir, parents=True, exist_ok=True)
    await asyncio.to_thread(path.write_bytes, data)


def _photo_path(store_id: str, customer_id: str, photo_ref: str) -> Path:
    if not _PHOTO_REF.fullmatch(photo_ref):
        raise ValueError("Invalid prescription photo reference")
    return _scoped_dir(store_id, customer_id) / photo_ref


async def read_photo(store_id: str, customer_id: str, photo_ref: str) -> tuple[bytes, str]:
    path = _photo_path(store_id, customer_id, photo_ref)
    data = await asyncio.to_thread(path.read_bytes)
    media_type = "image/png" if photo_ref.endswith(".png") else "image/jpeg"
    return data, media_type
