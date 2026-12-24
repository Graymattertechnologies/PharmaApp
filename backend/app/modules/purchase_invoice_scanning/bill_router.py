"""Scan, tally and approve a supplier bill.

A bill is read into a form, every check runs on the server after each change,
and stock is added only by ``approve``, which refuses while any flag is open.
"""

from __future__ import annotations

import hashlib
import logging
import uuid
from datetime import date
from decimal import Decimal
from typing import Any, Optional

from fastapi import APIRouter, HTTPException, Request, Response
from fastapi.encoders import jsonable_encoder
from psycopg.errors import UniqueViolation
from pydantic import BaseModel, Field

from app.core.errors import ApiError
from app.modules.purchase_invoice_scanning import bill_store as store
from app.modules.purchase_invoice_scanning.bill_form import Acceptance, BillForm, BillItem, CheckSettings, PrintedTotals
from app.modules.purchase_invoice_scanning.bill_scan import _keep_valid, scan_bill
from app.modules.purchase_invoice_scanning.db import find_invoice_by_file_hash, get_purchase_invoice, is_confirmed_invoice
from app.modules.purchase_invoice_scanning.ocr import (
    MAX_BILL_PAGES,
    CorruptedPDFError,
    EncryptedPDFError,
    PDFDependencyMissingError,
    TesseractNotInstalledError,
    UnreadableImageError,
    UnreadablePDFError,
)
from app.modules.purchase_invoice_scanning.photo_check import (
    RetakePhotoError,
    bill_page_count,
    bill_page_image,
    join_pages,
)
from app.modules.purchase_invoice_scanning.printed_totals import read_pack
from app.modules.purchase_invoice_scanning.router import _ensure_pg, _temp_invoices
from app.modules.purchase_invoice_scanning.storage import (
    compute_sha256,
    detect_and_validate_format,
    extract_upload_payload,
    promote_temp_invoice_file,
    resolve_safe_file_path,
    sanitize_filename,
    save_temp_invoice_file,
)
from app.modules.purchase_invoice_scanning.tally import check_bill, dec

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/stores/{store_id}/purchase-invoices", tags=["Purchase Invoices"])


class CheckRequest(BaseModel):
    form: BillForm


class SaveRequest(CheckRequest):
    accepted: list[Acceptance] = Field(default_factory=list, max_length=500)


class RejectRequest(CheckRequest):
    reason: str = Field(min_length=3, max_length=500)


def _error(status: int, code: str, message: str, **extra: Any) -> HTTPException:
    return HTTPException(status_code=status, detail={"code": code, "message": message, **extra})


async def _actor(request: Request) -> str:
    """The signed-in person's name for the history, else their id."""
    user_id = str((getattr(request.state, "user", None) or {}).get("user_id") or "")
    if not user_id:
        return "Unknown"
    try:
        async with _ensure_pg(request).connection() as conn:
            row = await (await conn.execute("SELECT full_name FROM users WHERE id::text = %s", [user_id])).fetchone()
        return (row and row[0]) or user_id
    except Exception:
        logger.exception("Could not look up who is signed in")
        return user_id


class _Bill:
    """A bill being checked: an unsaved scan or a saved row."""

    def __init__(self, invoice_id: str, row: dict[str, Any], *, temp: bool, check: Optional[dict[str, Any]]) -> None:
        self.id, self.row, self.temp, self.check = invoice_id, row, temp, check

    @property
    def scan(self) -> Optional[dict[str, Any]]:
        return self.row.get("scan") if self.temp else (self.check or {}).get("scan")

    @property
    def file(self) -> Optional[str]:
        return self.row.get("ocr_image_url")

    @property
    def posted(self) -> bool:
        return not self.temp and bool(self.row.get("stock_posted_at"))

    @property
    def rejected(self) -> bool:
        return not self.temp and self.row.get("payment_status") == "CANCELLED"

    @property
    def status(self) -> str:
        if self.rejected:
            return "REJECTED"
        return "APPROVED" if self.posted else "NEEDS_REVIEW"

    def saved_form(self) -> Optional[BillForm]:
        if self.check:
            return BillForm.model_validate(self.check["form"])
        if self.scan:
            return BillForm.model_validate(self.scan["form"])
        return None


