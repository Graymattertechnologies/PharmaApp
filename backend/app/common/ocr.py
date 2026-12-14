"""Shared OCR helpers used by bill, prescription and document scanning.

RapidOCR (PP-OCR) is the primary engine because it keeps columns on a photo in
the same visual row. Tesseract remains the fallback: it is a native binary and
its Windows installer does not add itself to PATH, so the binary is resolved
from ``TESSERACT_CMD`` or the usual install locations before it is attempted.
"""

import io
import logging
import re
import shutil
from pathlib import Path
from typing import Any

from app.core.config import get_settings
from app.core.errors import ApiError

logger = logging.getLogger("pharmacy.ocr")

_WINDOWS_FALLBACKS = (
    r"C:\Program Files\Tesseract-OCR\tesseract.exe",
    r"C:\Program Files (x86)\Tesseract-OCR\tesseract.exe",
)
_SCAN_IMAGE_EXTENSIONS = frozenset(
    {".bmp", ".jpeg", ".jpg", ".png", ".tif", ".tiff", ".webp"}
)
_MAX_SCAN_PDF_PAGES = 5
_rapid_engine: Any = None


def is_supported_scan_file(filename: str) -> bool:
    extension = Path(filename).suffix.lower()
    return extension == ".pdf" or extension in _SCAN_IMAGE_EXTENSIONS


def _configure(pytesseract: Any) -> None:
    wrapper = pytesseract.pytesseract
    if getattr(wrapper, "_pharmacy_resolved", False):
        return
    candidates: list[str] = []
    configured = get_settings().tesseract_cmd.strip()
    if configured:
        candidates.append(configured)
    on_path = shutil.which("tesseract")
    if on_path:
        candidates.append(on_path)
    candidates.extend(_WINDOWS_FALLBACKS)
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            wrapper.tesseract_cmd = candidate
            break
    wrapper._pharmacy_resolved = True


def load_pytesseract() -> Any:
    try:
        import pytesseract
    except ImportError:
        raise ApiError(
            503, "OCR_UNAVAILABLE", "OCR support is not installed on this server"
        ) from None
    _configure(pytesseract)
    return pytesseract


# Words that only appear when text is upright. They let the reader pick the
# right direction after a phone photo has been rotated on its side.
_UPRIGHT_HINTS = re.compile(
    r"\b(?:INVOICE|GSTIN|BATCH|MRP|QTY|HSN|TOTAL|TAX|AMOUNT|EXP|RATE|"
    r"PRODUCT|MEDICAL|AGENCIES|DISTRIBUTORS|TABLET|TAB|CAPSULE|CREAM|"
    r"SYRUP|PRESCRIPTION|PATIENT|DOCTOR)\b",
    re.IGNORECASE,
)


def _image_is_sideways(image: Any) -> bool:
    """Cheaply detect invoices photographed in portrait but written landscape.

    Ink on upright text forms distinct horizontal rows. When the page has been
    turned 90 degrees those rows become columns, so the variance of the ink
    profile changes axis. This avoids running OCR four times just to guess.
    """
    try:
        import numpy as np
    except ImportError:
        return False
    sample = image.convert("L")
    sample.thumbnail((900, 900))
    ink = np.asarray(sample) < 170
    row_variance = float(np.var(np.diff(ink.sum(axis=1))))
    column_variance = float(np.var(np.diff(ink.sum(axis=0))))
    return column_variance > max(1.0, row_variance) * 1.8


