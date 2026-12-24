"""API router for Module 4: Purchase Invoice Scanning & Inward.

Database: PostgreSQL (via psycopg v3 + psycopg_pool).
"""

from datetime import date, datetime, timezone
import logging
from pathlib import Path
from typing import Any, Optional
import uuid

from fastapi import APIRouter, HTTPException, Query, Request, status
from fastapi.responses import FileResponse
from pydantic import ValidationError

from app.modules.purchase_invoice_scanning.db import (
    DuplicateInvoiceReferenceError,
    NumericFieldOverflowError,
    delete_unconfirmed_invoice,
    find_duplicate_invoice,
    find_invoice_by_file_hash,
    get_purchase_invoice,
    insert_purchase_invoice,
    is_confirmed_invoice,
    list_purchase_invoices,
    update_purchase_invoice,
    validate_numeric_bounds,
    MAX_QUANTITY_NUMERIC_12_3,
    MAX_CURRENCY_NUMERIC_10_2,
    MAX_TAX_PERCENT_NUMERIC_5_2,
    MAX_CURRENCY_NUMERIC_12_2,
)
from app.modules.purchase_invoice_scanning.models import (
    InvoiceStatus,
    OCRFieldMetadata,
    PurchaseInvoice,
    PurchaseInvoiceLineItem,
)
from app.modules.purchase_invoice_scanning.ocr import (
    CorruptedPDFError,
    EncryptedPDFError,
    PDFDependencyMissingError,
    TesseractNotInstalledError,
    UnreadableImageError,
    UnreadablePDFError,
)
from app.modules.purchase_invoice_scanning.ocr_providers import run_ocr_pipeline
from app.modules.purchase_invoice_scanning.schemas import (
    PurchaseInvoiceConfirmRequest,
    PurchaseInvoiceDraftUpdate,
    PurchaseInvoiceListResponse,
    PurchaseInvoiceManualCreate,
    PurchaseInvoiceResponse,
    PurchaseInvoiceSummaryResponse,
    PurchaseInvoiceUploadResponse,
    PurchaseInvoiceValidationResult,
)
from app.modules.purchase_invoice_scanning.validator import validate_invoice_draft
from app.modules.purchase_invoice_scanning.storage import (
    cleanup_temp_invoice_file,
    compute_sha256,
    detect_and_validate_format,
    extract_upload_payload,
    promote_temp_invoice_file,
    resolve_safe_file_path,
    save_temp_invoice_file,
    sanitize_filename,
)

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/stores/{store_id}/purchase-invoices", tags=["Purchase Invoices"])


def _duplicate_invoice_error() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_409_CONFLICT,
        detail={
            "code": "DUPLICATE_INVOICE_REFERENCE",
            "message": "An invoice with this supplier and invoice number already exists",
        },
    )

# Temporary in-memory session registry for unpersisted invoice uploads during scanning & review.
# A permanent record is inserted into PostgreSQL ONLY when the user explicitly clicks Save/Confirm.
_temp_invoices: dict[str, dict[str, Any]] = {}


def _ensure_pg(request: Request) -> Any:
    """Ensure the PostgreSQL pool is available on application state."""
    pool = getattr(request.app.state, "m4_pg_pool", None) or getattr(request.app.state, "pg_pool", None)
    if pool is None:
        raise HTTPException(
            status_code=503,
            detail={
                "code": "DATABASE_NOT_CONFIGURED",
                "message": (
                    "PostgreSQL is not configured for Module 4. "
                    "Set DATABASE_URL=postgresql://user:pass@host/dbname in .env"
                ),
            },
        )
    return pool


@router.post(
    "/upload",
    response_model=PurchaseInvoiceUploadResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Upload purchase invoice document (PDF, JPEG, PNG, WEBP)",
)
async def upload_purchase_invoice(
    store_id: str,
    request: Request,
) -> PurchaseInvoiceUploadResponse:
    """Upload an invoice document (camera capture, photo gallery, or PDF).

    Safety guarantee:
        This endpoint creates an isolated draft row in purchase_invoices
        with payment_status='UNPAID'. It never modifies stock or inventory.
    """
    pool = _ensure_pg(request)

    file_bytes, original_filename, fields = await extract_upload_payload(request)

    invoice_id = f"PINV-{datetime.now(timezone.utc).year}-{uuid.uuid4().hex[:6].upper()}"
    now = datetime.now().astimezone()
    safe_filename = sanitize_filename(original_filename)
    content_type = detect_and_validate_format(file_bytes, safe_filename)
    file_hash = compute_sha256(file_bytes)

    # Duplicate file check. A bill that was confirmed and saved can never be
    # uploaded twice. An unsaved review draft of the same file (the user left
    # the review screen, or scanning went wrong) is simply replaced, so the
    # shopkeeper can always try the same photo again.
    for stale_id, t_inv in list(_temp_invoices.items()):
        if t_inv.get("store_id") == store_id and t_inv.get("idempotency_key") == file_hash:
            _temp_invoices.pop(stale_id, None)
            stale_file = Path(str(t_inv.get("file_path") or ""))
            try:
                if stale_file.is_file():
                    stale_file.unlink()
                    if stale_file.parent.is_dir() and not any(stale_file.parent.iterdir()):
                        stale_file.parent.rmdir()
            except OSError:
                logger.warning("Could not remove replaced draft upload %s", stale_file)
    existing_file = await find_invoice_by_file_hash(pool, store_id, file_hash)
    if existing_file:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "DUPLICATE_INVOICE_FILE",
                "message": "An identical invoice document has already been uploaded",
                "invoice_id": existing_file.get("id"),
            },
        )

    supplier_id = (fields.get("supplier_id") or fields.get("supplier_name") or "").strip() or None
    invoice_number = fields.get("invoice_number", "").strip() or None
    raw_date = fields.get("invoice_date", "").strip()
    parsed_date = None
    if raw_date:
        try:
            parsed_date = date.fromisoformat(raw_date)
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_INVOICE_DATE",
                    "message": "Invoice date must be a valid ISO date (YYYY-MM-DD)",
                },
            ) from exc

    # Duplicate invoice reference check
    if supplier_id and invoice_number:
        for t_inv in _temp_invoices.values():
            if (
                t_inv.get("store_id") == store_id
                and (t_inv.get("supplier_id") or "").strip().lower() == supplier_id.strip().lower()
                and (t_inv.get("invoice_number") or "").strip().lower() == invoice_number.strip().lower()
            ):
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail={
                        "code": "DUPLICATE_INVOICE_REFERENCE",
                        "message": "An invoice with this supplier and invoice number already exists",
                        "invoice_id": t_inv.get("id"),
                    },
                )
        existing_inv = await find_duplicate_invoice(pool, store_id, supplier_id, invoice_number, invoice_date=parsed_date)
        if existing_inv:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "code": "DUPLICATE_INVOICE_REFERENCE",
                    "message": "An invoice with this supplier and invoice number already exists",
                    "invoice_id": existing_inv.get("id"),
                },
            )

    # Save file to temporary staging storage (NO database record created)
    relative_path, safe_filename, file_size, content_type = save_temp_invoice_file(
        store_id=store_id,
        temp_id=invoice_id,
        file_bytes=file_bytes,
        original_filename=safe_filename,
    )

    full_file_path = resolve_safe_file_path(relative_path)

    _temp_invoices[invoice_id] = {
        "id": invoice_id,
        "store_id": store_id,
        "supplier_id": supplier_id,
        "supplier_name": supplier_id,
        "invoice_number": invoice_number,
        "invoice_date": parsed_date,
        "subtotal": None,
        "tax_amount": None,
        "grand_total": None,
        "ocr_image_url": relative_path,
        "file_path": str(full_file_path),
        "payment_status": "UNPAID",
        "idempotency_key": file_hash,
        "created_at": now,
        "file_name": safe_filename,
        "file_size_bytes": file_size,
        "content_type": content_type,
        "items": [],
    }

    # IMPORTANT: Zero database writes during upload.
    # The invoice is kept in temporary memory/staging storage until explicitly confirmed.

    preview_url = f"/api/v1/stores/{store_id}/purchase-invoices/{invoice_id}/file"

    return PurchaseInvoiceUploadResponse(
        invoice_id=invoice_id,
        store_id=store_id,
        file_name=safe_filename,
        file_size_bytes=file_size,
        content_type=content_type,
        file_hash=file_hash,
        status=InvoiceStatus.UPLOADED,
        preview_url=preview_url,
        is_duplicate=False,
        warning=None,
        created_at=now,
    )