async def _load(request: Request, store_id: str, invoice_id: str) -> _Bill:
    temp = _temp_invoices.get(invoice_id)
    if temp and temp.get("store_id") == store_id:
        return _Bill(invoice_id, temp, temp=True, check=None)
    pool = _ensure_pg(request)
    row = await get_purchase_invoice(pool, store_id, invoice_id)
    if not row or str(row.get("store_id")) != store_id:
        raise _error(404, "INVOICE_NOT_FOUND", "This bill was not found. If it was not saved, scan it again.")
    return _Bill(invoice_id, row, temp=False, check=await store.load_check(pool, store_id, invoice_id))


def _require_open(bill: _Bill) -> None:
    if bill.posted:
        raise _error(409, "BILL_ALREADY_APPROVED", "This bill is approved and its stock was added, so it cannot be changed.")
    if bill.rejected:
        raise _error(409, "BILL_REJECTED", "This bill was rejected. Scan the corrected bill instead.")


def _form_from_rows(row: dict[str, Any]) -> BillForm:
    """A form for a bill saved without a scan (typed in by hand)."""
    items = []
    for line in row.get("items") or []:
        name = line.get("product_name") or line.get("raw_medicine_name")
        values = {
            "line_id": line.get("line_id") or line["id"],
            "product_name": name,
            "bill_text": line.get("raw_medicine_name") or name,
            **read_pack(None, name or ""),
            "hsn_code": line.get("hsn_code"),
            "batch_number": line.get("batch_number"),
            "expiry_date": line.get("expiry_date"),
            "quantity": line.get("received_quantity"),
            "free_quantity": line.get("free_quantity") or 0,
            "mrp": line.get("mrp") or None,
            "rate": line.get("purchase_rate"),
            "discount_percent": line.get("discount_percent") or 0,
            "gst_percent": line.get("tax_rate"),
            "amount": line.get("line_total"),
        }
        items.append(_keep_valid(BillItem, {k: float(v) if isinstance(v, Decimal) else v for k, v in values.items()}))
    total = row.get("grand_total")
    form = _keep_valid(
        BillForm,
        {key: row.get(key) for key in ("supplier_name", "supplier_gstin", "invoice_number", "invoice_date", "po_id")},
    )
    form.items = items
    form.printed = PrintedTotals(grand_total=float(total) if total else None)
    return form


def _open_doubts(scan: Optional[dict[str, Any]], form: BillForm) -> list[dict[str, Any]]:
    """The scan's doubts about values staff have not changed since."""
    if not scan:
        return []
    now, first = form.model_dump(mode="json"), scan["form"]

    def value(data: dict[str, Any], line_id: Optional[str], field: str) -> Any:
        if line_id:
            data = next((item for item in data["items"] if item["line_id"] == line_id), {})
        elif field == "items":
            return len(data["items"])
        elif field in data["printed"]:
            data = data["printed"]
        return data.get(field)

    return [
        doubt
        for doubt in scan["doubts"]
        if value(now, doubt["line_id"], doubt["field"]) == value(first, doubt["line_id"], doubt["field"])
    ]


async def _check(pool: Any, store_id: str, bill: _Bill, form: BillForm) -> dict[str, Any]:
    if len({item.line_id for item in form.items}) != len(form.items):
        raise _error(422, "REPEATED_LINE", "Two items on this bill have the same id. Open the bill again.")
    result = check_bill(
        form,
        settings=await store.load_settings(pool, store_id),
        profile=await store.load_profile(pool, store_id, form.supplier_gstin, form.supplier_name),
        doubts=_open_doubts(bill.scan, form),
        last_mrps=await store.last_mrps(pool, store_id, form, bill.id),
        duplicate=await store.find_duplicate_bill(pool, store_id, form, bill.id),
    )
    places = (bill.scan or {}).get("places") or {}
    for flag in result["flags"]:
        row = flag["line_id"] or ""
        flag["place"] = places.get(f"{row}|{flag['field']}") or (places.get(f"{row}|") if row else None)
    return result


