"""Support ticket tables and reads, shared by the shop and Super Admin screens.

The tables are in schema.sql for new databases and are also created here on
first use, so a database set up before they existed gets them too.
"""

from __future__ import annotations

import asyncio
import json
import logging
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

from app.core.errors import ApiError
from app.modules.notifications import service as notifications

logger = logging.getLogger("pharmacy.tickets")

MAX_ATTACHMENT_BYTES = 10 * 1024 * 1024
_FILE_TYPES = {"pdf": "application/pdf", "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png"}

PRIORITIES = ("CRITICAL", "HIGH", "NORMAL", "LOW")
CATEGORIES = ("BUG", "FEATURE_REQUEST", "ACCOUNT", "SYNC", "DATA_CONFLICT", "OTHER")

# Support moves a ticket along; a shop may only close its own. Closed is final.
_SUPPORT_MOVES = {
    "OPEN": ("IN_PROGRESS", "WAITING_FOR_USER", "RESOLVED", "CLOSED"),
    "IN_PROGRESS": ("WAITING_FOR_USER", "RESOLVED", "CLOSED"),
    "WAITING_FOR_USER": ("IN_PROGRESS", "RESOLVED", "CLOSED"),
    "RESOLVED": ("IN_PROGRESS", "CLOSED"),
    "CLOSED": (),
}
_STATUS_WORDS = {
    "OPEN": "open",
    "IN_PROGRESS": "in progress",
    "WAITING_FOR_USER": "waiting for your reply",
    "RESOLVED": "resolved",
    "CLOSED": "closed",
}
# A shop's reply reopens a resolved ticket for this long.
REOPEN_WINDOW = timedelta(days=14)