@router.post(
    "/manual",
    response_model=PurchaseInvoiceResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a purchase invoice draft from manual entry",
)
async def create_manual_purchase_invoice(
    store_id: str,
    invoice_data: PurchaseInvoiceManualCreate,
    request: Request,
) -> PurchaseInvoiceResponse:
    """Persist a manually entered invoice draft. Does not post inventory."""
    from app.modules.inventory_batches_stock_ledger.service import is_date_expired

    for number, item in enumerate(invoice_data.items, start=1):
        if is_date_expired(item.expiry_date):
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail={
                    "code": "EXPIRED_STOCK_REJECTED",
                    "message": f"Item {number}: {item.raw_medicine_name} has expired. Expired stock cannot be added.",
                },
            )
    pool = _ensure_pg(request)

    # supplier_id is needed for the FK constraint; we use supplier_name as the ID
    # when a real supplier lookup is not available yet.
    supplier_id = getattr(invoice_data, "supplier_id", None) or invoice_data.supplier_name

    existing = await find_duplicate_invoice(
        pool, store_id, supplier_id, invoice_data.invoice_number, invoice_date=invoice_data.invoice_date
    )
    if existing:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "DUPLICATE_INVOICE_REFERENCE",
                "message": "An invoice with this supplier and invoice number already exists",
                "invoice_id": existing.get("id"),
            },
        )

    now = datetime.now().astimezone()
    try:
        items = [
            PurchaseInvoiceLineItem.model_validate(item.model_dump())
            for item in invoice_data.items
        ]
        line_total = sum(item.line_total or 0.0 for item in items)
        total_amount = (
            invoice_data.total_amount
            if invoice_data.total_amount is not None
            else round(line_total + (invoice_data.round_off or 0.0), 2)
        )
        invoice = PurchaseInvoice(
            store_id=store_id,
            supplier_name=invoice_data.supplier_name,
            supplier_gstin=invoice_data.supplier_gstin,
            invoice_number=invoice_data.invoice_number,
            invoice_date=invoice_data.invoice_date,
            status=InvoiceStatus.REVIEW_REQUIRED,
            subtotal=invoice_data.subtotal,
            total_discount=invoice_data.total_discount,
            total_tax=invoice_data.total_tax,
            round_off=invoice_data.round_off,
            total_amount=total_amount,
            items=items,
            notes=invoice_data.notes,
            created_at=now,
            updated_at=now,
        )
    except ValidationError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "INVALID_MANUAL_INVOICE", "message": str(exc)},
        ) from exc

    doc = invoice.model_dump(mode="json")

    # Map domain model fields → postgres schema fields
    header = {
        # Never shorten the shop id: the invoice would belong to no shop.
        "id": doc["id"],
        "store_id": store_id,
        "supplier_id": supplier_id[:64] if supplier_id else None,
        "supplier_name": invoice_data.supplier_name,
        "supplier_gstin": invoice_data.supplier_gstin,
        "po_id": invoice_data.po_id,
        "invoice_number": (doc.get("invoice_number") or "")[:64],
        "invoice_date": invoice_data.invoice_date,
        "subtotal": float(doc.get("subtotal") or 0),
        "total_discount": float(doc.get("total_discount") or 0),
        "tax_amount": float(doc.get("total_tax") or 0),
        "round_off": float(doc.get("round_off") or 0),
        "grand_total": float(total_amount or 0),
        "notes": invoice_data.notes,
        "payment_status": "UNPAID",
        "idempotency_key": uuid.uuid4().hex,
    }
    pg_items = [
        {
            "id": item.line_id,
            "product_id": (item.product_id or item.raw_medicine_name or "")[:32],
            "raw_medicine_name": item.raw_medicine_name or item.product_name or "",
            "batch_number": (item.batch_number or "")[:64],
            "expiry_date": item.expiry_date,
            "received_quantity": item.quantity or 0,
            "free_quantity": item.free_quantity or 0,
            "base_unit": (item.unit or "")[:32],
            "mrp": item.mrp or 0,
            "purchase_rate": item.unit_cost_price or 0,
            "tax_percent": item.tax_rate or 0,
            "line_total": item.line_total or 0,
        }
        for item in items
    ]

    try:
        await insert_purchase_invoice(pool, header, pg_items)
    except DuplicateInvoiceReferenceError as exc:
        raise _duplicate_invoice_error() from exc
    except NumericFieldOverflowError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "NUMERIC_FIELD_OVERFLOW", "message": str(exc)},
        ) from exc

    return PurchaseInvoiceResponse(**doc)