async def _view(pool: Any, store_id: str, bill: _Bill) -> dict[str, Any]:
    scan = bill.scan
    form = bill.saved_form() or _form_from_rows(bill.row)
    closed = bill.posted or bill.rejected
    result = bill.check["result"] if closed and bill.check else await _check(pool, store_id, bill, form)
    return jsonable_encoder(
        {
            "invoice_id": bill.id,
            "status": bill.status,
            "needs_scan": bool(bill.file) and scan is None and not closed,
            # Bills posted before this check existed have nothing to show.
            "has_check": bill.check is not None,
            "is_saved": not bill.temp,
            "is_confirmed": not bill.temp and is_confirmed_invoice(bill.row),
            "form": form,
            "scan_form": scan and scan["form"],
            "notes": (scan or {}).get("notes") or [],
            "reader": (scan or {}).get("reader"),
            "pages": len(scan["pages"]) or 1 if scan and bill.file else (1 if bill.file else 0),
            "accepted": (bill.check or {}).get("accepted") or [],
            "check": result,
        }
    )


# --- Settings (before the addresses that take a bill id) ------------------------


@router.get("/bill-check-settings", summary="Limits used when a bill is checked")
async def get_check_settings(store_id: str, request: Request) -> CheckSettings:
    return await store.load_settings(_ensure_pg(request), store_id)


@router.put("/bill-check-settings", summary="Change the limits used when a bill is checked")
async def put_check_settings(store_id: str, settings: CheckSettings, request: Request) -> CheckSettings:
    await store.save_settings(_ensure_pg(request), store_id, settings, await _actor(request))
    return settings


# --- Reading the bill -------------------------------------------------------------


@router.post("/{invoice_id}/pages", summary="Add another page to a bill that is not read yet")
async def add_bill_page(store_id: str, invoice_id: str, request: Request) -> dict[str, Any]:
    temp = _temp_invoices.get(invoice_id)
    if not temp or temp.get("store_id") != store_id:
        raise _error(404, "INVOICE_NOT_FOUND", "This bill was not found. If it was not saved, scan it again.")
    data, filename, _ = await extract_upload_payload(request)
    kind = detect_and_validate_format(data, sanitize_filename(filename))
    old_file = str(temp["ocr_image_url"])
    try:
        joined = join_pages(resolve_safe_file_path(old_file), data, "pdf" if kind == "application/pdf" else "image")
    except HTTPException:
        raise
    except Exception as exc:
        raise _error(422, "PAGE_NOT_READABLE", "This page could not be opened. Take the photo again.") from exc
    file_hash = hashlib.sha256(f"{temp['idempotency_key']}{compute_sha256(data)}".encode()).hexdigest()
    existing = await find_invoice_by_file_hash(_ensure_pg(request), store_id, file_hash)
    if existing:
        raise _error(
            409, "DUPLICATE_INVOICE_FILE", "An identical invoice document has already been uploaded",
            invoice_id=existing.get("id"),
        )
    name = f"bill-{uuid.uuid4().hex[:8]}.pdf"
    relative, safe_name, size, content_type = save_temp_invoice_file(store_id, invoice_id, joined, name)
    path = resolve_safe_file_path(relative)
    pages = bill_page_count(path)
    if pages > MAX_BILL_PAGES:
        path.unlink(missing_ok=True)
        raise _error(422, "TOO_MANY_PAGES", f"A bill can have at most {MAX_BILL_PAGES} pages.")
    resolve_safe_file_path(old_file).unlink(missing_ok=True)
    temp.update(
        ocr_image_url=relative, file_path=str(path), file_name=safe_name, file_size_bytes=size,
        content_type=content_type, idempotency_key=file_hash, scan=None,
    )
    return {"invoice_id": invoice_id, "pages": pages}


