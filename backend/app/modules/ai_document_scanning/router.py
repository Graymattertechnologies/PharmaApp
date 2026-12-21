from typing import Literal

from typing import Any

from fastapi import APIRouter, File, Query, Request, UploadFile
from fastapi.security import HTTPAuthorizationCredentials

from app.common.deps import bearer_scheme, get_current_user
from app.core.errors import ApiError

from app.core.config import get_settings
from app.modules.ai_document_scanning.schemas import DocumentScanListResponse, DocumentScanResponse
from app.modules.ai_document_scanning.service import GeminiDocumentService

router = APIRouter(prefix="/ocr", tags=["AI Document OCR"])


def _service(request: Request) -> GeminiDocumentService:
    return GeminiDocumentService(get_settings(), getattr(request.app.state, "db", None))


async def _store_of(request: Request) -> str | None:
    """The signed-in shop, when the app sends its token (used to match stock)."""
    try:
        credentials: HTTPAuthorizationCredentials | None = await bearer_scheme(request)
        user: dict[str, Any] = await get_current_user(request, credentials)
    except (ApiError, Exception):
        return None
    return str(user.get("storeId") or "") or None


@router.post("/scan-image", response_model=DocumentScanResponse, status_code=201)
async def scan_image(
    request: Request,
    file: UploadFile = File(...),
    document_type: Literal["invoice", "sales_report"] = Query("invoice"),
):
    """Read a photo or PDF, list the medicines on it and save a review draft.

    Uses the same OCR and table readers as supplier-bill scanning.
    """
    return await _service(request).scan_image(file, document_type, store_id=await _store_of(request))


@router.get("/scans", response_model=DocumentScanListResponse)
async def list_scans(request: Request, limit: int = Query(50, ge=1, le=200)):
    items = await _service(request).list_scans(limit, store_id=await _store_of(request))
    return {"items": items, "count": len(items)}