def _build_invoice_response(invoice: dict[str, Any]) -> PurchaseInvoiceResponse:
    inv_date = invoice.get("invoice_date")
    if isinstance(inv_date, str):
        try:
            inv_date = date.fromisoformat(inv_date[:10])
        except ValueError:
            inv_date = None

    created_at = invoice.get("created_at")
    if isinstance(created_at, str):
        created_at = datetime.fromisoformat(created_at)

    items = []
    for item in invoice.get("items") or []:
        exp = item.get("expiry_date")
        exp_str = exp.isoformat() if isinstance(exp, date) else (str(exp) if exp else None)
        raw_med = item.get("product_name") or item.get("raw_medicine_name") or item.get("product_id") or "Medicine Item"
        prod_name = item.get("product_name") or raw_med
        raw_mrp = item.get("mrp")
        mrp_val = float(raw_mrp) if raw_mrp is not None else None
        raw_rate = item.get("purchase_rate") if item.get("purchase_rate") is not None else item.get("unit_cost_price")
        rate_val = float(raw_rate) if raw_rate is not None else 0.0
        meta = {}
        if mrp_val is not None:
            meta["mrp"] = OCRFieldMetadata(raw_value=str(mrp_val), confidence=0.8)
        if rate_val is not None:
            meta["unit_cost_price"] = OCRFieldMetadata(raw_value=str(rate_val), confidence=0.8)
        items.append(
            PurchaseInvoiceLineItem(
                line_id=item.get("id") or str(uuid.uuid4()),
                raw_medicine_name=raw_med,
                product_id=item.get("product_id"),
                product_name=prod_name,
                batch_number=item.get("batch_number") or None,
                expiry_date=exp_str,
                quantity=float(item.get("quantity") or item.get("received_quantity") or 0.0),
                free_quantity=float(item.get("free_quantity") or 0.0),
                unit=item.get("base_unit") or "units",
                pack_size=1.0,
                base_quantity=float(item.get("quantity") or item.get("received_quantity") or 0.0),
                unit_cost_price=rate_val,
                mrp=mrp_val,
                tax_rate=float(item.get("tax_percent") or 0.0),
                discount_percent=item.get("discount_percent") or None,
                tax_amount=float(item.get("tax_percent") or 0.0) / 100.0 * float(item.get("line_total") or 0.0),
                line_total=float(item.get("line_total") or 0.0),
                is_matched=bool(item.get("product_id")),
                ocr_field_metadata=meta,
            )
        )

    pay_status = invoice.get("payment_status", "UNPAID")
    if pay_status == "CONFIRMED":
        inv_status = InvoiceStatus.CONFIRMED
    elif items:
        inv_status = InvoiceStatus.REVIEW_REQUIRED
    else:
        inv_status = InvoiceStatus.UPLOADED

    return PurchaseInvoiceResponse(
        id=invoice["id"],
        store_id=invoice["store_id"],
        supplier_id=invoice.get("supplier_id"),
        supplier_name=invoice.get("supplier_name") or invoice.get("supplier_id"),
        po_id=invoice.get("po_id"),
        invoice_number=invoice.get("invoice_number"),
        invoice_date=inv_date,
        status=inv_status,
        subtotal=float(invoice["subtotal"]) if invoice.get("subtotal") is not None else None,
        total_tax=float(invoice["tax_amount"]) if invoice.get("tax_amount") is not None else None,
        total_amount=float(invoice["grand_total"]) if invoice.get("grand_total") is not None else None,
        items=items,
        file_path=invoice.get("ocr_image_url"),
        ocr_provider_used=invoice.get("ocr_provider_used"),
        review_notes=invoice.get("review_notes") or [],
        created_at=created_at or datetime.now().astimezone(),
        updated_at=invoice.get("updated_at") or created_at or datetime.now().astimezone(),
    )


@router.post(
    "/catalogue-matches",
    summary="Suggest master-catalogue medicines for bill line names",
)
async def suggest_catalogue_matches(store_id: str, request: Request) -> dict[str, Any]:
    """Rank catalogue products for each bill line so the owner can confirm names.

    Body: ``{"names": ["GLYCOMET 850mgTab 58 30049099 US", ...]}`` (at most 100).
    Read-only: nothing is saved and stock is not touched.
    """
    from app.db.postgres import get_pg_connection
    from app.modules.purchase_invoice_scanning.catalogue_match import MAX_LINES, match_bill_lines

    try:
        body = await request.json()
    except Exception:
        body = None
    names = body.get("names") if isinstance(body, dict) else None
    if not isinstance(names, list) or len(names) > MAX_LINES:
        raise HTTPException(
            status_code=422,
            detail={
                "code": "INVALID_NAMES",
                "message": f"Send 'names' as a list of at most {MAX_LINES} bill line names.",
            },
        )
    try:
        pool = await get_pg_connection(getattr(request.app.state, "db", None))
    except Exception:
        # Without the catalogue the review still works with the bill's own text.
        return {"matches": [{"input": str(n or ""), "cleaned": str(n or ""), "autoSelect": False, "suggestions": []} for n in names]}
    return {"matches": await match_bill_lines(pool, [str(n or "") for n in names])}