@router.get("/{invoice_id}/pages/{page}", summary="One page of the bill as a picture")
async def get_bill_page(store_id: str, invoice_id: str, page: int, request: Request) -> Response:
    from starlette.concurrency import run_in_threadpool

    bill = await _load(request, store_id, invoice_id)
    path = resolve_safe_file_path(bill.file) if bill.file else None
    if path is None or not 0 <= page < await run_in_threadpool(bill_page_count, path):
        raise _error(404, "PAGE_NOT_FOUND", "This bill has no such page.")
    pages = (bill.scan or {}).get("pages") or []
    turned = pages[page]["turned"] if page < len(pages) else 0
    image = await run_in_threadpool(bill_page_image, path, page, turned)
    return Response(image, media_type="image/jpeg", headers={"Cache-Control": "private, no-store"})


@router.post("/{invoice_id}/scan", summary="Read the bill into a form and check it")
async def scan_supplier_bill(store_id: str, invoice_id: str, request: Request) -> dict[str, Any]:
    """Nothing is saved for a new upload; a saved bill keeps its new reading."""
    pool = _ensure_pg(request)
    bill = await _load(request, store_id, invoice_id)
    _require_open(bill)
    if not bill.file:
        raise _error(422, "NO_BILL_FILE", "This bill has no photo or PDF to read.")
    path = resolve_safe_file_path(bill.file)

    async def profile(gstin: Optional[str], name: Optional[str]) -> dict[str, Any]:
        return await store.load_profile(pool, store_id, gstin, name)

    try:
        if bill_page_count(path) > MAX_BILL_PAGES:
            raise _error(422, "TOO_MANY_PAGES", f"A bill can have at most {MAX_BILL_PAGES} pages.")
        scan = await scan_bill(path, profile)
    except HTTPException:
        raise
    except RetakePhotoError as exc:
        raise _error(422, "RETAKE_PHOTO", str(exc)) from exc
    except (UnreadableImageError, UnreadablePDFError) as exc:
        raise _error(422, "RETAKE_PHOTO", "Nothing could be read. Take a clearer photo of the whole bill.") from exc
    except EncryptedPDFError as exc:
        raise _error(422, "ENCRYPTED_PDF", "This PDF has a password. Upload one without a password.") from exc
    except CorruptedPDFError as exc:
        raise _error(422, "CORRUPTED_PDF", "This PDF is damaged and cannot be opened.") from exc
    except (PDFDependencyMissingError, TesseractNotInstalledError) as exc:
        raise _error(503, "OCR_NOT_CONFIGURED", "Bill reading is not installed on the server.") from exc
    except Exception as exc:
        logger.exception("Reading bill %s failed", invoice_id)
        raise _error(500, "OCR_PIPELINE_ERROR", "The bill could not be read. Please try again.") from exc

    if bill.temp:
        bill.row["scan"] = scan
    else:
        bill.check = {"status": "NEEDS_REVIEW", "scan": scan, "form": scan["form"], "result": None, "accepted": []}
    return await _view(pool, store_id, bill)


@router.get("/{invoice_id}/bill", summary="The bill's form with the result of every check")
async def get_bill(store_id: str, invoice_id: str, request: Request) -> dict[str, Any]:
    return await _view(_ensure_pg(request), store_id, await _load(request, store_id, invoice_id))


@router.post("/{invoice_id}/check", summary="Run every check on the corrected form")
async def check_supplier_bill(store_id: str, invoice_id: str, body: CheckRequest, request: Request) -> dict[str, Any]:
    bill = await _load(request, store_id, invoice_id)
    return jsonable_encoder(await _check(_ensure_pg(request), store_id, bill, body.form))


# --- Saving, approving and rejecting ----------------------------------------------


