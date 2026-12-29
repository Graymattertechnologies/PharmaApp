"""API router for Module 12: Offline Sync, Integration & Reliability."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends, File, Form, Header, Query, Request, Response, UploadFile
from pydantic import BaseModel

from urllib.parse import quote

from app.common.shop_guard import require_chosen_shop, require_shop_access
from app.common.deps import get_current_user, get_db, require_roles
from app.common.store_scope import resolve_store_id
from app.core.errors import ApiError
from app.core.search import matches_search, sql_search
from app.db.postgres import get_pg_connection

from app.modules.offline_sync_reliability import service, ticket_store

router = APIRouter(tags=["Offline Sync, Integration & Reliability"])
_admin_only = require_roles("SUPER_ADMIN")

# Used only by unit tests, which run without a database or sign-in.
_TEST_STORE = "00000000-0000-4000-9000-000000000001"


class StoreCheckIn(BaseModel):
    storeId: str = _TEST_STORE


class SetLanguageIn(BaseModel):
    languageCode: str


class SaveTourProgressIn(BaseModel):
    tourVersion: str
    stepId: str
    status: str


# ---------------------------------------------------------------------------
# Integration Health
# ---------------------------------------------------------------------------


@router.get("/integrations/health")
async def integration_health(
    request: Request,
    _: None = Depends(require_shop_access),
) -> Any:
    return await service.get_integration_health(getattr(request.app.state, "pg_pool", None))


@router.post("/integrations/health/{key}/check")
async def integration_recheck(
    key: str,
    body: StoreCheckIn,
    request: Request,
    _: None = Depends(require_shop_access),
) -> Any:
    return await service.recheck_integration_health(getattr(request.app.state, "pg_pool", None), key)


# ---------------------------------------------------------------------------
# Languages & Translations
# ---------------------------------------------------------------------------


@router.get("/languages")
async def list_languages() -> Any:
    return service.list_languages()


@router.get("/translations/{language}")
async def get_translations(
    language: str,
    response: Response,
    if_none_match: str | None = Header(default=None, alias="if-none-match"),
) -> Any:
    body = service.get_translation_catalog(language)
    etag = f'"{language}@{body["catalogVersion"]}"'
    response.headers["ETag"] = etag
    response.headers["Cache-Control"] = "public, max-age=300"
    if if_none_match == etag:
        response.status_code = 304
        return Response(status_code=304, headers={"ETag": etag})
    return body


@router.get("/users/me/language")
async def my_language(
    user: dict[str, Any] = Depends(get_current_user),
) -> Any:
    return service.get_user_language(str(user.get("sub") or "anonymous"))


@router.patch("/users/me/language")
async def set_my_language(
    body: SetLanguageIn,
    user: dict[str, Any] = Depends(get_current_user),
) -> Any:
    return service.set_user_language(
        str(user.get("sub") or "anonymous"),
        body.languageCode,
    )


# ---------------------------------------------------------------------------
# Product Tour
# ---------------------------------------------------------------------------


@router.get("/product-tour/progress")
async def tour_progress(
    version: str = Query(default="latest"),
    user: dict[str, Any] = Depends(get_current_user),
) -> Any:
    return service.get_tour_progress(str(user.get("sub") or "anonymous"), version)


@router.post("/product-tour/progress")
async def save_tour_progress(
    body: SaveTourProgressIn,
    user: dict[str, Any] = Depends(get_current_user),
) -> Any:
    return service.save_tour_progress(
        str(user.get("sub") or "anonymous"),
        body.tourVersion,
        body.stepId,
        body.status,
    )


@router.get("/product-tour/{version}")
async def get_tour(version: str) -> Any:
    return service.get_tour_definition(version)


# ---------------------------------------------------------------------------
# Offline Sync (M12 extended endpoints)
# ---------------------------------------------------------------------------


@router.get("/sync/pull")
async def sync_pull_endpoint(
    shop_id: str | None = Depends(require_chosen_shop),
    deviceId: str | None = Query(default=None),
    cursor: str | None = Query(default=None),
    limit: int = Query(default=200),
) -> Any:
    return service.sync_pull_m12(shop_id or _TEST_STORE, cursor=cursor, limit=limit)


@router.post("/sync/operations/{operation_id}/cancel")
async def sync_operation_cancel(
    operation_id: str,
    payload: dict[str, Any],
    shop_id: str | None = Depends(require_chosen_shop),
) -> Any:
    store_id = shop_id or _TEST_STORE
    return service.cancel_sync_operation_m12(store_id, operation_id, payload)


# ---------------------------------------------------------------------------
# Support Tickets
# ---------------------------------------------------------------------------


# Every shop endpoint works out the shop from the signed-in user, so one shop can
# never read another's tickets. Errors are returned, never hidden: a ticket the
# app says was sent must really be saved.


async def _tickets_pool(db: Any) -> Any:
    pool = await get_pg_connection(db)
    await ticket_store.ensure_ticket_tables(pool)
    return pool


@router.post("/tickets")
async def create_ticket_endpoint(
    payload: dict[str, Any],
    response: Response,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, payload.get("storeId"))
    pool = await _tickets_pool(db)
    user_id = str(user["sub"])
    ticket_id, duplicate = await ticket_store.create(pool, store_id, user_id, payload)
    response.status_code = 200 if duplicate else 201
    return await ticket_store.shop_detail(pool, store_id, ticket_id, user_id)


@router.get("/tickets")
async def list_tickets_endpoint(
    storeId: str | None = Query(default=None),
    status: str | None = Query(default=None),
    category: str | None = Query(default=None),
    priority: str | None = Query(default=None),
    q: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    pool = await _tickets_pool(db)
    args: list[Any] = [store_id, status or None, category or None, priority or None]
    words = sql_search(q, ["t.subject", "t.ticket_number"], args)
    rows = await pool.fetch(
        f"""SELECT t.*, {ticket_store.UNREAD_SQL} AS unread FROM tickets t
            WHERE t.store_id = $1
              AND ($2::text IS NULL OR t.status = $2)
              AND ($3::text IS NULL OR t.category = $3)
              AND ($4::text IS NULL OR t.priority = $4)
              AND {words}
            ORDER BY t.updated_at DESC""",
        *args,
    )
    return {"tickets": [ticket_store.summary(r) for r in rows], "nextCursor": None}


@router.get("/tickets/unread-count")
async def unread_tickets_count(
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    """Tickets with a support reply the shop has not opened, for the Help badge."""
    store_id = await resolve_store_id(db, user, storeId)
    return {"count": await ticket_store.unread_count(await _tickets_pool(db), store_id)}


@router.post("/tickets/attachments")
async def upload_ticket_attachment(
    storeId: str | None = Form(default=None),
    file: UploadFile = File(...),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return await ticket_store.save_attachment(
        await _tickets_pool(db),
        store_id=store_id,
        file_name=file.filename or "attachment.bin",
        data=await file.read(ticket_store.MAX_ATTACHMENT_BYTES + 1),
    )


@router.get("/tickets/{ticket_id}")
async def get_ticket_endpoint(
    ticket_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    pool = await _tickets_pool(db)
    detail = await ticket_store.shop_detail(pool, store_id, ticket_id, str(user["sub"]))
    await ticket_store.mark_seen(pool, store_id, ticket_id)
    return detail


@router.get("/tickets/{ticket_id}/attachments/{attachment_id}")
async def download_ticket_attachment(
    ticket_id: str,
    attachment_id: str,
    storeId: str | None = Query(default=None),
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, storeId)
    return _file_response(
        await ticket_store.shop_attachment(await _tickets_pool(db), store_id, ticket_id, attachment_id)
    )


@router.post("/tickets/{ticket_id}/messages")
async def add_ticket_message_endpoint(
    ticket_id: str,
    payload: dict[str, Any],
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, payload.get("storeId"))
    pool = await _tickets_pool(db)
    user_id = str(user["sub"])
    await ticket_store.shop_reply(pool, store_id, ticket_id, user_id, payload)
    return await ticket_store.shop_detail(pool, store_id, ticket_id, user_id)


@router.patch("/tickets/{ticket_id}/status")
async def update_ticket_status_endpoint(
    ticket_id: str,
    payload: dict[str, Any],
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    store_id = await resolve_store_id(db, user, payload.get("storeId"))
    pool = await _tickets_pool(db)
    user_id = str(user["sub"])
    await ticket_store.shop_close(pool, store_id, ticket_id, user_id, payload)
    return await ticket_store.shop_detail(pool, store_id, ticket_id, user_id)


# ---------------------------------------------------------------------------
# Super Admin Support Console (/admin/tickets & /admin/agents)
# ---------------------------------------------------------------------------

_PRIORITY_RANK = {p: rank for rank, p in enumerate(ticket_store.PRIORITIES)}


def _needs_reply(row: Any) -> bool:
    return (row["status"] in ("OPEN", "IN_PROGRESS")) and (row.get("last_activity_by") or "USER") == "USER"


async def _load_shop_and_users(pool: Any) -> tuple[dict[str, dict[str, Any]], dict[str, dict[str, Any]]]:
    shops_rows = await pool.fetch("SELECT id::text AS id, shop_name, status FROM shops")
    shops_map = {r["id"]: {"id": r["id"], "name": r["shop_name"], "status": r["status"]} for r in shops_rows}
    users_rows = await pool.fetch("SELECT id::text AS id, full_name, role FROM users")
    users_map = {r["id"]: {"id": r["id"], "name": r["full_name"] or "User", "role": r["role"]} for r in users_rows}
    return shops_map, users_map


async def _admin_name(pool: Any, admin: dict[str, Any]) -> tuple[str, str]:
    admin_id = str(admin.get("sub") or "")
    name = await pool.fetchval("SELECT full_name FROM users WHERE id::text = $1", admin_id)
    return admin_id, name or "Super Admin"


def _shop_info(shops_map: dict[str, dict[str, Any]], store_id: str) -> dict[str, Any]:
    return shops_map.get(store_id) or {"id": store_id, "name": "Unknown shop", "status": None}


def _related_operation(row: Any) -> dict[str, Any] | None:
    """The offline change the shop reported, with what the server knows about it."""
    operation_id = row["related_operation_id"]
    if not operation_id:
        return None
    try:
        return {
            **service.get_sync_operation_m12(str(row["store_id"]), operation_id),
            "receivedByServer": True,
            "attempts": [],
        }
    except ApiError:
        return {
            "clientOperationId": operation_id,
            "module": row["related_module"],
            "receivedByServer": False,
            "attempts": [],
        }


def _file_response(att: Any) -> Response:
    return Response(
        content=att["data"],
        media_type=att["content_type"],
        headers={"Content-Disposition": f"attachment; filename*=UTF-8''{quote(att['file_name'])}"},
    )


async def _build_admin_ticket(pool: Any, ticket_id: str, viewer_id: str) -> dict[str, Any]:
    await ticket_store.ensure_ticket_tables(pool)
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    shops_map, users_map = await _load_shop_and_users(pool)
    store_id = str(row["store_id"])
    shop_info = _shop_info(shops_map, store_id)
    req_id = str(row["created_by_user_id"])
    req_info = users_map.get(req_id) or {"id": req_id, "name": "Shop Owner", "role": "SHOP_OWNER"}
    assignee_id = row.get("assigned_to_user_id")
    assignee = {"id": str(assignee_id), "name": (users_map.get(str(assignee_id)) or {}).get("name")} if assignee_id else None

    ev_rows = await pool.fetch(
        "SELECT * FROM ticket_events WHERE ticket_id = $1 ORDER BY created_at ASC",
        row["id"],
    )
    events = []
    for ev in ev_rows:
        ev_dict = dict(ev)
        author_role = ev_dict.get("author_role") or "USER"
        is_support = author_role in ("SUPPORT", "AGENT", "SUPER_ADMIN")
        author_uid = ev_dict.get("author_user_id")
        events.append({
            "id": str(ev_dict["id"]),
            "type": ev_dict["type"],
            "visibility": ev_dict.get("visibility") or "PUBLIC",
            "authorRole": "SUPPORT" if is_support else "USER",
            "byViewer": (str(author_uid) == str(viewer_id)) if author_uid else is_support,
            "authorName": ev_dict.get("author_name")
            or (users_map.get(str(author_uid)) or {}).get("name")
            or ("Support" if is_support else req_info["name"]),
            "body": ev_dict.get("body"),
            "fromStatus": ev_dict.get("from_status"),
            "toStatus": ev_dict.get("to_status"),
            "meta": ticket_store.event_meta(ev_dict.get("meta")),
            "attachmentIds": list(ev_dict.get("attachment_ids") or []),
            "createdAt": ev_dict["created_at"].isoformat() if ev_dict.get("created_at") else "",
        })

    return {
        "id": str(row["id"]),
        "ticketNumber": row["ticket_number"],
        "subject": row["subject"],
        "description": row["description"],
        "status": row["status"],
        "priority": row["priority"],
        "category": row["category"],
        "shop": shop_info,
        "requester": {"name": req_info["name"], "role": req_info["role"]},
        "assignee": assignee,
        "relatedOperation": _related_operation(row),
        "attachments": await ticket_store.attachments(pool, row["id"]),
        "events": events,
        "createdAt": row["created_at"].isoformat() if row["created_at"] else "",
        "updatedAt": row["updated_at"].isoformat() if row["updated_at"] else "",
        "resolvedAt": row["resolved_at"].isoformat() if row["resolved_at"] else None,
    }


def _matches_view(row: dict[str, Any], view: str, admin_id: str) -> bool:
    st = row["status"]
    if view == "needs_reply":
        return _needs_reply(row)
    if view == "unassigned":
        return st in ("OPEN", "IN_PROGRESS", "WAITING_FOR_USER") and not row.get("assigned_to_user_id")
    if view == "mine":
        return st in ("OPEN", "IN_PROGRESS", "WAITING_FOR_USER") and str(row.get("assigned_to_user_id") or "") == str(admin_id)
    if view == "open":
        return st in ("OPEN", "IN_PROGRESS")
    if view == "waiting_user":
        return st == "WAITING_FOR_USER"
    if view == "resolved":
        return st == "RESOLVED"
    if view == "closed":
        return st == "CLOSED"
    return True


@router.get("/admin/agents")
async def admin_list_agents(
    _admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    rows = await pool.fetch("SELECT id::text AS id, full_name FROM users WHERE role = 'SUPER_ADMIN' ORDER BY full_name ASC")
    return {"agents": [{"id": r["id"], "name": r["full_name"] or "Super Admin"} for r in rows]}


@router.get("/admin/tickets/stats")
async def admin_ticket_stats(
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    await ticket_store.ensure_ticket_tables(pool)
    rows = [dict(r) for r in await pool.fetch("SELECT * FROM tickets")]
    admin_id = str(admin.get("sub") or "")
    views = ("needs_reply", "unassigned", "mine", "open", "waiting_user", "resolved", "closed", "all")
    counts = {v: sum(1 for r in rows if _matches_view(r, v, admin_id)) for v in views}
    counts["critical_open"] = sum(
        1 for r in rows if r["priority"] == "CRITICAL" and r["status"] in ("OPEN", "IN_PROGRESS", "WAITING_FOR_USER")
    )
    return counts


@router.get("/admin/tickets")
async def admin_list_tickets(
    view: str = Query(default="needs_reply"),
    priority: str | None = Query(default=None),
    category: str | None = Query(default=None),
    q: str | None = Query(default=None),
    sort: str = Query(default="priority"),
    page: int = Query(default=1, ge=1),
    pageSize: int = Query(default=25, ge=1, le=100),
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    await ticket_store.ensure_ticket_tables(pool)
    shops_map, users_map = await _load_shop_and_users(pool)
    rows = [dict(r) for r in await pool.fetch("SELECT * FROM tickets")]
    admin_id = str(admin.get("sub") or "")

    filtered: list[dict[str, Any]] = []
    ql = (q or "").strip()
    for r in rows:
        if not _matches_view(r, view, admin_id):
            continue
        if priority and r["priority"] != priority:
            continue
        if category and r["category"] != category:
            continue
        store_id = str(r["store_id"])
        shop_info = _shop_info(shops_map, store_id)
        if ql:
            if not matches_search(ql, r["ticket_number"], r["subject"], shop_info.get("name")):
                continue
        filtered.append(r)

    if sort == "oldest":
        filtered.sort(key=lambda r: str(r.get("created_at") or ""))
    elif sort == "newest":
        filtered.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
    else:
        filtered.sort(key=lambda r: (_PRIORITY_RANK.get(r["priority"], 9), str(r.get("created_at") or "")))

    total = len(filtered)
    start = (page - 1) * pageSize
    paged = filtered[start : start + pageSize]

    out_rows = []
    for r in paged:
        store_id = str(r["store_id"])
        shop_info = _shop_info(shops_map, store_id)
        req_info = users_map.get(str(r["created_by_user_id"])) or {"name": "Shop Owner"}
        aid = r.get("assigned_to_user_id")
        assignee = {"id": str(aid), "name": (users_map.get(str(aid)) or {}).get("name")} if aid else None
        last_act = r.get("last_activity_at") or r.get("updated_at") or r.get("created_at")
        out_rows.append({
            "id": str(r["id"]),
            "ticketNumber": r["ticket_number"],
            "subject": r["subject"],
            "status": r["status"],
            "priority": r["priority"],
            "category": r["category"],
            "shop": {"id": shop_info["id"], "name": shop_info["name"]},
            "requesterName": req_info["name"],
            "assignee": assignee,
            "lastActivityAt": last_act.isoformat() if last_act else "",
            "needsReply": _needs_reply(r),
            "createdAt": r["created_at"].isoformat() if r.get("created_at") else "",
        })

    return {"tickets": out_rows, "page": page, "pageSize": pageSize, "total": total}


@router.get("/admin/tickets/{ticket_id}")
async def admin_get_ticket(
    ticket_id: str,
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    return await _build_admin_ticket(pool, ticket_id, str(admin.get("sub") or ""))


@router.post("/admin/tickets/{ticket_id}/messages")
async def admin_reply_ticket(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await _tickets_pool(db)
    admin_id, admin_name = await _admin_name(pool, admin)
    await ticket_store.support_reply(pool, ticket_id, admin_id, admin_name, payload)
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.patch("/admin/tickets/{ticket_id}/status")
async def admin_set_ticket_status(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await _tickets_pool(db)
    admin_id, admin_name = await _admin_name(pool, admin)
    await ticket_store.support_status(pool, ticket_id, admin_id, admin_name, payload)
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.patch("/admin/tickets/{ticket_id}/assignee")
async def admin_assign_ticket(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await _tickets_pool(db)
    admin_id, admin_name = await _admin_name(pool, admin)
    assignee_id = str(payload.get("assigneeUserId") or "") or None
    await ticket_store.support_assign(pool, ticket_id, admin_id, admin_name, assignee_id)
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.patch("/admin/tickets/{ticket_id}/priority")
async def admin_set_ticket_priority(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await _tickets_pool(db)
    admin_id, admin_name = await _admin_name(pool, admin)
    await ticket_store.support_priority(pool, ticket_id, admin_id, admin_name, str(payload.get("priority") or ""))
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.post("/admin/tickets/{ticket_id}/attachments", status_code=201)
async def admin_upload_ticket_attachment(
    ticket_id: str,
    file: UploadFile = File(...),
    _admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await _tickets_pool(db)
    row = await pool.fetchrow("SELECT id, store_id FROM tickets WHERE id::text = $1", ticket_id)
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    return await ticket_store.save_attachment(
        pool,
        ticket_id=row["id"],
        store_id=row["store_id"],
        file_name=file.filename or "attachment.bin",
        data=await file.read(ticket_store.MAX_ATTACHMENT_BYTES + 1),
    )


@router.get("/admin/tickets/{ticket_id}/attachments/{attachment_id}")
async def admin_download_ticket_attachment(
    ticket_id: str,
    attachment_id: str,
    _admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    att = await (await _tickets_pool(db)).fetchrow(
        "SELECT * FROM ticket_attachments WHERE id::text = $1 AND ticket_id::text = $2",
        attachment_id,
        ticket_id,
    )
    if not att:
        raise ApiError(404, "ATTACHMENT_NOT_FOUND", "Attachment not found.")
    return _file_response(att)