@router.post(
    "/{invoice_id}/process",
    response_model=PurchaseInvoiceResponse,
    summary="Extract invoice fields into a reviewable draft using Tesseract OCR and OpenAI",
)
async def process_purchase_invoice_ocr(
    store_id: str,
    invoice_id: str,
    request: Request,
) -> PurchaseInvoiceResponse:
    """Read the invoice with local OCR (RapidOCR, else Tesseract), then NVIDIA/OpenAI if needed.

    Safety:
        Persists extracted draft fields with payment_status='UNPAID'.
        Does NOT modify inventory or stock ledgers.
    """
    from app.core.config import get_settings
    from app.modules.purchase_invoice_scanning.ocr import _custom_extractor, local_ocr_available
    settings = get_settings()
    has_tess = local_ocr_available() or _custom_extractor is not None
    has_nv = bool((settings.nvidia_api_key or "").strip())
    has_oai = bool((settings.openai_api_key or "").strip())
    if not (has_tess or has_nv or has_oai):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "code": "OCR_NOT_CONFIGURED",
                "message": "No OCR or AI extraction provider is configured (RapidOCR/Tesseract, NVIDIA, or OpenAI). Please install RapidOCR or Tesseract, or configure API credentials, or use Manual Invoice Entry.",
            },
        )

    file_path_str = None
    is_temp = False
    if invoice_id in _temp_invoices:
        file_path_str = _temp_invoices[invoice_id].get("ocr_image_url")
        is_temp = True
    else:
        pool = _ensure_pg(request)
        invoice = await get_purchase_invoice(pool, store_id, invoice_id)
        if invoice:
            file_path_str = invoice.get("ocr_image_url")

    if not file_path_str:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={
                "code": "INVOICE_NOT_FOUND",
                "message": f"Invoice '{invoice_id}' not found for store '{store_id}'",
            },
        )

    safe_file_path = resolve_safe_file_path(file_path_str)

    # Execute OCR Pipeline according to configured provider order (Tesseract, NVIDIA, OpenAI)
    try:
        parsed_data = await run_ocr_pipeline(safe_file_path)
    except PDFDependencyMissingError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "PDF_DEPENDENCY_MISSING", "message": str(exc)},
        ) from exc
    except EncryptedPDFError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "ENCRYPTED_PDF", "message": str(exc)},
        ) from exc
    except CorruptedPDFError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "CORRUPTED_PDF", "message": str(exc)},
        ) from exc
    except UnreadablePDFError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "UNREADABLE_PDF", "message": str(exc)},
        ) from exc
    except TesseractNotInstalledError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={"code": "TESSERACT_NOT_INSTALLED", "message": str(exc)},
        ) from exc
    except UnreadableImageError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "UNREADABLE_IMAGE", "message": str(exc)},
        ) from exc
    except Exception as exc:
        logger.error("Unhandled error in OCR pipeline: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail={"code": "OCR_PIPELINE_ERROR", "message": f"OCR pipeline processing failed: {exc}"},
        ) from exc

    # Format and validate numeric bounds
    raw_items = []
    for it in (parsed_data.get("items") or []):
        qty = validate_numeric_bounds("received_quantity", it.get("received_quantity") if it.get("received_quantity") is not None else it.get("quantity") or 1.0, MAX_QUANTITY_NUMERIC_12_3)
        free_qty = validate_numeric_bounds("free_quantity", it.get("free_quantity") or 0.0, MAX_QUANTITY_NUMERIC_12_3)
        raw_mrp = it.get("mrp")
        mrp = validate_numeric_bounds("mrp", raw_mrp, MAX_CURRENCY_NUMERIC_10_2) if raw_mrp is not None else None
        rate_val = it.get("purchase_rate") if it.get("purchase_rate") is not None else it.get("unit_cost_price")
        rate = validate_numeric_bounds("purchase_rate", rate_val or 0.0, MAX_CURRENCY_NUMERIC_10_2)
        tax = validate_numeric_bounds("tax_percent", it.get("tax_percentage") or it.get("tax_rate") or 12.0, MAX_TAX_PERCENT_NUMERIC_5_2)
        line_total = validate_numeric_bounds("line_total", it.get("line_total") or (qty * rate), MAX_CURRENCY_NUMERIC_12_2)

        raw_items.append({
            "id": it.get("id") or f"PITEM-{uuid.uuid4().hex[:8].upper()}",
            "raw_medicine_name": it.get("product_name") or it.get("raw_medicine_name") or it.get("product_id") or "",
            "product_name": it.get("product_name") or it.get("raw_medicine_name") or it.get("product_id") or "",
            "product_id": it.get("product_id"),
            "batch_number": it.get("batch_number") or "",
            "expiry_date": it.get("expiry_date"),
            "received_quantity": qty,
            "free_quantity": free_qty,
            "base_unit": it.get("base_unit") or it.get("unit") or "units",
            "mrp": mrp,
            "purchase_rate": rate,
            "tax_percent": tax,
            "discount_percent": it.get("discount_percent") or None,
            "line_total": line_total,
        })

    subtotal = validate_numeric_bounds("subtotal", parsed_data.get("subtotal") or sum(it["line_total"] for it in raw_items), MAX_CURRENCY_NUMERIC_12_2)
    tax_amount = validate_numeric_bounds("tax_amount", parsed_data.get("total_tax") or sum(it["line_total"] * (it["tax_percent"] / 100.0) for it in raw_items), MAX_CURRENCY_NUMERIC_12_2)
    grand_total = validate_numeric_bounds("grand_total", parsed_data.get("total_amount") or round(subtotal + tax_amount, 2), MAX_CURRENCY_NUMERIC_12_2)

    if is_temp:
        # Update temporary in-memory session ONLY - NO PostgreSQL writes during review extraction!
        t = _temp_invoices[invoice_id]
        t["supplier_name"] = parsed_data.get("supplier_name") or t.get("supplier_name")
        t["supplier_id"] = t["supplier_name"]
        t["invoice_number"] = parsed_data.get("invoice_number") or t.get("invoice_number")
        t["invoice_date"] = parsed_data.get("invoice_date") or t.get("invoice_date")
        t["po_id"] = parsed_data.get("purchase_order_number") or parsed_data.get("po_number") or t.get("po_id")
        t["subtotal"] = subtotal
        t["tax_amount"] = tax_amount
        t["grand_total"] = grand_total
        t["payment_status"] = "REVIEW_REQUIRED"
        t["items"] = raw_items
        t["ocr_provider_used"] = parsed_data.get("_provider_used")
        t["review_notes"] = parsed_data.get("_review_notes") or []
        return _build_invoice_response(t)

    # Fallback for already saved DB invoices
    pool = _ensure_pg(request)
    header_updates = {
        "supplier_name": parsed_data.get("supplier_name"),
        "invoice_number": parsed_data.get("invoice_number"),
        "invoice_date": parsed_data.get("invoice_date"),
        "po_id": parsed_data.get("purchase_order_number") or parsed_data.get("po_number"),
        "subtotal": subtotal,
        "tax_amount": tax_amount,
        "grand_total": grand_total,
        "payment_status": "REVIEW_REQUIRED",
    }
    try:
        await update_purchase_invoice(pool, store_id, invoice_id, header_updates, raw_items)
    except NumericFieldOverflowError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={"code": "NUMERIC_FIELD_OVERFLOW", "message": str(exc)},
        ) from exc

    updated = await get_purchase_invoice(pool, store_id, invoice_id)
    return _build_invoice_response(updated)


