"""Decide whether a bill photo is good enough to read (retake it if not)."""

from __future__ import annotations

import io
from pathlib import Path
from typing import Any, Iterator, Optional

# Measured on real bills scaled to 1000 px wide: sharp photos score 490 and up,
# visibly blurred ones 59 and down; readable photos average 157 to 239 bright.
_MIN_SHARPNESS = 50.0
_MIN_BRIGHTNESS = 55.0
_EDGE = 0.003
_MIN_CUT_ROWS = 4

BLURRED = "The photo is blurred. Hold the phone steady and take it again."
DARK = "The photo is too dark. Take it again in better light."
CUT_OFF = "Part of the bill is cut off. Take the photo again with the whole bill in view."


class RetakePhotoError(ValueError):
    """The photo cannot be read safely; the message says how to retake it."""


def bill_page_count(path: Path) -> int:
    if path.suffix.lower() != ".pdf":
        return 1
    import fitz

    with fitz.open(str(path)) as document:
        return len(document)


def bill_page_image(path: Path, page: int, turned: int = 0, max_side: int = 1800) -> bytes:
    """One page of the stored bill as a JPEG, turned the way it was read."""
    from PIL import Image, ImageOps

    if path.suffix.lower() == ".pdf":
        import fitz

        with fitz.open(str(path)) as document:
            sheet = document[page]
            zoom = min(3.0, max_side / max(sheet.rect.width, sheet.rect.height, 1))
            data = sheet.get_pixmap(matrix=fitz.Matrix(zoom, zoom), alpha=False).tobytes("png")
    else:
        data = path.read_bytes()
    image = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    if turned:
        image = image.rotate(turned, expand=True)
    image.thumbnail((max_side, max_side))
    out = io.BytesIO()
    image.save(out, format="JPEG", quality=85)
    return out.getvalue()


def join_pages(first: Path, extra: bytes, extra_type: str) -> bytes:
    """The stored bill followed by another photo or PDF, as one PDF."""
    import fitz

    joined = fitz.open()
    try:
        first_type = "pdf" if first.suffix.lower() == ".pdf" else "image"
        for kind, data in ((first_type, first.read_bytes()), (extra_type, extra)):
            if kind == "pdf":
                with fitz.open(stream=data, filetype="pdf") as part:
                    joined.insert_pdf(part)
                continue
            from PIL import Image, ImageOps

            image = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
            image.thumbnail((2600, 2600))
            out = io.BytesIO()
            image.save(out, format="JPEG", quality=92)
            sheet = joined.new_page(width=image.width, height=image.height)
            sheet.insert_image(sheet.rect, stream=out.getvalue())
        return joined.tobytes()
    finally:
        joined.close()


def _photos(path: Path) -> Iterator[bytes]:
    """The pages that are photos; pages with digital text are always sharp."""
    if path.suffix.lower() != ".pdf":
        yield path.read_bytes()
        return
    import fitz

    with fitz.open(str(path)) as document:
        for sheet in document:
            if len(sheet.get_text().strip()) < 20:
                zoom = min(2.0, 1600 / max(sheet.rect.width, 1))
                yield sheet.get_pixmap(matrix=fitz.Matrix(zoom, zoom), alpha=False).tobytes("png")


def _problem(data: bytes) -> Optional[str]:
    import cv2
    import numpy as np

    image = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_GRAYSCALE)
    if image is None:
        return None  # the reader reports files it cannot open
    height, width = image.shape
    if width != 1000:
        shrink = cv2.INTER_AREA if width > 1000 else cv2.INTER_LINEAR
        image = cv2.resize(image, (1000, max(1, round(height * 1000 / width))), interpolation=shrink)
    if float(image.mean()) < _MIN_BRIGHTNESS:
        return DARK
    if float(cv2.Laplacian(image, cv2.CV_64F).var()) < _MIN_SHARPNESS:
        return BLURRED
    return None


def check_photo(path: Path) -> None:
    """Raise RetakePhotoError when a page is too blurred or dark to trust."""
    try:
        problem = next((p for p in map(_problem, _photos(path)) if p), None)
    except Exception:  # a broken file is reported by the reader itself
        return
    if problem:
        raise RetakePhotoError(problem)


def check_not_cut_off(pages: list[dict[str, Any]]) -> None:
    """Raise RetakePhotoError when several rows run off one side of the photo."""
    for page in pages:
        boxes = [word["box"] for word in page["words"] if len(word["text"].strip()) > 1]
        left = sum(box[0] <= _EDGE for box in boxes)
        right = sum(box[2] >= 1 - _EDGE for box in boxes)
        if max(left, right) >= _MIN_CUT_ROWS:
            raise RetakePhotoError(CUT_OFF)