def _header(bill: _Bill, form: BillForm, result: dict[str, Any], payment_status: str) -> dict[str, Any]:
    totals = result["totals"]
    printed = form.printed.grand_total
    header: dict[str, Any] = {
        "supplier_id": (form.supplier_name or "")[:64] or None,
        "supplier_name": form.supplier_name,
        "supplier_gstin": form.supplier_gstin,
        "invoice_number": form.invoice_number,
        "invoice_date": form.invoice_date,
        "po_id": form.po_id,
        "subtotal": totals["subtotal"],
        "total_discount": totals["discount"],
        "total_tax": totals["gst"],
        "round_off": totals["rounding"],
        # What the supplier asks for, which is what the shop owes.
        "grand_total": totals["grand_total"] if printed is None else printed,
        "total_amount": totals["grand_total"] if printed is None else printed,
        "payment_status": payment_status,
        "status": payment_status if payment_status == "CANCELLED" else "REVIEW_REQUIRED",
    }
    if payment_status == "CANCELLED":
        header["idempotency_key"] = uuid.uuid4().hex  # the same photo may be scanned again
    elif bill.temp:
        header["idempotency_key"] = bill.row["idempotency_key"]
    else:
        header["idempotency_key"] = bill.row.get("idempotency_key") or uuid.uuid4().hex
    if bill.temp:
        for column in ("file_name", "file_size_bytes", "content_type"):
            header[column] = bill.row.get(column)
    header["ocr_image_url"] = bill.file
    return header


def _rows(bill: _Bill, form: BillForm, result: dict[str, Any]) -> list[dict[str, Any]]:
    rows = []
    for number, (item, sums) in enumerate(zip(form.items, result["items"]), start=1):
        gst = dec(item.gst_percent)
        net = dec(sums["cost"]) / (1 + gst / 100)
        name = item.product_name or item.bill_text or f"Item {number}"
        rows.append(
            {
                "id": f"{bill.id}-{number:03d}",
                "line_id": item.line_id,
                "raw_medicine_name": item.bill_text or name,
                "medicine_name": name,
                "product_name": name,
                "product_id": name[:64],
                "is_matched": bool(item.product_name),
                "hsn_code": item.hsn_code,
                "batch_number": item.batch_number,
                "expiry_date": item.expiry_date,
                "quantity": item.quantity or 0,
                "received_quantity": item.quantity or 0,
                "free_quantity": item.free_quantity or 0,
                "unit": item.unit,
                "pack_size": item.pack_size or 1,
                "base_quantity": sums["received"],
                "unit_cost_price": item.rate,
                "purchase_rate": item.rate,
                "mrp": item.mrp,
                "discount_percent": item.discount_percent or 0,
                "discount_amount": round(dec(sums["rate_value"]) * dec(item.discount_percent) / 100, 2),
                "tax_rate": item.gst_percent or 0,
                "tax_amount": round(dec(sums["cost"]) - net, 2),
                "line_total": round(net, 2),
            }
        )
    return rows


async def _save(
    pool: Any,
    store_id: str,
    bill: _Bill,
    form: BillForm,
    result: dict[str, Any],
    accepted: list[dict[str, Any]],
    actor: str,
    *,
    status: str,
    events: list[tuple[str, dict[str, Any]]],
) -> None:
    before = bill.check["form"] if bill.check else (bill.scan or {}).get("form")
    if before is None:
        before = _form_from_rows(bill.row).model_dump(mode="json")
    history: list[tuple[str, dict[str, Any]]] = []
    if bill.scan and not bill.check:
        history.append(("SCANNED", {"reader": bill.scan.get("reader")}))
    history += store.changes(before, form.model_dump(mode="json"))
    known = {entry["key"] for entry in (bill.check or {}).get("accepted") or []}
    names = {item.line_id: item.product_name or item.bill_text for item in form.items}
    history += [
        ("ACCEPTED", {"item": names.get(entry["line_id"]), **{k: entry[k] for k in ("code", "message", "reason")}})
        for entry in accepted
        if entry["key"] not in known
    ]
    if bill.temp:
        bill.row["ocr_image_url"] = promote_temp_invoice_file(bill.file, store_id, bill.id)
    if status == "REJECTED":
        payment = "CANCELLED"
    else:
        payment = "UNPAID" if bill.temp else bill.row.get("payment_status") or "UNPAID"
    try:
        await store.save_check(
            pool, store_id, bill.id,
            header=_header(bill, form, result, payment),
            items=_rows(bill, form, result),
            status=status, scan=bill.scan, form=form, result=result, accepted=accepted,
            actor=actor, events=history + events,
        )
    except UniqueViolation as exc:
        raise _error(409, "DUPLICATE_INVOICE_REFERENCE", "This supplier's bill with the same number is already saved.") from exc
    except store.BillClosedError as exc:
        raise _error(409, "BILL_ALREADY_APPROVED", "This bill is approved and its stock was added, so it cannot be changed.") from exc
    _temp_invoices.pop(bill.id, None)