@router.put(
    "/{invoice_id}",
    response_model=PurchaseInvoiceResponse,
    summary="Update a purchase invoice draft during pharmacist review",
)
async def update_purchase_invoice_draft(
    store_id: str,
    invoice_id: str,
    update_data: PurchaseInvoiceDraftUpdate,
    request: Request,
) -> PurchaseInvoiceResponse:
    """Save user modifications to an invoice draft.
    
    If the invoice is still an unpersisted temporary upload session, this persists
    it into PostgreSQL as an active reviewable draft only after validation passes.
    """
    pool = _ensure_pg(request)

    header_updates: dict[str, Any] = {}
    if update_data.supplier_name is not None:
        header_updates["supplier_id"] = update_data.supplier_name
        header_updates["supplier_name"] = update_data.supplier_name
    elif update_data.supplier_id is not None:
        header_updates["supplier_id"] = update_data.supplier_id
        header_updates["supplier_name"] = update_data.supplier_id

    if update_data.invoice_number is not None:
        header_updates["invoice_number"] = update_data.invoice_number
    if update_data.invoice_date is not None:
        header_updates["invoice_date"] = update_data.invoice_date
    if update_data.po_id is not None:
        header_updates["po_id"] = update_data.po_id
    if update_data.total_amount is not None:
        header_updates["grand_total"] = update_data.total_amount

    items_payload = None
    if update_data.items is not None:
        items_payload = []
        for it in update_data.items:
            qty = validate_numeric_bounds("received_quantity", it.quantity or 0.0, MAX_QUANTITY_NUMERIC_12_3)
            free_qty = validate_numeric_bounds("free_quantity", it.free_quantity or 0.0, MAX_QUANTITY_NUMERIC_12_3)
            raw_mrp = it.mrp
            mrp = validate_numeric_bounds("mrp", raw_mrp, MAX_CURRENCY_NUMERIC_10_2) if raw_mrp is not None else None
            rate_val = it.purchase_rate if it.purchase_rate is not None else it.unit_cost_price
            rate = validate_numeric_bounds("purchase_rate", rate_val or 0.0, MAX_CURRENCY_NUMERIC_10_2)
            tax = validate_numeric_bounds("tax_percent", it.tax_rate or 12.0, MAX_TAX_PERCENT_NUMERIC_5_2)
            line_total = validate_numeric_bounds("line_total", it.line_total or (qty * rate), MAX_CURRENCY_NUMERIC_12_2)

            items_payload.append({
                "id": it.line_id or f"PITEM-{uuid.uuid4().hex[:8].upper()}",
                "product_id": it.product_id or it.raw_medicine_name or "",
                "raw_medicine_name": it.raw_medicine_name or it.product_name or "",
                "product_name": it.product_name or it.raw_medicine_name or "",
                "batch_number": it.batch_number or "",
                "expiry_date": it.expiry_date,
                "received_quantity": qty,
                "free_quantity": free_qty,
                "base_unit": it.unit or "units",
                "mrp": mrp,
                "purchase_rate": rate,
                "tax_percent": tax,
                "line_total": line_total,
            })
        header_updates["subtotal"] = sum(float(it.get("line_total") or 0) for it in items_payload)
        header_updates["tax_amount"] = sum(
            float(it.get("line_total") or 0) * (float(it.get("tax_percent") or 0) / 100.0)
            for it in items_payload
        )
        if update_data.total_amount is None:
            header_updates["grand_total"] = header_updates["subtotal"] + header_updates["tax_amount"]

    if invoice_id in _temp_invoices:
        # User explicitly requested to Save Draft for an unpersisted upload session.
        # Persist into PostgreSQL purchase_invoices and purchase_invoice_items now.
        temp_data = _temp_invoices[invoice_id]

        # Merge updates with temp session data
        merged_data = dict(temp_data)
        merged_data.update(header_updates)
        if items_payload is not None:
            merged_data["items"] = items_payload

        # Validate draft before persistence
        validation = validate_invoice_draft(merged_data)
        if not validation.is_valid:
            error_msgs = [e.message for e in validation.errors]
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail={"code": "VALIDATION_FAILED", "message": "Draft validation failed", "errors": error_msgs},
            )

        # Duplicate check against existing invoices
        supplier_ref = merged_data.get("supplier_id") or merged_data.get("supplier_name")
        inv_num = merged_data.get("invoice_number")
        if supplier_ref and inv_num:
            dup = await find_duplicate_invoice(pool, store_id, supplier_ref, inv_num, invoice_date=merged_data.get("invoice_date"))
            if dup:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail={
                        "code": "DUPLICATE_INVOICE_REFERENCE",
                        "message": "An invoice with this supplier and invoice number already exists",
                        "invoice_id": dup.get("id"),
                    },
                )

        # Promote temporary file to permanent storage
        temp_file_rel = temp_data.get("ocr_image_url")
        permanent_rel = None
        if temp_file_rel:
            permanent_rel = promote_temp_invoice_file(temp_file_rel, store_id, invoice_id)

        header = {
            "id": invoice_id,
            "store_id": store_id,
            "supplier_id": supplier_ref,
            "supplier_name": merged_data.get("supplier_name"),
            "invoice_number": inv_num or "",
            "invoice_date": merged_data.get("invoice_date"),
            "po_id": merged_data.get("po_id"),
            "subtotal": float(merged_data.get("subtotal") or 0.0),
            "tax_amount": float(merged_data.get("tax_amount") or merged_data.get("total_tax") or 0.0),
            "grand_total": float(merged_data.get("grand_total") or merged_data.get("total_amount") or 0.0),
            "ocr_image_url": permanent_rel,
            "payment_status": "UNPAID",
            "idempotency_key": temp_data.get("idempotency_key") or uuid.uuid4().hex,
        }
        items = merged_data.get("items") or []

        try:
            await insert_purchase_invoice(pool, header, items)
        except DuplicateInvoiceReferenceError as exc:
            raise _duplicate_invoice_error() from exc
        except NumericFieldOverflowError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail={"code": "NUMERIC_FIELD_OVERFLOW", "message": str(exc)},
            ) from exc

        _temp_invoices.pop(invoice_id, None)
        persisted = await get_purchase_invoice(pool, store_id, invoice_id)
        return _build_invoice_response(persisted)

    # Standard database update for existing invoice
    try:
        success = await update_purchase_invoice(pool, store_id, invoice_id, header_updates, items_payload)
    except DuplicateInvoiceReferenceError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "DUPLICATE_INVOICE_REFERENCE",
                "message": "An invoice with this supplier and invoice number already exists",
            },
        ) from exc
    except NumericFieldOverflowError as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={
                "code": "NUMERIC_FIELD_OVERFLOW",
                "message": str(exc),
            },
        ) from exc

    if not success:
        raise HTTPException(
            status_code=404,
            detail={"code": "INVOICE_NOT_FOUND", "message": f"Invoice '{invoice_id}' not found"},
        )

    updated = await get_purchase_invoice(pool, store_id, invoice_id)
    return _build_invoice_response(updated)