# Keep in step with the "Support tickets" section of schema.sql.
_STATEMENTS = (
    "CREATE SEQUENCE IF NOT EXISTS ticket_number_seq START 1001",
    """
    CREATE TABLE IF NOT EXISTS tickets (
        id UUID PRIMARY KEY,
        ticket_number TEXT NOT NULL UNIQUE,
        store_id TEXT NOT NULL,
        created_by_user_id TEXT NOT NULL,
        client_request_id TEXT NOT NULL,
        subject TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'OTHER',
        priority TEXT NOT NULL DEFAULT 'NORMAL',
        status TEXT NOT NULL DEFAULT 'OPEN',
        related_operation_id TEXT,
        related_module TEXT,
        resolution_note TEXT,
        assigned_to_user_id TEXT,
        last_activity_by TEXT NOT NULL DEFAULT 'USER',
        last_activity_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        resolved_at TIMESTAMPTZ,
        closed_at TIMESTAMPTZ,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        CONSTRAINT uq_ticket_client_request UNIQUE (store_id, created_by_user_id, client_request_id)
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_tickets_store_updated ON tickets (store_id, updated_at DESC)",
    # When the shop last opened the ticket, for its "new reply" badges.
    "ALTER TABLE tickets ADD COLUMN IF NOT EXISTS shop_seen_at TIMESTAMPTZ",
    """
    CREATE TABLE IF NOT EXISTS ticket_events (
        id UUID PRIMARY KEY,
        ticket_id UUID NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
        store_id TEXT NOT NULL,
        type TEXT NOT NULL,
        visibility TEXT NOT NULL DEFAULT 'PUBLIC',
        author_role TEXT NOT NULL DEFAULT 'USER',
        author_user_id TEXT,
        author_name TEXT,
        by_viewer BOOLEAN NOT NULL DEFAULT TRUE,
        body TEXT,
        from_status TEXT,
        to_status TEXT,
        attachment_ids TEXT[] NOT NULL DEFAULT '{}',
        meta JSONB,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
    "CREATE INDEX IF NOT EXISTS idx_ticket_events_ticket ON ticket_events (ticket_id, created_at)",
    """
    CREATE TABLE IF NOT EXISTS ticket_attachments (
        id UUID PRIMARY KEY,
        ticket_id UUID REFERENCES tickets(id) ON DELETE CASCADE,
        store_id TEXT,
        file_name TEXT NOT NULL,
        content_type TEXT NOT NULL,
        size INTEGER NOT NULL,
        data BYTEA NOT NULL,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
)

_ready = False
_lock = asyncio.Lock()


async def ensure_ticket_tables(pool: Any) -> None:
    global _ready
    if _ready:
        return
    async with _lock:
        if _ready:
            return
        async with pool.acquire() as conn:
            for statement in _STATEMENTS:
                await conn.execute(statement)
        _ready = True


def _iso(value: Any) -> str | None:
    return value.isoformat() if value else None


# Support's messages and status changes the shop has not opened yet. Used in
# SELECTs over "tickets t".
UNREAD_SQL = """EXISTS (
    SELECT 1 FROM ticket_events e
     WHERE e.ticket_id = t.id AND e.visibility = 'PUBLIC' AND e.author_role = 'SUPPORT'
       AND e.type IN ('MESSAGE', 'STATUS_CHANGE')
       AND e.created_at > COALESCE(t.shop_seen_at, '-infinity'::timestamptz)
)"""


def summary(row: Any) -> dict[str, Any]:
    """A ticket as the shop's ticket list shows it."""
    return {
        "id": str(row["id"]),
        "ticketNumber": row["ticket_number"],
        "storeId": row["store_id"],
        "createdByUserId": row["created_by_user_id"],
        "clientRequestId": row["client_request_id"],
        "subject": row["subject"],
        "description": row["description"],
        "category": row["category"],
        "priority": row["priority"],
        "status": row["status"],
        "relatedOperationId": row["related_operation_id"],
        "relatedModule": row["related_module"],
        "lastActivityBy": row["last_activity_by"],
        "createdAt": _iso(row["created_at"]),
        "updatedAt": _iso(row["updated_at"]),
        "needsReply": row["status"] == "WAITING_FOR_USER",
        "unread": bool(row["unread"]) if "unread" in row.keys() else False,
    }


async def mark_seen(pool: Any, store_id: str, ticket_id: str) -> None:
    """The shop opened the ticket: its support replies are no longer new."""
    await pool.execute(
        "UPDATE tickets SET shop_seen_at = clock_timestamp() WHERE id::text = $1 AND store_id = $2",
        str(ticket_id),
        store_id,
    )


async def unread_count(pool: Any, store_id: str) -> int:
    """How many of the shop's tickets have a support reply it has not opened."""
    return int(
        await pool.fetchval(
            f"SELECT COUNT(*) FROM tickets t WHERE t.store_id = $1 AND {UNREAD_SQL}", store_id
        )
        or 0
    )


async def shop_ticket(pool: Any, store_id: str, ticket_id: str) -> Any:
    """The ticket row, only when it belongs to this shop."""
    row = await pool.fetchrow(
        "SELECT * FROM tickets WHERE id::text = $1 AND store_id = $2", str(ticket_id), store_id
    )
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    return row


def shop_can_reply(row: Any) -> bool:
    if row["status"] == "RESOLVED":
        resolved = row["resolved_at"]
        return bool(resolved) and datetime.now(timezone.utc) - resolved <= REOPEN_WINDOW
    return row["status"] != "CLOSED"


async def shop_detail(pool: Any, store_id: str, ticket_id: str, viewer_id: str) -> dict[str, Any]:
    """A ticket as its shop sees it: support's internal notes are left out."""
    row = await shop_ticket(pool, store_id, ticket_id)
    events = await pool.fetch(
        """SELECT * FROM ticket_events
            WHERE ticket_id = $1 AND visibility = 'PUBLIC'
              AND type IN ('CREATED', 'MESSAGE', 'STATUS_CHANGE')
            ORDER BY created_at""",
        row["id"],
    )
    visible = {str(a) for ev in events for a in (ev["attachment_ids"] or [])}
    return {
        **summary(row),
        "resolvedAt": _iso(row["resolved_at"]),
        "closedAt": _iso(row["closed_at"]),
        "canReply": shop_can_reply(row),
        "canClose": row["status"] != "CLOSED",
        "attachments": [a for a in await attachments(pool, row["id"]) if a["id"] in visible],
        "events": [
            {
                "id": str(ev["id"]),
                "type": ev["type"],
                "authorRole": ev["author_role"],
                "byViewer": ev["author_role"] == "USER" and str(ev["author_user_id"]) == viewer_id,
                # The support person's name, so the shop knows who is helping.
                "authorName": ev["author_name"] if ev["author_role"] == "SUPPORT" else None,
                "body": ev["body"],
                "fromStatus": ev["from_status"],
                "toStatus": ev["to_status"],
                "attachmentIds": list(ev["attachment_ids"] or []),
                "createdAt": _iso(ev["created_at"]),
            }
            for ev in events
        ],
    }


async def shop_attachment(pool: Any, store_id: str, ticket_id: str, attachment_id: str) -> Any:
    """A file the shop may open: on its own ticket, and not from an internal note."""
    row = await shop_ticket(pool, store_id, ticket_id)
    found = await pool.fetchrow(
        """SELECT a.* FROM ticket_attachments a
            WHERE a.id::text = $1 AND a.ticket_id = $2
              AND EXISTS (SELECT 1 FROM ticket_events e
                           WHERE e.ticket_id = a.ticket_id AND e.visibility = 'PUBLIC'
                             AND $1 = ANY(e.attachment_ids))""",
        attachment_id,
        row["id"],
    )
    if not found:
        raise ApiError(404, "ATTACHMENT_NOT_FOUND", "Attachment not found.")
    return found


def event_meta(value: Any) -> Any:
    return json.loads(value) if isinstance(value, str) else value


async def lock_ticket(conn: Any, ticket_id: Any) -> Any:
    """The ticket row, held until the transaction ends so two people cannot cross."""
    row = await conn.fetchrow("SELECT * FROM tickets WHERE id::text = $1 FOR UPDATE", str(ticket_id))
    if not row:
        raise ApiError(404, "TICKET_NOT_FOUND", "Ticket not found.")
    return row


async def add_event(
    conn: Any,
    row: Any,
    type_: str,
    *,
    role: str,
    user_id: str,
    author_name: str | None = None,
    internal: bool = False,
    body: str | None = None,
    from_status: str | None = None,
    to_status: str | None = None,
    attachment_ids: list[str] | None = None,
    meta: dict[str, Any] | None = None,
    request_id: str | None = None,
) -> bool:
    """Add a line to the ticket's history. False when this request was already saved."""
    event_id = uuid.uuid5(row["id"], f"{user_id}:{request_id}") if request_id else uuid.uuid4()
    saved = await conn.fetchval(
        """INSERT INTO ticket_events
             (id, ticket_id, store_id, type, author_role, author_user_id, author_name, visibility,
              body, from_status, to_status, attachment_ids, meta, created_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13::text::jsonb, clock_timestamp())
           ON CONFLICT (id) DO NOTHING RETURNING id""",
        event_id,
        row["id"],
        row["store_id"],
        type_,
        role,
        user_id,
        author_name,
        "INTERNAL" if internal else "PUBLIC",
        body,
        from_status,
        to_status,
        attachment_ids or [],
        json.dumps(meta) if meta is not None else None,
    )
    return saved is not None


async def _move(conn: Any, row: Any, status: str, *, role: str) -> None:
    await conn.execute(
        """UPDATE tickets
              SET status = $1::text, last_activity_by = $2, last_activity_at = NOW(), updated_at = NOW(),
                  resolved_at = CASE WHEN $1::text = 'RESOLVED' THEN NOW()
                                     WHEN $1::text = 'CLOSED' THEN resolved_at END,
                  closed_at = CASE WHEN $1::text = 'CLOSED' THEN NOW() END
            WHERE id = $3""",
        status,
        role,
        row["id"],
    )


def check_message(payload: dict[str, Any]) -> str:
    body = str(payload.get("body") or "").strip()
    if not body:
        raise ApiError(400, "VALIDATION_ERROR", "Write a message first.")
    if len(body) > 5000:
        raise ApiError(400, "VALIDATION_ERROR", "Messages can be up to 5000 characters.")
    return body


async def shop_reply(pool: Any, store_id: str, ticket_id: str, user_id: str, payload: dict[str, Any]) -> None:
    att_ids = [str(a) for a in payload.get("attachmentIds") or []][:3]
    # A photo on its own is a reply too.
    body = check_message(payload) if not att_ids or str(payload.get("body") or "").strip() else ""
    await shop_ticket(pool, store_id, ticket_id)
    async with pool.acquire() as conn, conn.transaction():
        row = await lock_ticket(conn, ticket_id)
        saved_before = payload.get("clientRequestId") and await conn.fetchval(
            "SELECT 1 FROM ticket_events WHERE id = $1",
            uuid.uuid5(row["id"], f"{user_id}:{payload['clientRequestId']}"),
        )
        if saved_before:
            return
        if not shop_can_reply(row):
            raise ApiError(409, "TICKET_CLOSED", "This ticket is closed. Please open a new one.")
        if att_ids:
            # Files uploaded for this reply belong to the ticket from now on.
            await conn.execute(
                """UPDATE ticket_attachments SET ticket_id = $1
                    WHERE id::text = ANY($2::text[]) AND store_id = $3 AND ticket_id IS NULL""",
                row["id"],
                att_ids,
                store_id,
            )
        await add_event(
            conn, row, "MESSAGE", role="USER", user_id=user_id, body=body or None,
            attachment_ids=att_ids,
            request_id=payload.get("clientRequestId"),
        )
        status = {"WAITING_FOR_USER": "IN_PROGRESS", "RESOLVED": "OPEN"}.get(row["status"], row["status"])
        await _move(conn, row, status, role="USER")
        if status != row["status"]:
            await add_event(
                conn, row, "STATUS_CHANGE", role="USER", user_id=user_id,
                from_status=row["status"], to_status=status,
            )
    reopened = row["status"] == "RESOLVED"
    await tell_support(
        pool, row, "reopened by the shop" if reopened else "the shop replied", body or "Sent a file"
    )


async def shop_close(pool: Any, store_id: str, ticket_id: str, user_id: str, payload: dict[str, Any]) -> None:
    if str(payload.get("status") or "CLOSED") != "CLOSED":
        raise ApiError(409, "STATUS_NOT_ALLOWED", "A shop can only close its ticket.")
    await shop_ticket(pool, store_id, ticket_id)
    async with pool.acquire() as conn, conn.transaction():
        row = await lock_ticket(conn, ticket_id)
        if row["status"] == "CLOSED":
            return
        await _move(conn, row, "CLOSED", role="USER")
        await add_event(
            conn, row, "STATUS_CHANGE", role="USER", user_id=user_id, body=payload.get("note"),
            from_status=row["status"], to_status="CLOSED",
        )


async def support_reply(pool: Any, ticket_id: str, admin_id: str, admin_name: str, payload: dict[str, Any]) -> None:
    body = check_message(payload)
    internal = bool(payload.get("internal", False))
    async with pool.acquire() as conn, conn.transaction():
        row = await lock_ticket(conn, ticket_id)
        if row["status"] == "CLOSED":
            raise ApiError(409, "TICKET_CLOSED", "This ticket is closed.")
        saved = await add_event(
            conn, row, "NOTE" if internal else "MESSAGE", role="SUPPORT", user_id=admin_id,
            author_name=admin_name, internal=internal, body=body,
            attachment_ids=[str(a) for a in payload.get("attachmentIds") or []],
            request_id=payload.get("clientRequestId"),
        )
        if internal or not saved:
            return
        status = "IN_PROGRESS" if row["status"] == "OPEN" else row["status"]
        if status != row["status"]:
            await _move(conn, row, status, role="SUPPORT")
            await add_event(
                conn, row, "STATUS_CHANGE", role="SUPPORT", user_id=admin_id, author_name=admin_name,
                from_status=row["status"], to_status=status,
            )
        else:
            await conn.execute(
                """UPDATE tickets SET last_activity_by = 'SUPPORT', last_activity_at = NOW(), updated_at = NOW()
                    WHERE id = $1""",
                row["id"],
            )
    await tell_shop(pool, row, "support replied", body)


async def support_status(pool: Any, ticket_id: str, admin_id: str, admin_name: str, payload: dict[str, Any]) -> None:
    status = str(payload.get("status") or "")
    note = str(payload.get("note") or "").strip() or None
    async with pool.acquire() as conn, conn.transaction():
        row = await lock_ticket(conn, ticket_id)
        if status == row["status"]:
            return
        if status not in _SUPPORT_MOVES[row["status"]]:
            raise ApiError(409, "TICKET_CHANGED", "This ticket has changed. Check its status and try again.")
        await _move(conn, row, status, role="SUPPORT")
        if status == "RESOLVED":
            await conn.execute("UPDATE tickets SET resolution_note = $1 WHERE id = $2", note, row["id"])
        await add_event(
            conn, row, "STATUS_CHANGE", role="SUPPORT", user_id=admin_id, author_name=admin_name, body=note,
            from_status=row["status"], to_status=status,
        )
    await tell_shop(pool, row, _STATUS_WORDS[status], note or row["subject"])


async def support_assign(pool: Any, ticket_id: str, admin_id: str, admin_name: str, assignee_id: str | None) -> None:
    if assignee_id and not await pool.fetchval(
        "SELECT 1 FROM users WHERE id::text = $1 AND role = 'SUPER_ADMIN'", assignee_id
    ):
        raise ApiError(400, "ASSIGNEE_NOT_FOUND", "Choose someone from the support team.")
    async with pool.acquire() as conn, conn.transaction():
        row = await lock_ticket(conn, ticket_id)
        if (row["assigned_to_user_id"] or None) == assignee_id:
            return
        await conn.execute(
            "UPDATE tickets SET assigned_to_user_id = $1, updated_at = NOW() WHERE id = $2", assignee_id, row["id"]
        )
        await add_event(
            conn, row, "ASSIGNMENT", role="SUPPORT", user_id=admin_id, author_name=admin_name, internal=True,
            meta={"from": row["assigned_to_user_id"], "to": assignee_id},
        )


async def support_priority(pool: Any, ticket_id: str, admin_id: str, admin_name: str, priority: str) -> None:
    if priority not in PRIORITIES:
        raise ApiError(400, "VALIDATION_ERROR", "Choose a valid priority.")
    async with pool.acquire() as conn, conn.transaction():
        row = await lock_ticket(conn, ticket_id)
        if row["status"] == "CLOSED":
            raise ApiError(409, "TICKET_CLOSED", "This ticket is closed.")
        if row["priority"] == priority:
            return
        await conn.execute("UPDATE tickets SET priority = $1, updated_at = NOW() WHERE id = $2", priority, row["id"])
        await add_event(
            conn, row, "PRIORITY_CHANGE", role="SUPPORT", user_id=admin_id, author_name=admin_name, internal=True,
            meta={"from": row["priority"], "to": priority},
        )


# Alerts never stop a ticket from being saved, so a failure is only logged.


def _short(text: str) -> str:
    return text if len(text) <= 140 else f"{text[:139]}…"


async def tell_shop(pool: Any, row: Any, what: str, message: str) -> None:
    try:
        await notifications.notify(
            pool,
            user_id=row["created_by_user_id"],
            store_id=row["store_id"],
            title=f"{row['ticket_number']}: {what}",
            message=_short(message),
            type_="SUPPORT",
            link_type="ticket",
            link_id=str(row["id"]),
        )
    except Exception:
        logger.exception("could not alert the shop about %s", row["ticket_number"])


async def tell_support(pool: Any, row: Any, what: str, message: str) -> None:
    alert = {"title": f"{row['ticket_number']}: {what}", "message": _short(message), "type_": "SUPPORT",
             "link_type": "ticket", "link_id": str(row["id"])}
    if not row["assigned_to_user_id"]:
        await notifications.broadcast_admins(pool, store_id=row["store_id"], **alert)
        return
    try:
        await notifications.notify(pool, user_id=row["assigned_to_user_id"], store_id=row["store_id"], **alert)
    except Exception:
        logger.exception("could not alert support about %s", row["ticket_number"])


async def attachments(pool: Any, ticket_id: Any) -> list[dict[str, Any]]:
    rows = await pool.fetch(
        """SELECT id, file_name, content_type, size FROM ticket_attachments
            WHERE ticket_id = $1 ORDER BY created_at""",
        ticket_id,
    )
    return [
        {"id": str(r["id"]), "fileName": r["file_name"], "contentType": r["content_type"], "size": r["size"]}
        for r in rows
    ]


async def save_attachment(
    pool: Any, *, file_name: str, data: bytes, store_id: str | None = None, ticket_id: Any = None
) -> dict[str, Any]:
    if len(data) > MAX_ATTACHMENT_BYTES:
        raise ApiError(413, "FILE_TOO_LARGE", "Attachments can be up to 10 MB.")
    # The app does not send a file type, so it is taken from the name.
    content_type = _FILE_TYPES.get(file_name.rsplit(".", 1)[-1].lower(), "")
    if not content_type:
        raise ApiError(415, "FILE_TYPE_NOT_ALLOWED", "Attach a PDF, JPG or PNG file.")
    att_id = uuid.uuid4()
    await pool.execute(
        """INSERT INTO ticket_attachments (id, ticket_id, store_id, file_name, content_type, size, data)
           VALUES ($1, $2, $3, $4, $5, $6, $7)""",
        att_id,
        ticket_id,
        store_id,
        file_name,
        content_type,
        len(data),
        data,
    )
    return {"id": str(att_id), "fileName": file_name, "contentType": content_type, "size": len(data)}


async def create(pool: Any, store_id: str, user_id: str, payload: dict[str, Any]) -> tuple[str, bool]:
    """Save a new ticket. Returns its id, and True when this request was already saved."""
    subject = str(payload.get("subject") or "").strip()
    if not subject:
        raise ApiError(400, "VALIDATION_ERROR", "Give the ticket a subject.")
    category = str(payload.get("category") or "OTHER")
    priority = str(payload.get("priority") or "NORMAL")
    if category not in CATEGORIES or priority not in PRIORITIES:
        raise ApiError(400, "VALIDATION_ERROR", "Choose a valid category and priority.")
    request_id = str(payload.get("clientRequestId") or "") or str(uuid.uuid4())
    att_ids = [str(a) for a in payload.get("attachmentIds") or []]
    async with pool.acquire() as conn:
        async with conn.transaction():
            new_id = await conn.fetchval(
                """INSERT INTO tickets
                     (id, ticket_number, store_id, created_by_user_id, client_request_id, subject,
                      description, category, priority, related_operation_id, related_module)
                   VALUES ($1, 'TKT-' || nextval('ticket_number_seq'), $2, $3, $4, $5, $6, $7, $8, $9, $10)
                   ON CONFLICT (store_id, created_by_user_id, client_request_id) DO NOTHING
                   RETURNING id""",
                uuid.uuid4(),
                store_id,
                user_id,
                request_id,
                subject,
                str(payload.get("description") or ""),
                category,
                priority,
                payload.get("relatedOperationId"),
                payload.get("relatedModule"),
            )
            if new_id is None:
                existing = await conn.fetchval(
                    """SELECT id FROM tickets
                        WHERE store_id = $1 AND created_by_user_id = $2 AND client_request_id = $3""",
                    store_id,
                    user_id,
                    request_id,
                )
                return str(existing), True
            await conn.execute(
                """UPDATE ticket_attachments SET ticket_id = $1
                    WHERE id::text = ANY($2::text[]) AND store_id = $3 AND ticket_id IS NULL""",
                new_id,
                att_ids,
                store_id,
            )
            await conn.execute(
                """INSERT INTO ticket_events
                     (id, ticket_id, store_id, type, author_role, author_user_id, to_status, attachment_ids)
                   VALUES ($1, $2, $3, 'CREATED', 'USER', $4, 'OPEN', $5)""",
                uuid.uuid4(),
                new_id,
                store_id,
                user_id,
                att_ids,
            )
    row = await pool.fetchrow("SELECT * FROM tickets WHERE id = $1", new_id)
    await tell_support(pool, row, "new ticket", subject)
    return str(new_id), False