def _read_rapid_text(data: bytes) -> str:
    """Read handwriting with the PP-OCR models, keeping visual rows together.

    Tesseract treats a two-column prescription as unrelated lines and loses the
    quantity beside a medicine. RapidOCR returns boxes, so nearby boxes are
    grouped into one visual row before parsing. Sideways invoice photos are
    turned upright before OCR; otherwise each invoice row becomes a vertical
    column and every product name is interleaved with unrelated numbers.
    """
    global _rapid_engine
    try:
        import numpy as np
        from PIL import Image, ImageOps
        from rapidocr import RapidOCR
    except ImportError:
        return ""
    if _rapid_engine is None:
        _rapid_engine = RapidOCR()
    image = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    if image.width < 900:
        ratio = 900 / max(image.width, 1)
        image = image.resize(
            (900, max(1, int(image.height * ratio))), Image.Resampling.LANCZOS
        )

    def read(candidate: Any) -> str:
        output = _rapid_engine(np.array(candidate))
        raw_texts = getattr(output, "txts", None)
        raw_boxes = getattr(output, "boxes", None)
        texts = list(raw_texts) if raw_texts is not None else []
        boxes = list(raw_boxes) if raw_boxes is not None else []
        if not texts or not boxes:
            return ""
        items: list[tuple[float, float, float, str]] = []
        for text, box in zip(texts, boxes):
            if not str(text).strip():
                continue
            xs = [float(point[0]) for point in box]
            ys = [float(point[1]) for point in box]
            items.append(
                (
                    (min(ys) + max(ys)) / 2,
                    min(xs),
                    max(ys) - min(ys),
                    str(text).strip(),
                )
            )
        items.sort(key=lambda item: (item[0], item[1]))
        heights = sorted(item[2] for item in items)
        tolerance = max(18.0, heights[len(heights) // 2] * 0.65)
        rows: list[list[tuple[float, float, float, str]]] = []
        for item in items:
            if not rows or abs(item[0] - rows[-1][0][0]) > tolerance:
                rows.append([item])
            else:
                rows[-1].append(item)
        lines: list[str] = []
        for row in rows:
            row.sort(key=lambda item: item[1])
            lines.append(" ".join(item[3] for item in row))
        return "\n".join(lines)

    if not _image_is_sideways(image):
        return read(image)

    # The page is sideways: it was turned either clockwise or anticlockwise.
    # RapidOCR's per-line direction fix reads upside-down words correctly but
    # leaves the rows in reverse order, so both turns look alike once read.
    # Without that fix, upside-down text reads as garbage, so compare how
    # confidently each turn reads with it switched off, then read the winner.
    def upright_score(candidate: Any) -> float:
        sample = candidate.copy()
        sample.thumbnail((1400, 1400))
        output = _rapid_engine(np.array(sample), use_cls=False)
        scores = list(getattr(output, "scores", None) or [])
        texts = list(getattr(output, "txts", None) or [])
        if not scores:
            return 0.0
        hints = len(_UPRIGHT_HINTS.findall(" ".join(str(t) for t in texts)))
        return sum(float(x) for x in scores) / len(scores) + 0.01 * hints

    turns = [image.rotate(90, expand=True), image.rotate(-90, expand=True)]
    return read(max(turns, key=upright_score))


def read_image_text(
    data: bytes,
    *,
    psm: int = 6,
    min_width: int = 1200,
    max_width: int = 2600,
    timeout_seconds: int = 45,
) -> str:
    """Read an image with PP-OCR, falling back to the local Tesseract install."""
    try:
        rapid_text = _read_rapid_text(data)
        if rapid_text.strip():
            return rapid_text
    except Exception:
        logger.exception("RapidOCR failed; falling back to Tesseract")
    return _read_tesseract_text(
        data,
        psm=psm,
        min_width=min_width,
        max_width=max_width,
        timeout_seconds=timeout_seconds,
    )


def _read_tesseract_text(
    data: bytes,
    *,
    psm: int = 6,
    min_width: int = 1200,
    max_width: int = 2600,
    timeout_seconds: int = 45,
) -> str:
    """Run OCR on raw image bytes after normalising the photo.

    Phone photos are frequently rotated, too small, low-contrast or noisy.
    Tesseract is much more accurate on a greyscale, contrast-corrected and
    mildly sharpened image. Very large photos are downscaled so a slow upload
    cannot tie up a worker for minutes.
    """
    try:
        from PIL import Image, ImageFilter, ImageOps
    except ImportError:
        raise ApiError(
            503, "OCR_UNAVAILABLE", "OCR support is not installed on this server"
        ) from None

    pytesseract = load_pytesseract()
    try:
        image = ImageOps.exif_transpose(Image.open(io.BytesIO(data)))
    except Exception:
        logger.exception("could not open image for OCR")
        raise ApiError(400, "OCR_FAILED", "Could not read that image") from None

    if image.mode not in ("L", "RGB"):
        image = image.convert("RGB")
    image = ImageOps.grayscale(image)
    image = ImageOps.autocontrast(image, cutoff=1)
    if min_width and 0 < image.width < min_width:
        ratio = min_width / max(image.width, 1)
        image = image.resize(
            (int(image.width * ratio), int(image.height * ratio)),
            Image.Resampling.LANCZOS,
        )
    if max_width and image.width > max_width:
        ratio = max_width / image.width
        image = image.resize(
            (max_width, max(1, int(image.height * ratio))),
            Image.Resampling.LANCZOS,
        )
    image = image.filter(
        ImageFilter.UnsharpMask(radius=1.0, percent=110, threshold=4)
    )

    try:
        return pytesseract.image_to_string(
            image,
            config=f"--oem 3 --psm {psm} -c preserve_interword_spaces=1",
            timeout=timeout_seconds,
        )
    except pytesseract.TesseractNotFoundError:
        raise ApiError(
            503,
            "OCR_UNAVAILABLE",
            "The OCR engine (Tesseract) is not installed or not on PATH",
        ) from None
    except RuntimeError:
        logger.warning("OCR timed out after %s seconds", timeout_seconds)
        raise ApiError(
            504, "OCR_TIMEOUT", "The image took too long to read. Try a clearer photo."
        ) from None
    except Exception:
        logger.exception("OCR failed")
        raise ApiError(400, "OCR_FAILED", "Could not read that image") from None


def read_scan_file_text(filename: str, data: bytes, *, psm: int = 6) -> str:
    """Read an allowed scan image or extract/OCR a short PDF."""
    extension = Path(filename).suffix.lower()
    if extension in _SCAN_IMAGE_EXTENSIONS:
        return read_image_text(data, psm=psm)
    if extension != ".pdf":
        raise ApiError(
            415,
            "UNSUPPORTED_FORMAT",
            "Choose a PDF or a supported image (PNG, JPEG, BMP, TIFF or WebP)",
        )

    try:
        import fitz
    except ImportError:
        raise ApiError(
            503, "OCR_UNAVAILABLE", "PDF support is not installed on this server"
        ) from None

    try:
        document = fitz.open(stream=data, filetype="pdf")
    except Exception:
        logger.exception("could not open PDF for OCR")
        raise ApiError(400, "OCR_FAILED", "Could not read that PDF") from None

    try:
        if document.page_count > _MAX_SCAN_PDF_PAGES:
            raise ApiError(
                400,
                "TOO_MANY_PAGES",
                f"Scan PDFs must have {_MAX_SCAN_PDF_PAGES} pages or fewer",
            )
        page_texts: list[str] = []
        for page in document:
            text = page.get_text("text", sort=True) or ""
            if not text.strip():
                image = page.get_pixmap(matrix=fitz.Matrix(2, 2), alpha=False)
                text = read_image_text(
                    image.tobytes("png"), psm=psm, timeout_seconds=10
                )
            if text.strip():
                page_texts.append(text.strip())
    except ApiError:
        raise
    except Exception:
        logger.exception("could not extract text from PDF")
        raise ApiError(400, "OCR_FAILED", "Could not read that PDF") from None
    finally:
        document.close()

    result = "\n\n".join(page_texts)
    if not result:
        raise ApiError(400, "OCR_FAILED", "No readable text was found in that PDF")
    return result


def _tesseract_path() -> str | None:
    configured = get_settings().tesseract_cmd.strip()
    for candidate in (configured, shutil.which("tesseract") or "", *_WINDOWS_FALLBACKS):
        if candidate and Path(candidate).is_file():
            return candidate
    return None


def local_ocr_available() -> bool:
    """True when this server can read photos itself (RapidOCR or Tesseract)."""
    try:
        import rapidocr  # noqa: F401

        return True
    except ImportError:
        return _tesseract_path() is not None


def engine_name() -> str:
    """Which local engine reads photos on this server, for status screens."""
    try:
        import rapidocr  # noqa: F401

        return "rapidocr"
    except ImportError:
        return "tesseract" if _tesseract_path() else "none"
