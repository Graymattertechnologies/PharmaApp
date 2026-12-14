"""Bulk stock import (the "Bulk stock" button on New bill).

Owner (or super admin for a named shop) only. The path is not one of the staff
counter areas, so staff accounts are refused by the shared auth check.
"""

from typing import Any

from fastapi import APIRouter, Depends, File, Query, UploadFile
from fastapi.responses import Response

from app.common.deps import get_db, require_roles
from app.common.store_scope import resolve_store_id
from app.core.errors import ApiError
from app.modules.stock_import import parsers, service, template
from app.modules.stock_import.schemas import ColumnMapIn, EditRowIn, EditRowsIn, SkipRowsIn

router = APIRouter(prefix="/stock-imports", tags=["Bulk stock import"])
owner_or_admin = require_roles("SHOP_OWNER", "SUPER_ADMIN")


@router.get("/template")
async def download_template(
    format: str = Query(default="xlsx", pattern="^(csv|xlsx)$"),
    user: dict[str, Any] = Depends(owner_or_admin),
) -> Response:
    if format == "csv":
        return Response(
            template.csv_bytes(),
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": 'attachment; filename="stock-import-template.csv"'},
        )
    return Response(
        template.xlsx_bytes(),
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": 'attachment; filename="stock-import-template.xlsx"'},
    )


@router.post("", status_code=201)
async def upload_file(
    file: UploadFile = File(...),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    data = await file.read(parsers.MAX_FILE_BYTES + 1)
    if len(data) > parsers.MAX_FILE_BYTES:
        raise ApiError(400, "FILE_TOO_LARGE", "The file is larger than 10 MB")
    job = await service.upload(db, store_id, str(user["sub"]), file.filename or "", data)
    return {"import": job}


@router.get("")
async def list_imports(
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return {"imports": await service.list_jobs(db, store_id)}


@router.get("/{import_id}")
async def get_import(
    import_id: str,
    status: str | None = Query(default=None),
    search: str | None = Query(default=None, max_length=80),
    page: int = Query(default=1, ge=1),
    pageSize: int = Query(default=50, ge=1, le=service.MAX_PAGE_SIZE),
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    job = await service.get_job(
        db, store_id, import_id, status=status, search=search, page=page, page_size=pageSize
    )
    return {"import": job}


@router.put("/{import_id}/columns")
async def set_columns(
    import_id: str,
    payload: ColumnMapIn,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    job = await service.set_columns(db, store_id, import_id, payload.columnMap)
    return {"import": job}


@router.patch("/{import_id}/rows/{row_no}")
async def edit_row(
    import_id: str,
    row_no: int,
    payload: EditRowIn,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    job = await service.edit_row(db, store_id, import_id, row_no, payload.values, payload.addToExisting)
    return {"import": job}


@router.post("/{import_id}/rows/skip")
async def skip_rows(
    import_id: str,
    payload: SkipRowsIn,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    job = await service.set_skipped(
        db, store_id, import_id, payload.rowNos, payload.skipped, status=payload.status
    )
    return {"import": job}


@router.patch("/{import_id}/rows")
async def edit_rows(
    import_id: str,
    payload: EditRowsIn,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    job = await service.edit_rows(db, store_id, import_id, payload.rowNos, payload.values)
    return {"import": job}


@router.post("/{import_id}/confirm")
async def confirm_import(
    import_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    job = await service.confirm(
        db, store_id, str(user["sub"]), import_id, actor_role=str(user.get("role") or "SHOP_OWNER")
    )
    return {"import": job}


@router.post("/{import_id}/cancel")
async def cancel_import(
    import_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(owner_or_admin),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return {"import": await service.cancel(db, store_id, import_id)}