@router.post(
    "/{invoice_id}/validate",
    response_model=PurchaseInvoiceValidationResult,
    summary="Validate invoice draft fields and mathematical integrity",
)
async def validate_purchase_invoice_endpoint(
    store_id: str,
    invoice_id: str,
    request: Request,
) -> PurchaseInvoiceValidationResult:
    """Validate that the draft has required fields, dates, and non-empty items."""
    if invoice_id in _temp_invoices:
        return validate_invoice_draft(_temp_invoices[invoice_id])

    pool = _ensure_pg(request)
    invoice = await get_purchase_invoice(pool, store_id, invoice_id)
    if not invoice:
        raise HTTPException(
            status_code=404,
            detail={"code": "INVOICE_NOT_FOUND", "message": f"Invoice '{invoice_id}' not found"},
        )

    return validate_invoice_draft(invoice)


@router.post(
    "/{invoice_id}/confirm",
    response_model=PurchaseInvoiceResponse,
    summary="Confirm a validated purchase invoice draft and persist to PostgreSQL",
)
async def confirm_purchase_invoice(
    store_id: str,
    invoice_id: str,
    confirm_data: PurchaseInvoiceConfirmRequest,
    request: Request,
) -> PurchaseInvoiceResponse:
    """Confirm a purchase invoice draft and persist finalized status in PostgreSQL.
    
    Safety Guarantee:
        Does NOT post to inventory or change stock ledgers (Module 4 isolation).
    """
    pool = _ensure_pg(request)

    if invoice_id in _temp_invoices:
        # Invoice was reviewed but not yet saved as draft; user clicked Confirm Inward directly.
        temp_data = _temp_invoices[invoice_id]

        validation = validate_invoice_draft(temp_data)
        if not validation.can_confirm:
            error_msgs = [e.message for e in validation.errors]
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail={
                    "code": "VALIDATION_FAILED",
                    "message": "Cannot confirm invoice with validation errors.",
                    "errors": error_msgs,
                },
            )

        supplier_ref = temp_data.get("supplier_id") or temp_data.get("supplier_name")
        inv_num = temp_data.get("invoice_number")
        if supplier_ref and inv_num:
            dup = await find_duplicate_invoice(pool, store_id, supplier_ref, inv_num, invoice_date=temp_data.get("invoice_date"))
            if dup:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail={
                        "code": "DUPLICATE_INVOICE_REFERENCE",
                        "message": "An invoice with this supplier and invoice number already exists",
                        "invoice_id": dup.get("id"),
                    },
                )

        temp_file_rel = temp_data.get("ocr_image_url")
        permanent_rel = None
        if temp_file_rel:
            permanent_rel = promote_temp_invoice_file(temp_file_rel, store_id, invoice_id)

        header = {
            "id": invoice_id,
            "store_id": store_id,
            "supplier_id": supplier_ref,
            "supplier_name": temp_data.get("supplier_name"),
            "invoice_number": inv_num or "",
            "invoice_date": temp_data.get("invoice_date"),
            "po_id": temp_data.get("po_id"),
            "subtotal": float(temp_data.get("subtotal") or 0.0),
            "tax_amount": float(temp_data.get("tax_amount") or temp_data.get("total_tax") or 0.0),
            "grand_total": float(temp_data.get("grand_total") or temp_data.get("total_amount") or 0.0),
            "ocr_image_url": permanent_rel,
            "payment_status": "CONFIRMED",
            "idempotency_key": confirm_data.idempotency_key or temp_data.get("idempotency_key") or uuid.uuid4().hex,
        }
        items = temp_data.get("items") or []

        try:
            await insert_purchase_invoice(pool, header, items)
        except DuplicateInvoiceReferenceError as exc:
            raise _duplicate_invoice_error() from exc
        except NumericFieldOverflowError as exc:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
                detail={"code": "NUMERIC_FIELD_OVERFLOW", "message": str(exc)},
            ) from exc

        _temp_invoices.pop(invoice_id, None)
        persisted = await get_purchase_invoice(pool, store_id, invoice_id)
        resp = _build_invoice_response(persisted)
        resp.status = InvoiceStatus.CONFIRMED
        resp.confirmed_at = datetime.now().astimezone()
        return resp

    # Invoice is already in PostgreSQL (saved draft), update to CONFIRMED
    invoice = await get_purchase_invoice(pool, store_id, invoice_id)
    if not invoice:
        raise HTTPException(
            status_code=404,
            detail={"code": "INVOICE_NOT_FOUND", "message": f"Invoice '{invoice_id}' not found"},
        )

    if invoice.get("payment_status") == "CONFIRMED":
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "INVOICE_ALREADY_CONFIRMED",
                "message": f"Purchase invoice '{invoice_id}' has already been confirmed and finalized.",
            },
        )

    validation = validate_invoice_draft(invoice)
    if not validation.can_confirm:
        error_msgs = [e.message for e in validation.errors]
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            detail={
                "code": "VALIDATION_FAILED",
                "message": "Cannot confirm invoice with validation errors.",
                "errors": error_msgs,
            },
        )

    # Check duplicate invoice constraint
    dup = await find_duplicate_invoice(
        pool,
        store_id,
        invoice.get("supplier_id"),
        invoice.get("invoice_number"),
        exclude_id=invoice_id,
        invoice_date=invoice.get("invoice_date"),
    )
    if dup:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "DUPLICATE_INVOICE_REFERENCE",
                "message": "An invoice with this supplier and invoice number already exists",
                "invoice_id": dup.get("id"),
            },
        )

    header_updates = {
        "payment_status": "CONFIRMED",
        "status": "CONFIRMED",
        "confirmed_at": datetime.now(timezone.utc),
    }
    await update_purchase_invoice(pool, store_id, invoice_id, header_updates)

    updated = await get_purchase_invoice(pool, store_id, invoice_id)
    resp = _build_invoice_response(updated)
    resp.status = InvoiceStatus.CONFIRMED
    resp.confirmed_at = datetime.now().astimezone()
    return resp


async def _resolve_catalogue_product(db: Any, raw_pid: Optional[str], raw_name: Optional[str]) -> tuple[str, str]:
    """Match an invoice line item against app_documents['products'] when available."""
    fallback_id = (raw_pid or raw_name or "UNMAPPED-ITEM").strip()
    fallback_name = (raw_name or raw_pid or "Invoice Item").strip()
    if db is None:
        return fallback_id[:32], fallback_name

    products_col = getattr(db, "products", None) or (db["products"] if hasattr(db, "__getitem__") else None)
    if products_col is None:
        return fallback_id[:32], fallback_name

    clean_pid = (raw_pid or "").strip().lower()
    clean_name = (raw_name or "").strip().lower()
    async for doc in products_col.find({}):
        doc_id = str(doc.get("id") or doc.get("_id") or "")
        brand = str(doc.get("brand_name") or doc.get("name") or "")
        generic = str(doc.get("generic_name") or "")
        if clean_pid and doc_id.lower() == clean_pid:
            return doc_id, brand or fallback_name
        if clean_name and (brand.lower() == clean_name or clean_name in brand.lower() or (generic and generic.lower() == clean_name)):
            return doc_id, brand or fallback_name
    return fallback_id[:32], fallback_name


