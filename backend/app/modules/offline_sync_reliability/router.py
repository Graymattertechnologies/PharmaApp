"""API router for Module 12: Offline Sync, Integration & Reliability."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends, File, Form, Header, Query, Response, UploadFile
from pydantic import BaseModel

import io
import uuid, logging
from fastapi.responses import StreamingResponse
from app.common.deps import get_current_user, get_db, require_roles
from app.core.errors import ApiError
from app.db.postgres import get_pg_connection

logger = logging.getLogger("pharmacy.tickets")
from app.modules.offline_sync_reliability import service

router = APIRouter(tags=["Offline Sync, Integration & Reliability"])
_admin_only = require_roles("SUPER_ADMIN")
_SCHEMA_READY = False


async def _ensure_ticket_columns(pool: Any) -> None:
    global _SCHEMA_READY
    if _SCHEMA_READY:
        return
    await pool.execute("ALTER TABLE tickets ADD COLUMN IF NOT EXISTS assigned_to_user_id TEXT")
    await pool.execute("ALTER TABLE tickets ADD COLUMN IF NOT EXISTS last_activity_at TIMESTAMPTZ DEFAULT NOW()")
    await pool.execute("UPDATE tickets SET last_activity_at = COALESCE(last_activity_at, updated_at, created_at, NOW())")
    await pool.execute("ALTER TABLE ticket_events ADD COLUMN IF NOT EXISTS author_user_id TEXT")
    await pool.execute("ALTER TABLE ticket_events ADD COLUMN IF NOT EXISTS author_name TEXT")
    await pool.execute("ALTER TABLE ticket_events ADD COLUMN IF NOT EXISTS visibility TEXT DEFAULT 'PUBLIC'")
    await pool.execute("ALTER TABLE ticket_events ADD COLUMN IF NOT EXISTS meta JSONB")
    _SCHEMA_READY = True


class StoreCheckIn(BaseModel):
    storeId: str = "00000000-0000-4000-9000-000000000001"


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
    storeId: str = Query(default="00000000-0000-4000-9000-000000000001"),
) -> Any:
    return await service.get_integration_health(storeId)


@router.post("/integrations/health/{key}/check")
async def integration_recheck(
    key: str,
    body: StoreCheckIn,
) -> Any:
    return await service.recheck_integration_health(body.storeId, key)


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


@router.get("/sync/status")
async def sync_status_endpoint(
    storeId: str = Query(default="00000000-0000-4000-9000-000000000001"),
    deviceId: str | None = Query(default=None),
) -> Any:
    return service.sync_status_m12(storeId, deviceId)


@router.get("/sync/pull")
async def sync_pull_endpoint(
    storeId: str = Query(default="00000000-0000-4000-9000-000000000001"),
    deviceId: str | None = Query(default=None),
    cursor: str | None = Query(default=None),
    limit: int = Query(default=200),
) -> Any:
    return service.sync_pull_m12(storeId, cursor=cursor, limit=limit)


@router.get("/sync/operations/{operation_id}")
async def sync_operation_detail(
    operation_id: str,
    storeId: str = Query(default="00000000-0000-4000-9000-000000000001"),
) -> Any:
    return service.get_sync_operation_m12(storeId, operation_id)


@router.post("/sync/operations/{operation_id}/retry")
async def sync_operation_retry(
    operation_id: str,
    payload: dict[str, Any],
) -> Any:
    store_id = str(payload.get("storeId") or "00000000-0000-4000-9000-000000000001")
    op = service.get_sync_operation_m12(store_id, operation_id)
    return {
        "clientOperationId": operation_id,
        "status": op.get("status", "SYNCED"),
        "serverResourceId": op.get("serverResourceId"),
        "version": 1,
    }


@router.post("/sync/operations/{operation_id}/cancel")
async def sync_operation_cancel(
    operation_id: str,
    payload: dict[str, Any],
) -> Any:
    store_id = str(payload.get("storeId") or "00000000-0000-4000-9000-000000000001")
    return service.cancel_sync_operation_m12(store_id, operation_id, payload)


# ---------------------------------------------------------------------------
# Support Tickets
# ---------------------------------------------------------------------------


@router.post("/tickets")
async def create_ticket_endpoint(
    payload: dict[str, Any],
    response: Response,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    ticket, duplicate = service.create_ticket(
        str(user.get("sub") or "anonymous"),
        payload,
    )
    response.status_code = 200 if duplicate else 201

    # Persist to PostgreSQL database
    try:
        pool = await get_pg_connection(db)
        await pool.execute(
            """INSERT INTO tickets (
                id, ticket_number, store_id, created_by_user_id, client_request_id,
                subject, description, category, priority, status, created_at, updated_at
            ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, NOW(), NOW())
            ON CONFLICT (id) DO UPDATE SET updated_at = NOW()""",
            uuid.UUID(ticket["id"]),
            ticket["ticketNumber"],
            str(ticket["storeId"]),
            str(ticket["createdByUserId"]),
            str(ticket["clientRequestId"]),
            ticket["subject"],
            ticket["description"],
            ticket["category"],
            ticket["priority"],
            ticket["status"],
        )
        if not duplicate and ticket.get("events"):
            ev = ticket["events"][0]
            await pool.execute(
                """INSERT INTO ticket_events
                   (id, ticket_id, store_id, type, author_role, by_viewer, body, from_status, to_status, attachment_ids, created_at)
                   VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, NOW())
                   ON CONFLICT (id) DO NOTHING""",
                uuid.UUID(ev["id"]),
                uuid.UUID(ticket["id"]),
                str(ticket["storeId"]),
                ev["type"],
                ev["authorRole"],
                bool(ev.get("byViewer", True)),
                ev.get("body"),
                ev.get("fromStatus"),
                ev.get("toStatus"),
                list(ev.get("attachmentIds") or []),
            )
    except Exception as e:
        logger.warning(f"Could not persist ticket to PostgreSQL: {e}")

    return ticket


@router.get("/tickets")
async def list_tickets_endpoint(
    storeId: str = Query(default="00000000-0000-4000-9000-000000000001"),
    status: str | None = Query(default=None),
    category: str | None = Query(default=None),
    priority: str | None = Query(default=None),
    q: str | None = Query(default=None),
    db: Any = Depends(get_db),
) -> Any:
    # First try reading from PostgreSQL
    try:
        pool = await get_pg_connection(db)
        t_query = "SELECT * FROM tickets WHERE 1=1"
        t_args: list[Any] = []
        if storeId and storeId not in ("*", "all"):
            t_args.append(storeId)
            t_query += " AND (store_id = $1 OR store_id = '00000000-0000-4000-9000-000000000001')"
        if status:
            t_args.append(status)
            t_query += " AND status = $" + str(len(t_args))
        if category:
            t_args.append(category)
            t_query += " AND category = $" + str(len(t_args))
        if priority:
            t_args.append(priority)
            t_query += " AND priority = $" + str(len(t_args))
        if q:
            ql = f"%{q.lower()}%"
            t_args.append(ql)
            t_query += " AND (LOWER(subject) LIKE $" + str(len(t_args)) + " OR LOWER(ticket_number) LIKE $" + str(len(t_args)) + ")"
        t_query += " ORDER BY updated_at DESC"
        rows = await pool.fetch(t_query, *t_args)
        if rows:
            items = []
            for r in rows:
                items.append({
                    "id": str(r["id"]),
                    "ticketNumber": r["ticket_number"],
                    "storeId": str(r["store_id"]),
                    "createdByUserId": str(r["created_by_user_id"]),
                    "clientRequestId": str(r["client_request_id"]),
                    "subject": r["subject"],
                    "description": r["description"],
                    "category": r["category"],
                    "priority": r["priority"],
                    "status": r["status"],
                    "createdAt": r["created_at"].isoformat() if r["created_at"] else "",
                    "updatedAt": r["updated_at"].isoformat() if r["updated_at"] else "",
                    "needsReply": False,
                })
            return {"tickets": items, "nextCursor": None}
    except Exception as e:
        logger.warning(f"Could not read tickets from database: {e}")

    return service.list_tickets(
        store_id=storeId,
        status=status,
        category=category,
        priority=priority,
        q=q,
    )


@router.post("/tickets/attachments")
async def upload_ticket_attachment(
    storeId: str = Form(default="00000000-0000-4000-9000-000000000001"),
    file: UploadFile = File(...),
) -> Any:
    data = await file.read()
    return service.store_attachment(
        store_id=storeId,
        file_name=file.filename or "attachment.bin",
        content_type=file.content_type or "application/octet-stream",
        data=data,
    )


async def _fetch_ticket_detail(pool: Any, ticket_id: str) -> dict[str, Any] | None:
    row = await pool.fetchrow(
        "SELECT * FROM tickets WHERE id::text = $1",
        str(ticket_id),
    )
    if not row:
        return None
    ev_rows = await pool.fetch(
        "SELECT * FROM ticket_events WHERE ticket_id = $1 ORDER BY created_at ASC",
        row["id"],
    )
    events = [
        {
            "id": str(ev["id"]),
            "type": ev["type"],
            "authorRole": ev["author_role"],
            "byViewer": bool(ev["by_viewer"]),
            "body": ev["body"],
            "fromStatus": ev["from_status"],
            "toStatus": ev["to_status"],
            "attachmentIds": list(ev["attachment_ids"] or []),
            "createdAt": ev["created_at"].isoformat() if ev["created_at"] else "",
        }
        for ev in ev_rows
    ]
    status_val = row["status"]
    return {
        "id": str(row["id"]),
        "ticketNumber": row["ticket_number"],
        "storeId": str(row["store_id"]),
        "createdByUserId": str(row["created_by_user_id"]),
        "clientRequestId": str(row["client_request_id"]),
        "subject": row["subject"],
        "description": row["description"],
        "category": row["category"],
        "priority": row["priority"],
        "status": status_val,
        "relatedOperationId": row["related_operation_id"],
        "relatedModule": row["related_module"],
        "lastActivityBy": row["last_activity_by"],
        "createdAt": row["created_at"].isoformat() if row["created_at"] else "",
        "updatedAt": row["updated_at"].isoformat() if row["updated_at"] else "",
        "resolvedAt": row["resolved_at"].isoformat() if row["resolved_at"] else None,
        "closedAt": row["closed_at"].isoformat() if row["closed_at"] else None,
        "canReply": status_val != "CLOSED",
        "canClose": status_val != "CLOSED",
        "attachments": [],
        "events": events,
    }


@router.get("/tickets/{ticket_id}")
async def get_ticket_endpoint(
    ticket_id: str,
    storeId: str = Query(default="00000000-0000-4000-9000-000000000001"),
    db: Any = Depends(get_db),
) -> Any:
    try:
        pool = await get_pg_connection(db)
        detail = await _fetch_ticket_detail(pool, ticket_id)
        if detail is not None:
            return detail
    except Exception as e:
        logger.warning(f"Could not read ticket detail from database: {e}")
    return service.get_ticket(storeId, ticket_id)


@router.post("/tickets/{ticket_id}/messages")
async def add_ticket_message_endpoint(
    ticket_id: str,
    payload: dict[str, Any],
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    try:
        pool = await get_pg_connection(db)
        row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
        if row:
            if row["status"] == "CLOSED":
                from app.core.errors import ApiError
                raise ApiError(409, "TICKET_CLOSED", "This ticket is closed.")
            new_status = "IN_PROGRESS" if row["status"] == "WAITING_FOR_USER" else row["status"]
            await pool.execute(
                """INSERT INTO ticket_events
                   (id, ticket_id, store_id, type, author_role, by_viewer, body, attachment_ids, created_at)
                   VALUES ($1, $2, $3, 'MESSAGE', 'USER', TRUE, $4, $5, NOW())""",
                uuid.uuid4(),
                row["id"],
                str(row["store_id"]),
                str(payload.get("body") or ""),
                list(payload.get("attachmentIds") or []),
            )
            await pool.execute(
                """UPDATE tickets
                   SET status = $1, last_activity_by = 'USER', updated_at = NOW()
                   WHERE id = $2""",
                new_status,
                row["id"],
            )
            detail = await _fetch_ticket_detail(pool, ticket_id)
            if detail is not None:
                return detail
    except Exception as e:
        if type(e).__name__ == "ApiError":
            raise
        logger.warning(f"Could not add ticket message in database: {e}")

    return service.add_ticket_message(
        str(user.get("sub") or "anonymous"),
        ticket_id,
        payload,
    )


@router.patch("/tickets/{ticket_id}/status")
async def update_ticket_status_endpoint(
    ticket_id: str,
    payload: dict[str, Any],
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    try:
        pool = await get_pg_connection(db)
        row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
        if row:
            new_status = str(payload.get("status") or "CLOSED")
            old_status = row["status"]
            await pool.execute(
                """UPDATE tickets
                   SET status = $1,
                       updated_at = NOW(),
                       closed_at = CASE WHEN $1 = 'CLOSED' THEN NOW() ELSE closed_at END,
                       resolved_at = CASE WHEN $1 = 'RESOLVED' THEN NOW() ELSE resolved_at END
                   WHERE id = $2""",
                new_status,
                row["id"],
            )
            await pool.execute(
                """INSERT INTO ticket_events
                   (id, ticket_id, store_id, type, author_role, by_viewer, body, from_status, to_status, created_at)
                   VALUES ($1, $2, $3, 'STATUS_CHANGE', 'USER', TRUE, $4, $5, $6, NOW())""",
                uuid.uuid4(),
                row["id"],
                str(row["store_id"]),
                payload.get("note"),
                old_status,
                new_status,
            )
            detail = await _fetch_ticket_detail(pool, ticket_id)
            if detail is not None:
                return detail
    except Exception as e:
        logger.warning(f"Could not update ticket status in database: {e}")

    return service.update_ticket_status(
        str(user.get("sub") or "anonymous"),
        ticket_id,
        payload,
    )


# ---------------------------------------------------------------------------
# Super Admin Support Console (/admin/tickets & /admin/agents)
# ---------------------------------------------------------------------------

_PRIORITY_RANK = {"CRITICAL": 0, "HIGH": 1, "NORMAL": 2, "LOW": 3}


def _needs_reply(row: Any) -> bool:
    return (row["status"] in ("OPEN", "IN_PROGRESS")) and (row.get("last_activity_by") or "USER") == "USER"


async def _load_shop_and_users(pool: Any) -> tuple[dict[str, dict[str, Any]], dict[str, dict[str, Any]]]:
    shops_rows = await pool.fetch("SELECT id::text AS id, shop_name, status FROM shops")
    shops_map = {r["id"]: {"id": r["id"], "name": r["shop_name"], "status": r["status"]} for r in shops_rows}
    users_rows = await pool.fetch("SELECT id::text AS id, full_name, role FROM users")
    users_map = {r["id"]: {"id": r["id"], "name": r["full_name"] or "User", "role": r["role"]} for r in users_rows}
    return shops_map, users_map


async def _build_admin_ticket(pool: Any, ticket_id: str, viewer_id: str) -> dict[str, Any]:
    await _ensure_ticket_columns(pool)
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    shops_map, users_map = await _load_shop_and_users(pool)
    store_id = str(row["store_id"])
    shop_info = shops_map.get(store_id) or {"id": store_id, "name": "Demo Pharmacy", "status": "ACTIVE"}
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
            "authorName": ev_dict.get("author_name") or (req_info["name"] if not is_support else "Support"),
            "body": ev_dict.get("body"),
            "fromStatus": ev_dict.get("from_status"),
            "toStatus": ev_dict.get("to_status"),
            "meta": ev_dict.get("meta"),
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
        "relatedOperation": None,
        "attachments": [],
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
    await _ensure_ticket_columns(pool)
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
    await _ensure_ticket_columns(pool)
    shops_map, users_map = await _load_shop_and_users(pool)
    rows = [dict(r) for r in await pool.fetch("SELECT * FROM tickets")]
    admin_id = str(admin.get("sub") or "")

    filtered: list[dict[str, Any]] = []
    ql = (q or "").strip().lower()
    for r in rows:
        if not _matches_view(r, view, admin_id):
            continue
        if priority and r["priority"] != priority:
            continue
        if category and r["category"] != category:
            continue
        store_id = str(r["store_id"])
        shop_info = shops_map.get(store_id) or {"id": store_id, "name": "Demo Pharmacy", "status": "ACTIVE"}
        if ql:
            hay = f"{r['ticket_number']} {r['subject']} {shop_info.get('name', '')}".lower()
            if ql not in hay:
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
        shop_info = shops_map.get(store_id) or {"id": store_id, "name": "Demo Pharmacy", "status": "ACTIVE"}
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
    pool = await get_pg_connection(db)
    await _ensure_ticket_columns(pool)
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    if row["status"] == "CLOSED":
        raise ApiError(409, "TICKET_CLOSED", "This ticket is closed.")

    internal = bool(payload.get("internal", False))
    body = str(payload.get("body") or "").strip()
    admin_id = str(admin.get("sub") or "")
    _, users_map = await _load_shop_and_users(pool)
    admin_name = (users_map.get(admin_id) or {}).get("name") or "Super Admin"
    ev_type = "NOTE" if internal else "MESSAGE"
    vis = "INTERNAL" if internal else "PUBLIC"
    await pool.execute(
        """INSERT INTO ticket_events
           (id, ticket_id, store_id, type, author_role, author_user_id, author_name, visibility, by_viewer, body, attachment_ids, created_at)
           VALUES ($1, $2, $3, $4, 'SUPPORT', $5, $6, $7, TRUE, $8, $9, NOW())""",
        uuid.uuid4(),
        row["id"],
        str(row["store_id"]),
        ev_type,
        admin_id,
        admin_name,
        vis,
        body,
        list(payload.get("attachmentIds") or []),
    )
    if not internal:
        await pool.execute(
            """UPDATE tickets
               SET last_activity_by = 'SUPPORT', last_activity_at = NOW(), updated_at = NOW()
               WHERE id = $1""",
            row["id"],
        )
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.patch("/admin/tickets/{ticket_id}/status")
async def admin_set_ticket_status(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    await _ensure_ticket_columns(pool)
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    new_status = str(payload.get("status") or row["status"])
    old_status = row["status"]
    note = str(payload.get("note") or "").strip() or None
    admin_id = str(admin.get("sub") or "")
    _, users_map = await _load_shop_and_users(pool)
    admin_name = (users_map.get(admin_id) or {}).get("name") or "Super Admin"

    await pool.execute(
        """UPDATE tickets
           SET status = $1,
               resolution_note = COALESCE($2, resolution_note),
               last_activity_by = 'SUPPORT',
               last_activity_at = NOW(),
               updated_at = NOW(),
               resolved_at = CASE WHEN $1 = 'RESOLVED' THEN NOW() ELSE resolved_at END,
               closed_at = CASE WHEN $1 = 'CLOSED' THEN NOW() ELSE closed_at END
           WHERE id = $3""",
        new_status,
        note,
        row["id"],
    )
    await pool.execute(
        """INSERT INTO ticket_events
           (id, ticket_id, store_id, type, author_role, author_user_id, author_name, visibility, by_viewer, body, from_status, to_status, created_at)
           VALUES ($1, $2, $3, 'STATUS_CHANGE', 'SUPPORT', $4, $5, 'PUBLIC', TRUE, $6, $7, $8, NOW())""",
        uuid.uuid4(),
        row["id"],
        str(row["store_id"]),
        admin_id,
        admin_name,
        note,
        old_status,
        new_status,
    )
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.patch("/admin/tickets/{ticket_id}/assignee")
async def admin_assign_ticket(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    await _ensure_ticket_columns(pool)
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    assignee_id = payload.get("assigneeUserId")
    admin_id = str(admin.get("sub") or "")
    _, users_map = await _load_shop_and_users(pool)
    admin_name = (users_map.get(admin_id) or {}).get("name") or "Super Admin"
    assignee_name = (users_map.get(str(assignee_id)) or {}).get("name") if assignee_id else None

    await pool.execute(
        "UPDATE tickets SET assigned_to_user_id = $1, updated_at = NOW() WHERE id = $2",
        str(assignee_id) if assignee_id else None,
        row["id"],
    )
    await pool.execute(
        """INSERT INTO ticket_events
           (id, ticket_id, store_id, type, author_role, author_user_id, author_name, visibility, by_viewer, body, created_at)
           VALUES ($1, $2, $3, 'ASSIGNMENT', 'SUPPORT', $4, $5, 'PUBLIC', TRUE, $6, NOW())""",
        uuid.uuid4(),
        row["id"],
        str(row["store_id"]),
        admin_id,
        admin_name,
        f"Assigned to {assignee_name}" if assignee_name else "Unassigned",
    )
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.patch("/admin/tickets/{ticket_id}/priority")
async def admin_set_ticket_priority(
    ticket_id: str,
    payload: dict[str, Any],
    admin: dict[str, Any] = Depends(_admin_only),
    db: Any = Depends(get_db),
) -> Any:
    pool = await get_pg_connection(db)
    await _ensure_ticket_columns(pool)
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id::text = $1", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    new_priority = str(payload.get("priority") or row["priority"])
    admin_id = str(admin.get("sub") or "")
    _, users_map = await _load_shop_and_users(pool)
    admin_name = (users_map.get(admin_id) or {}).get("name") or "Super Admin"

    await pool.execute(
        "UPDATE tickets SET priority = $1, updated_at = NOW() WHERE id = $2",
        new_priority,
        row["id"],
    )
    await pool.execute(
        """INSERT INTO ticket_events
           (id, ticket_id, store_id, type, author_role, author_user_id, author_name, visibility, by_viewer, body, created_at)
           VALUES ($1, $2, $3, 'PRIORITY_CHANGE', 'SUPPORT', $4, $5, 'PUBLIC', TRUE, $6, NOW())""",
        uuid.uuid4(),
        row["id"],
        str(row["store_id"]),
        admin_id,
        admin_name,
        f"Priority set to {new_priority}",
    )
    return await _build_admin_ticket(pool, ticket_id, admin_id)


@router.post("/admin/tickets/{ticket_id}/attachments", status_code=201)
async def admin_upload_ticket_attachment(
    ticket_id: str,
    file: UploadFile = File(...),
    _admin: dict[str, Any] = Depends(_admin_only),
) -> Any:
    data = await file.read()
    return service.store_attachment(
        store_id=ticket_id,
        file_name=file.filename or "attachment.bin",
        content_type=file.content_type or "application/octet-stream",
        data=data,
    )


@router.get("/admin/tickets/{ticket_id}/attachments/{attachment_id}")
async def admin_download_ticket_attachment(
    ticket_id: str,
    attachment_id: str,
    _admin: dict[str, Any] = Depends(_admin_only),
) -> Any:
    att = service._ATTACHMENTS.get(attachment_id)
    if not att:
        raise ApiError(404, "ATTACHMENT_NOT_FOUND", "Attachment not found.")
    return StreamingResponse(
        io.BytesIO(att.get("bytes") or b""),
        media_type=att.get("contentType") or "application/octet-stream",
        headers={"Content-Disposition": f'attachment; filename="{att.get("fileName", "file")}"'},
    )