def _match_accepted(result: dict[str, Any], accepted: list[Acceptance]) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Accepted flags with their reasons, and the flags still open."""
    reasons = {entry.key: entry.reason for entry in accepted}
    kept, still_open = [], []
    for flag in result["flags"]:
        if flag["can_accept"] and flag["key"] in reasons:
            kept.append({**{k: flag[k] for k in ("key", "code", "line_id", "field", "message")}, "reason": reasons[flag["key"]]})
        else:
            still_open.append(flag)
    return kept, still_open


@router.put("/{invoice_id}/bill", summary="Save the bill to finish later")
async def save_bill(store_id: str, invoice_id: str, body: SaveRequest, request: Request) -> dict[str, Any]:
    pool = _ensure_pg(request)
    bill = await _load(request, store_id, invoice_id)
    _require_open(bill)
    result = await _check(pool, store_id, bill, body.form)
    if result["duplicate_id"] and bill.temp:
        raise _error(
            409, "DUPLICATE_INVOICE_REFERENCE", "This supplier's bill with the same number is already saved.",
            invoice_id=result["duplicate_id"],
        )
    accepted, _ = _match_accepted(result, body.accepted)
    await _save(pool, store_id, bill, body.form, result, accepted, await _actor(request), status="NEEDS_REVIEW", events=[])
    return await _view(pool, store_id, await _load(request, store_id, invoice_id))


@router.post("/{invoice_id}/reject", summary="Reject the bill; no stock is added")
async def reject_bill(store_id: str, invoice_id: str, body: RejectRequest, request: Request) -> dict[str, Any]:
    pool = _ensure_pg(request)
    bill = await _load(request, store_id, invoice_id)
    _require_open(bill)
    result = await _check(pool, store_id, bill, body.form)
    result["result"] = "REJECTED"
    await _save(
        pool, store_id, bill, body.form, result, [], await _actor(request),
        status="REJECTED", events=[("REJECTED", {"reason": body.reason})],
    )
    return {"invoice_id": invoice_id, "status": "REJECTED"}


@router.post("/{invoice_id}/approve", summary="Approve the checked bill and add its stock")
async def approve_bill(store_id: str, invoice_id: str, body: SaveRequest, request: Request) -> dict[str, Any]:
    pool = _ensure_pg(request)
    async with pool.connection() as lock:
        # Held until this block ends, so a second tap cannot add stock twice.
        row = await (await lock.execute("SELECT pg_try_advisory_xact_lock(hashtext(%s))", [invoice_id])).fetchone()
        if not row[0]:
            raise _error(409, "APPROVAL_IN_PROGRESS", "This bill is being approved. Please wait.")
        return await _approve(pool, store_id, invoice_id, body, request)


async def _approve(pool: Any, store_id: str, invoice_id: str, body: SaveRequest, request: Request) -> dict[str, Any]:
    bill = await _load(request, store_id, invoice_id)
    if bill.posted:
        return {"invoice_id": invoice_id, "status": "APPROVED", "already_done": True}
    _require_open(bill)
    actor = await _actor(request)
    form = body.form
    if bill.check and bill.check["status"] == "APPROVED":
        # Approved before, but the server stopped while adding stock: finish
        # exactly what was approved then.
        form, result = BillForm.model_validate(bill.check["form"]), bill.check["result"]
    else:
        result = await _check(pool, store_id, bill, form)
        accepted, still_open = _match_accepted(result, body.accepted)
        if still_open or result["missing_counts"]:
            raise HTTPException(
                status_code=422,
                detail={
                    "code": "BILL_NOT_MATCHED",
                    "message": "Correct or accept every flag and enter every count before approving.",
                    "check": jsonable_encoder(result),
                },
            )
        await _save(
            pool, store_id, bill, form, result, accepted, actor, status="APPROVED",
            events=[("APPROVED", {"result": result["result"], "grand_total": result["totals"]["grand_total"]})],
        )

    try:
        added = await _add_stock(request, store_id, invoice_id, form, actor)
    except (HTTPException, ApiError):
        # Refused before anything was added (plan limit, for example).
        async with pool.connection() as conn:
            await conn.execute("UPDATE purchase_bill_checks SET status = 'NEEDS_REVIEW' WHERE invoice_id = %s", [invoice_id])
        raise
    scan = bill.scan or {}
    await store.finish_check(
        pool, store_id, invoice_id, form=form, actor=actor, detail={"quantity": added},
        learned={
            "columns": scan.get("columns"),
            "header_line": scan.get("header_line"),
            "amount_basis": result["amount_basis"],
            "quantity_basis": result["quantity_basis"],
        },
    )
    ledger = await _post_to_ledger(request, store_id, invoice_id, form, result, actor)
    return {
        "invoice_id": invoice_id, "status": "APPROVED", "result": result["result"],
        "quantity_added": added, "supplier_ledger_posted": ledger,
    }


async def _add_stock(request: Request, store_id: str, invoice_id: str, form: BillForm, actor: str) -> int:
    """Add what staff counted, by batch and expiry. Returns the quantity added."""
    from app.modules.inventory_batches_stock_ledger.schemas import InwardItemInput, InwardStockRequest
    from app.modules.inventory_batches_stock_ledger.service import InventoryService

    # The stock ledger takes a batch once per bill, so rows sharing a medicine
    # and batch (a bill can list free goods separately) are added together.
    lines: dict[tuple[str, str], InwardItemInput] = {}
    for item in form.items:
        if not item.count:
            continue
        name = item.product_name or ""
        batch = item.batch_number or "NO BATCH"
        key = (name.lower(), batch)
        if key in lines:
            lines[key].quantity_entered += item.count
            continue
        rate = dec(item.rate) / (dec(item.strips_per_box) if item.unit == "box" and item.strips_per_box else 1)
        lines[key] = InwardItemInput(
            # Short ids are the name itself; long ones must not collide.
            product_id=name if len(name) <= 32 else f"{name[:21].strip()}-{hashlib.sha256(name.lower().encode()).hexdigest()[:10]}",
            product_name=name,
            batch_number=batch,
            expiry_date=item.expiry_date or "2099-12",
            quantity_entered=item.count,
            supplier_name=form.supplier_name,
            purchase_rate_paise=int(round(rate * 100)),
            mrp=item.mrp,
        )
    if not lines:
        return 0
    result = await InventoryService(getattr(request.app.state, "db", None)).receive_stock(
        store_id,
        InwardStockRequest(
            source_type="PURCHASE_INVOICE",
            source_id=invoice_id,
            source_number=form.invoice_number or invoice_id,
            verified_by=actor if len(actor) > 1 else "staff",
            items=list(lines.values()),
            idempotency_key=f"PINV-POST-{store_id}-{invoice_id}",
        ),
    )
    return result.total_base_units_added


async def _post_to_ledger(
    request: Request, store_id: str, invoice_id: str, form: BillForm, result: dict[str, Any], actor: str
) -> bool:
    from app.modules.supplier_ledger.posting import post_bill_to_ledger

    amount = form.printed.grand_total
    posted = await post_bill_to_ledger(
        None,
        getattr(request.app.state, "db", None),
        store_id=store_id,
        supplier_name=form.supplier_name or "",
        bill_id=invoice_id,
        bill_number=form.invoice_number or invoice_id,
        bill_date=form.invoice_date or date.today(),
        amount=float(result["totals"]["grand_total"] if amount is None else amount),
        notes=f"Supplier bill {form.invoice_number or invoice_id}",
        actor=actor,
    )
    return bool(posted.get("posted"))


@router.get("/{invoice_id}/history", summary="Who changed, accepted or approved what, and when")
async def bill_history(store_id: str, invoice_id: str, request: Request) -> dict[str, Any]:
    return jsonable_encoder({"events": await store.load_events(_ensure_pg(request), store_id, invoice_id)})