@router.post(
    "/{invoice_id}/post-inventory",
    summary="Post confirmed purchase invoice items into inward stock ledger",
)
async def post_confirmed_invoice_to_inventory(
    store_id: str,
    invoice_id: str,
    request: Request,
) -> dict[str, Any]:
    """Authorize and post a CONFIRMED purchase invoice into shared Inventory (M5/M6/M8)."""
    from app.modules.inventory_batches_stock_ledger.schemas import InwardItemInput, InwardStockRequest
    from app.modules.inventory_batches_stock_ledger.service import InventoryService

    pool = _ensure_pg(request)
    invoice = await get_purchase_invoice(pool, store_id, invoice_id)
    if not invoice:
        raise HTTPException(
            status_code=404,
            detail={"code": "INVOICE_NOT_FOUND", "message": f"Invoice '{invoice_id}' not found"},
        )
    if invoice.get("payment_status") != "CONFIRMED":
        raise HTTPException(
            status_code=400,
            detail={
                "code": "INVOICE_NOT_CONFIRMED",
                "message": "Only CONFIRMED invoices can be posted to inventory.",
            },
        )

    if invoice.get("ocr_image_url") and not invoice.get("stock_posted_at"):
        raise HTTPException(
            status_code=409,
            detail={
                "code": "BILL_NOT_CHECKED",
                "message": "Open this scanned bill, check it and approve it to add its stock.",
            },
        )

    raw_items = invoice.get("items") or []
    if not raw_items:
        raise HTTPException(
            status_code=422,
            detail={"code": "NO_INVOICE_ITEMS", "message": "Invoice has no line items to post."},
        )

    db = getattr(request.app.state, "db", None)
    supplier_name = invoice.get("supplier_name") or invoice.get("supplier_id")
    inward_items: list[InwardItemInput] = []

    for item in raw_items:
        qty_val = float(item.get("quantity") or item.get("received_quantity") or 0)
        free_val = float(item.get("free_quantity") or 0)
        total_units = int(round(qty_val + free_val))
        if total_units <= 0:
            continue

        # The name confirmed on the review screen (possibly a catalogue match)
        # wins over the text the bill was read as.
        pid, pname = await _resolve_catalogue_product(
            db,
            item.get("product_id"),
            item.get("product_name") or item.get("raw_medicine_name"),
        )
        batch_no = str(item.get("batch_number") or f"INV-{invoice_id[-6:]}").strip().upper()
        exp_raw = item.get("expiry_date")
        if isinstance(exp_raw, date):
            exp_str = exp_raw.isoformat()
        elif isinstance(exp_raw, str) and exp_raw.strip():
            exp_str = exp_raw.strip()
        else:
            exp_str = "2099-12"

        unit_raw = str(item.get("unit") or "tablet").strip().lower()
        if unit_raw in ("units", "unit", "tab", "tabs", "tablets"):
            unit_raw = "tablet"
        elif unit_raw in ("strips",):
            unit_raw = "strip"
        elif unit_raw in ("boxes",):
            unit_raw = "box"

        rate_paise = int(round(float(item.get("unit_cost_price") or item.get("purchase_rate") or 0) * 100))
        inward_items.append(
            InwardItemInput(
                product_id=pid,
                product_name=pname,
                batch_number=batch_no,
                expiry_date=exp_str,
                quantity_entered=total_units,
                unit_entered=unit_raw,
                damaged_or_short=0,
                supplier_name=supplier_name,
                purchase_rate_paise=max(0, rate_paise),
            )
        )

    if not inward_items:
        raise HTTPException(
            status_code=422,
            detail={"code": "ZERO_QUANTITY_ITEMS", "message": "Invoice items must have positive quantity."},
        )

    inv_svc = InventoryService(db)
    target_doc_store = "main_store" if store_id == "default_store" else store_id
    idem_key = f"PINV-POST-{store_id}-{invoice_id}"
    inward_req = InwardStockRequest(
        source_type="PURCHASE_INVOICE",
        source_id=invoice_id,
        source_number=invoice.get("invoice_number") or invoice_id,
        verified_by="pharmacist_operator",
        items=inward_items,
        idempotency_key=idem_key,
    )
    res = await inv_svc.receive_stock(target_doc_store, inward_req)
    await update_purchase_invoice(
        pool, store_id, invoice_id, {"stock_posted_at": datetime.now(timezone.utc)}
    )

    # The shop now owes the supplier for this bill: add it to their ledger.
    from app.modules.supplier_ledger.posting import post_bill_to_ledger

    raw_date = invoice.get("invoice_date")
    if isinstance(raw_date, datetime):
        bill_date = raw_date.date()
    elif isinstance(raw_date, date):
        bill_date = raw_date
    else:
        try:
            bill_date = date.fromisoformat(str(raw_date)[:10]) if raw_date else None
        except ValueError:
            bill_date = None
    ledger = await post_bill_to_ledger(
        None,  # the ledger uses the app's asyncpg pool, not this module's psycopg one
        db,
        store_id=store_id,
        supplier_name=str(supplier_name or ""),
        bill_id=invoice_id,
        bill_number=str(invoice.get("invoice_number") or invoice_id),
        bill_date=bill_date,
        amount=float(invoice.get("grand_total") or 0),
        notes=f"Supplier bill {invoice.get('invoice_number') or invoice_id}",
        actor="pharmacist_operator",
    )
    return {
        "success": True,
        "supplier_ledger_posted": ledger.get("posted", False),
        "invoice_id": invoice_id,
        "store_id": store_id,
        "transaction_id": res.transaction_id,
        "items_added": res.items_count,
        "total_base_units_added": res.total_base_units_added,
        "posted_at": res.posted_at,
    }


@router.post(
    "/{invoice_id}/cancel",
    summary="Cancel temporary invoice processing session and clean up temporary storage",
)
async def cancel_purchase_invoice(
    store_id: str,
    invoice_id: str,
) -> dict[str, Any]:
    """Clean up temporary upload session without touching PostgreSQL."""
    if invoice_id in _temp_invoices:
        temp_data = _temp_invoices.pop(invoice_id, None)
        if temp_data and temp_data.get("ocr_image_url"):
            cleanup_temp_invoice_file(temp_data["ocr_image_url"])
    return {
        "status": "CANCELLED",
        "invoice_id": invoice_id,
        "message": "Temporary processing session cancelled. No permanent database records created.",
    }


