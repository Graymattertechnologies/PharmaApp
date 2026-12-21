"""FastAPI router for Module 8: Outward Sales Report Scanning.

Follows clean modular-monolith architectural guidelines:
- Router remains thin: delegates all business logic to SalesReportScanningService.
- Database access stays isolated in SalesReportRepository.
- Soft-deletion only: DELETE endpoint performs logical deletion preserving audit records.
- Complete audit trail exposed via GET /{report_id}/audit-trail.
"""

from typing import List, Optional
from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request

from app.common.shop_guard import require_chosen_shop
from app.modules.outward_sales_report_scanning.schemas import (
    AuditLogOut,
    ConfirmAndPostResponse,
    SalesReportOut,
    SalesReportUpdateLinesRequest,
    SalesReportUploadRequest,
    SoftDeleteResponse,
)
from app.modules.outward_sales_report_scanning.service import SalesReportScanningService

router = APIRouter(prefix="/sales-reports", tags=["Outward Sales Report Scanning (Module 8)"])


def _get_service(request: Request) -> SalesReportScanningService:
    return SalesReportScanningService(db=getattr(request.app.state, "db", None))


async def own_report(report_id: str, request: Request, shop_id: Optional[str] = Depends(require_chosen_shop)) -> str:
    """The report id, once it is known to belong to the shop in use."""
    if shop_id is not None:
        report = await _get_service(request).get_report(report_id)
        if report.store_id != shop_id:
            raise HTTPException(status_code=404, detail="Sales report not found.")
    return report_id


@router.post("/scan", response_model=SalesReportOut, status_code=201)
async def scan_and_extract_report(body: SalesReportUploadRequest, request: Request):
    """Scan / upload sales register image and run OCR extraction + catalogue matching."""
    service = _get_service(request)
    if service.db is not None:
        # This address only simulates a scan. Real photos go to /ocr/scan-image.
        raise HTTPException(status_code=410, detail="Scan the sales register photo with /ocr/scan-image.")
    return await service.scan_and_extract_report(body)


@router.get("", response_model=List[SalesReportOut])
async def list_sales_reports(
    request: Request,
    status: Optional[str] = Query(default=None, description="Filter by status: PENDING_REVIEW, POSTED, REJECTED"),
    store_id: Optional[str] = Query(default=None, description="Pharmacy store identifier"),
    shop_id: Optional[str] = Depends(require_chosen_shop),
    skip: int = Query(default=0, ge=0, description="Pagination skip"),
    limit: int = Query(default=100, ge=1, le=500, description="Pagination limit"),
):
    """List outward sales reports with optional status filtering and pagination."""
    service = _get_service(request)
    reports, _ = await service.list_reports(status=status, store_id=shop_id or store_id or "main_store", skip=skip, limit=limit)
    return reports


@router.get("/{report_id}", response_model=SalesReportOut)
async def get_sales_report(request: Request, report_id: str = Depends(own_report)):
    """Retrieve full details for a single sales report draft."""
    service = _get_service(request)
    return await service.get_report(report_id)


@router.put("/{report_id}/lines", response_model=SalesReportOut)
async def update_report_lines(
    body: SalesReportUpdateLinesRequest,
    request: Request,
    report_id: str = Depends(own_report),
):
    """Update line item matches or manual edits before confirming deduction."""
    service = _get_service(request)
    return await service.update_report_lines(report_id, body.lines)


@router.post("/{report_id}/confirm-and-post", response_model=ConfirmAndPostResponse)
async def confirm_and_post(
    request: Request,
    report_id: str = Depends(own_report),
    idempotency_key: Optional[str] = Header(None, alias="Idempotency-Key"),
):
    """Execute all-or-nothing stock validation and FEFO stock deduction atomically."""
    service = _get_service(request)
    return await service.confirm_and_post_report(report_id, idempotency_key=idempotency_key)


@router.get("/{report_id}/receipt", response_model=ConfirmAndPostResponse)
async def get_sales_receipt(request: Request, report_id: str = Depends(own_report)):
    """Retrieve receipt details for an already posted sales report."""
    service = _get_service(request)
    return await service.get_sales_receipt(report_id)


@router.post("/{report_id}/reject", response_model=SalesReportOut)
async def reject_sales_report(request: Request, report_id: str = Depends(own_report)):
    """Reject a sales report draft without affecting inventory stock."""
    service = _get_service(request)
    return await service.reject_report(report_id)


@router.delete("/{report_id}", response_model=SoftDeleteResponse)
async def soft_delete_sales_report(
    request: Request,
    report_id: str = Depends(own_report),
    deleted_by: str = Query(default="operator", description="Identifier of the deleting user"),
):
    """Perform logical deletion of a draft sales report. Hard deletion is forbidden."""
    service = _get_service(request)
    res = await service.soft_delete_report(report_id, deleted_by=deleted_by)
    return SoftDeleteResponse(
        report_id=res.get("id", report_id),
        is_deleted=res.get("is_deleted", True),
        modified_by=res.get("modified_by", deleted_by),
        modified_date=res.get("modified_date", ""),
        message="Sales report draft has been logically deleted.",
    )


@router.get("/{report_id}/audit-trail", response_model=List[AuditLogOut])
async def get_sales_report_audit_trail(request: Request, report_id: str = Depends(own_report)):
    """Retrieve complete audit history for this sales report lifecycle."""
    service = _get_service(request)
    audit_entries = await service.get_audit_trail(report_id)
    return [AuditLogOut(**entry) for entry in audit_entries]