@router.delete(
    "/{invoice_id}",
    summary="Delete a saved bill that was never confirmed",
)
async def delete_unconfirmed_purchase_invoice(
    store_id: str,
    invoice_id: str,
    request: Request,
) -> dict[str, Any]:
    """Remove a draft bill and its file. Confirmed bills are refused and stay as they are."""
    if invoice_id in _temp_invoices:
        temp_data = _temp_invoices.pop(invoice_id, None)
        if temp_data and temp_data.get("ocr_image_url"):
            cleanup_temp_invoice_file(temp_data["ocr_image_url"])
        return {"status": "DELETED", "invoice_id": invoice_id}

    pool = _ensure_pg(request)
    invoice = await get_purchase_invoice(pool, store_id, invoice_id)
    if not invoice or str(invoice.get("store_id")) != store_id:
        raise HTTPException(
            status_code=404,
            detail={"code": "INVOICE_NOT_FOUND", "message": f"Invoice '{invoice_id}' not found for store '{store_id}'"},
        )
    if is_confirmed_invoice(invoice):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "INVOICE_ALREADY_CONFIRMED",
                "message": "This bill was confirmed, so it cannot be deleted.",
            },
        )
    deleted = await delete_unconfirmed_invoice(pool, store_id, invoice_id)
    if not deleted:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "code": "INVOICE_ALREADY_CONFIRMED",
                "message": "This bill was confirmed, so it cannot be deleted.",
            },
        )
    rel = str(deleted.get("ocr_image_url") or deleted.get("file_path") or "")
    if rel:
        try:
            stored = resolve_safe_file_path(rel)
            stored.unlink(missing_ok=True)
            if stored.parent.is_dir() and not any(stored.parent.iterdir()):
                stored.parent.rmdir()
        except HTTPException:
            pass  # the file was already gone
        except OSError:
            logger.warning("Could not remove the file of deleted bill %s", invoice_id)
    return {"status": "DELETED", "invoice_id": invoice_id}


@router.get(
    "/{invoice_id}/file",
    summary="Securely stream the uploaded purchase invoice document",
)
async def preview_purchase_invoice_file(
    store_id: str,
    invoice_id: str,
    request: Request,
) -> FileResponse:
    """Retrieve and stream an invoice document, enforcing store tenant isolation."""
    file_path_str = None
    if invoice_id in _temp_invoices:
        file_path_str = _temp_invoices[invoice_id].get("ocr_image_url")
    else:
        pool = _ensure_pg(request)
        invoice = await get_purchase_invoice(pool, store_id, invoice_id)
        if invoice:
            file_path_str = invoice.get("ocr_image_url")

    if not file_path_str:
        raise HTTPException(
            status_code=404,
            detail={
                "code": "INVOICE_NOT_FOUND",
                "message": f"Invoice '{invoice_id}' not found for store '{store_id}'",
            },
        )

    safe_file_path = resolve_safe_file_path(file_path_str)
    import mimetypes
    media_type, _ = mimetypes.guess_type(safe_file_path.name)
    if not media_type:
        media_type = "application/octet-stream"
    filename = safe_file_path.name

    return FileResponse(
        path=safe_file_path,
        media_type=media_type,
        filename=filename,
        content_disposition_type="inline",
    )


@router.get(
    "/",
    response_model=PurchaseInvoiceListResponse,
    summary="List store purchase invoices with pagination",
)
async def list_store_purchase_invoices(
    store_id: str,
    request: Request,
    status_filter: Optional[str] = Query(None, alias="status"),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
) -> PurchaseInvoiceListResponse:
    """List purchase invoices for a store with optional status filter and pagination."""
    pool = _ensure_pg(request)

    items_raw, total_count = await list_purchase_invoices(
        pool=pool,
        store_id=store_id,
        status=status_filter,
        page=page,
        page_size=page_size,
    )

    summaries = []
    for item in items_raw:
        inv_date = item.get("invoice_date")
        if isinstance(inv_date, str):
            try:
                inv_date = date.fromisoformat(inv_date)
            except ValueError:
                inv_date = None

        created_at = item.get("created_at")
        if isinstance(created_at, str):
            created_at = datetime.fromisoformat(created_at)

        p_status = (item.get("payment_status") or "").upper()
        s_status = (item.get("status") or "").upper()
        if p_status in {"CONFIRMED", "POSTED", "PAID"} or s_status in {"CONFIRMED", "POSTED", "PAID"}:
            inv_status = InvoiceStatus.CONFIRMED
        elif p_status in {"CANCELLED", "VOID"} or s_status in {"CANCELLED", "VOID"}:
            inv_status = InvoiceStatus.CANCELLED
        elif p_status in {"FAILED", "ERROR"} or s_status in {"FAILED", "ERROR"}:
            inv_status = InvoiceStatus.FAILED
        else:
            inv_status = InvoiceStatus.UPLOADED

        summaries.append(
            PurchaseInvoiceSummaryResponse(
                id=item["id"],
                store_id=item["store_id"],
                supplier_name=item.get("supplier_name") or item.get("supplier_id") or "Supplier",
                invoice_number=item.get("invoice_number"),
                invoice_date=inv_date,
                status=inv_status,
                total_amount=float(item.get("grand_total") or 0),
                total_items=int(item.get("total_items") or 0),
                unmatched_items=int(item.get("unmatched_items") or 0),
                file_name=item.get("file_name"),
                created_at=created_at,
                confirmed_at=item.get("confirmed_at"),
            )
        )

    return PurchaseInvoiceListResponse(
        items=summaries,
        total_count=total_count,
        page=page,
        page_size=page_size,
    )


@router.get(
    "/{invoice_id}",
    response_model=PurchaseInvoiceResponse,
    summary="Retrieve full purchase invoice details",
)
async def get_purchase_invoice_detail(
    store_id: str,
    invoice_id: str,
    request: Request,
) -> PurchaseInvoiceResponse:
    """Retrieve full invoice header and line items for a specific store."""
    if invoice_id in _temp_invoices:
        return _build_invoice_response(_temp_invoices[invoice_id])

    pool = _ensure_pg(request)

    invoice = await get_purchase_invoice(pool, store_id, invoice_id)
    if not invoice:
        raise HTTPException(
            status_code=404,
            detail={
                "code": "INVOICE_NOT_FOUND",
                "message": f"Invoice '{invoice_id}' not found for store '{store_id}'",
            },
        )

    return _build_invoice_response(invoice)
