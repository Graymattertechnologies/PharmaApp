import logging
from datetime import datetime, timezone
from typing import Any

from app.core.config import get_settings
from app.core.errors import ApiError
from app.db.postgres import get_pg_connection

logger = logging.getLogger("pharmacy.notifications")


async def send_owner_invite(destination: str, temp_password: str) -> None:
    if get_settings().is_development:
        logger.info(
            "[DEV-DELIVERY] OWNER ACTIVATION -> %s : temporary password = %s",
            destination,
            temp_password,
        )
        return
    logger.warning("Owner activation requested but no production delivery provider is configured")


async def send_recovery_credential(destination: str, temp_password: str) -> None:
    if get_settings().is_development:
        logger.info(
            "[DEV-DELIVERY] PASSWORD RECOVERY -> %s : temporary password = %s",
            destination,
            temp_password,
        )
        return
    logger.warning("Password recovery requested but no production delivery provider is configured")


async def send_otp(destination: str, channel: str, code: str) -> None:
    if get_settings().is_development:
        logger.info(
            "[DEV-DELIVERY] %s OTP -> %s : code = %s (expires soon)",
            channel,
            destination,
            code,
        )
        return
    logger.warning("Contact verification requested but no production delivery provider is configured")


# Which switch in Settings covers an alert type. Types not listed (account,
# plan, welcome) cannot be turned off.
SWITCHES = {
    "BILL": "bills",
    "PAYMENT": "payments",
    "UDHAAR": "udhaar",
    "INVENTORY": "stock",
    "LOW_STOCK": "lowStock",
    "EXPIRY": "expiry",
    "REFILL": "refills",
    "SUPPORT": "support",
    "ISSUE": "support",
}

# Keep in step with the "notifications" section of schema.sql.
_TABLES = (
    "ALTER TABLE notifications ADD COLUMN IF NOT EXISTS link_type TEXT",
    "ALTER TABLE notifications ADD COLUMN IF NOT EXISTS link_id TEXT",
    "ALTER TABLE users ADD COLUMN IF NOT EXISTS notification_prefs JSONB",
    """CREATE TABLE IF NOT EXISTS alert_log (
        store_id TEXT NOT NULL,
        alert_key TEXT NOT NULL,
        sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        PRIMARY KEY (store_id, alert_key)
    )""",
    """CREATE TABLE IF NOT EXISTS low_stock_alerts (
        store_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        low_since TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        PRIMARY KEY (store_id, product_id)
    )""",
)


async def ensure_tables(pool: Any) -> None:
    """Add what alerts need to an existing database. Run at startup."""
    async with pool.acquire() as conn, conn.transaction():
        await conn.execute("SELECT pg_advisory_xact_lock(hashtext('notifications'))")
        for statement in _TABLES:
            await conn.execute(statement)


async def insert(
    conn: Any,
    *,
    user_id: str,
    title: str,
    message: str,
    type_: str = "SYSTEM",
    store_id: str | None = None,
    link_type: str | None = None,
    link_id: str | None = None,
) -> None:
    """Save an alert, unless this person turned that kind of alert off.

    [link_type] and [link_id] say what the alert opens (e.g. a bill).
    """
    await conn.execute(
        """INSERT INTO notifications
           (user_id, store_id, title, message, type, is_read, created_at, updated_at, link_type, link_id)
           SELECT $1::uuid, $2::uuid, $3::text, $4::text, $5::text, FALSE, $6::timestamptz, $6::timestamptz,
                  $7::text, $8::text
            WHERE NOT EXISTS (SELECT 1 FROM users u WHERE u.id = $1::uuid
                                 AND u.notification_prefs -> 'types' ->> $9::text = 'false')""",
        user_id,
        store_id or None,
        title,
        message,
        type_,
        datetime.now(timezone.utc),
        link_type,
        str(link_id) if link_id else None,
        SWITCHES.get(type_, ""),
    )


async def notify(db: Any, **alert: Any) -> None:
    """Persist an in-app notification using PostgreSQL (see [insert])."""
    await insert(await get_pg_connection(db), **alert)


async def shop_owner(conn: Any, store_id: str) -> str | None:
    owner = await conn.fetchval("SELECT owner_user_id FROM shops WHERE id::text = $1", str(store_id))
    return str(owner) if owner else None


async def notify_shop(db: Any, *, store_id: str, actor_id: str | None, **alert: Any) -> None:
    """Tell the shop's owner about work done by someone else.

    Nothing is sent for the owner's own work. Never breaks the caller: the
    work is already saved.
    """
    try:
        pool = await get_pg_connection(db)
        owner = await shop_owner(pool, store_id)
        if owner is None or owner == str(actor_id or ""):
            return
        await insert(pool, user_id=owner, store_id=store_id, **alert)
    except Exception:
        logger.exception("could not alert the owner of shop %s", store_id)


async def broadcast_admins(
    db: Any,
    *,
    title: str,
    message: str,
    type_: str = "SYSTEM",
    store_id: str | None = None,
    link_type: str | None = None,
    link_id: str | None = None,
    except_user_id: str | None = None,
) -> None:
    """Alert every active SUPER_ADMIN. Never breaks the caller flow."""
    try:
        pool = await get_pg_connection(db)
        rows = await pool.fetch(
            "SELECT id FROM users WHERE role = $1 AND status = $2",
            "SUPER_ADMIN",
            "ACTIVE",
        )
        for row in rows:
            if str(row["id"]) == str(except_user_id or ""):
                continue
            await notify(
                db,
                user_id=str(row["id"]),
                title=title,
                message=message,
                type_=type_,
                store_id=store_id,
                link_type=link_type,
                link_id=link_id,
            )
    except Exception:  # notifications are best-effort
        logger.exception("admin broadcast failed")


async def list_notifications(
    db: Any,
    user_id: str,
    *,
    limit: int = 50,
    before: str | None = None,
    store_id: str | None = None,
) -> dict[str, Any]:
    """A page of alerts, newest first. [before] is the last alert already shown."""
    pool = await get_pg_connection(db)
    rows = await pool.fetch(
        """SELECT n.*, s.shop_name
             FROM notifications n LEFT JOIN shops s ON s.id = n.store_id
            WHERE n.user_id = $1::uuid
              AND ($2::uuid IS NULL OR n.store_id = $2::uuid)
              AND ($3::uuid IS NULL OR (n.created_at, n.id) <
                   (SELECT b.created_at, b.id FROM notifications b WHERE b.id = $3::uuid AND b.user_id = $1::uuid))
            ORDER BY n.created_at DESC, n.id DESC LIMIT $4""",
        user_id,
        store_id,
        before,
        limit + 1,
    )
    shops = await pool.fetch(
        """SELECT s.id, s.shop_name FROM shops s
            WHERE s.id IN (SELECT store_id FROM notifications WHERE user_id = $1::uuid)
            ORDER BY s.shop_name""",
        user_id,
    )
    return {
        "items": [dict(row) for row in rows[:limit]],
        "has_more": len(rows) > limit,
        "shops": [dict(row) for row in shops],
    }


async def latest_unread(db: Any, user_id: str) -> dict[str, Any] | None:
    """The newest unread alert, for the sound and the pop-up."""
    pool = await get_pg_connection(db)
    row = await pool.fetchrow(
        """SELECT id, title, message, type, created_at FROM notifications
            WHERE user_id = $1 AND is_read = FALSE ORDER BY created_at DESC, id DESC LIMIT 1""",
        user_id,
    )
    return dict(row) if row else None


async def unread_count(db: Any, user_id: str) -> int:
    pool = await get_pg_connection(db)
    row = await pool.fetchrow(
        "SELECT COUNT(*) AS total FROM notifications WHERE user_id = $1 AND is_read = FALSE",
        user_id,
    )
    return int(row["total"]) if row else 0


async def mark_read(db: Any, user_id: str, notification_id: str) -> None:
    pool = await get_pg_connection(db)
    now = datetime.now(timezone.utc)
    result = await pool.execute(
        """UPDATE notifications SET is_read = TRUE, read_at = $1, updated_at = $1
           WHERE id = $2 AND user_id = $3""",
        now,
        notification_id,
        user_id,
    )
    if result.endswith(" 0"):
        raise ApiError(404, "NOTIFICATION_NOT_FOUND", "Notification not found")


async def mark_all_read(db: Any, user_id: str, store_id: str | None = None) -> dict[str, int]:
    pool = await get_pg_connection(db)
    now = datetime.now(timezone.utc)
    result = await pool.execute(
        """UPDATE notifications SET is_read = TRUE, read_at = $1, updated_at = $1
           WHERE user_id = $2 AND is_read = FALSE AND ($3::uuid IS NULL OR store_id = $3::uuid)""",
        now,
        user_id,
        store_id,
    )
    try:
        updated = int(result.split()[-1])
    except (ValueError, IndexError):
        updated = 0
    return {"updated": updated}


async def delete_notification(db: Any, user_id: str, notification_id: str) -> None:
    pool = await get_pg_connection(db)
    result = await pool.execute(
        "DELETE FROM notifications WHERE id = $1 AND user_id = $2",
        notification_id,
        user_id,
    )
    if result.endswith(" 0"):
        raise ApiError(404, "NOTIFICATION_NOT_FOUND", "Notification not found")


async def _ticket_count(pool: Any, where: str, *args: Any) -> int:
    """Support tickets matching [where]; 0 before the first ticket makes the table."""
    if not await pool.fetchval("SELECT to_regclass('tickets')"):
        return 0
    return int(await pool.fetchval(f"SELECT COUNT(*) FROM tickets WHERE {where}", *args) or 0)


async def action_required(db: Any, user: dict[str, Any]) -> list[dict[str, Any]]:
    """Steps the signed-in user still has to complete before work can continue.

    The list drives both the in-app popup and the action-required emails, so
    both surfaces always agree on what is pending.
    """
    pool = await get_pg_connection(db)
    user_id = str(user.get("sub") or "")
    role = str(user.get("role") or "SHOP_OWNER")
    actions: list[dict[str, Any]] = []

    if role == "SUPER_ADMIN":
        waiting = await _ticket_count(
            pool,
            # The same rule as the Support Console's Needs reply view.
            "status IN ('OPEN', 'IN_PROGRESS') AND COALESCE(last_activity_by, 'USER') = 'USER'",
        )
        if waiting:
            actions.append(
                {
                    "key": "open_issues",
                    "title": f"{waiting} ticket(s) need your reply",
                    "message": "Shop owners are waiting for an answer from support.",
                    "severity": "HIGH",
                    "route": "/admin-issues",
                    "count": waiting,
                }
            )
        invited_row = await pool.fetchrow(
            """SELECT COUNT(*) AS total FROM users
               WHERE role = 'SHOP_OWNER' AND status = 'INVITED'"""
        )
        invited_count = int(invited_row["total"]) if invited_row else 0
        if invited_count:
            actions.append(
                {
                    "key": "pending_first_login",
                    "title": f"{invited_count} owner(s) have not signed in yet",
                    "message": "Credentials were sent, but the account is still unused.",
                    "severity": "MEDIUM",
                    "route": "/shops",
                    "count": invited_count,
                }
            )
        return actions

    owner = await pool.fetchrow("SELECT * FROM users WHERE id = $1", user_id)
    if owner is None:
        return actions

    if owner["must_change_password"]:
        actions.append(
            {
                "key": "change_password",
                "title": "Set a new password",
                "message": "Your temporary password expires soon. Choose a new one to continue.",
                "severity": "HIGH",
                "route": "/account-setup",
                "count": 1,
            }
        )
    if not (owner["phone_verified_at"] or owner["email_verified_at"]):
        actions.append(
            {
                "key": "verify_contact",
                "title": "Verify your contact",
                "message": "Confirm your email or mobile so we can send receipts and alerts.",
                "severity": "MEDIUM",
                "route": "/account-setup",
                "count": 1,
            }
        )
    if not owner["profile_completed_at"]:
        actions.append(
            {
                "key": "complete_profile",
                "title": "Complete your shop profile",
                "message": "Add the shop address and contact so bills and invoices look right.",
                "severity": "MEDIUM",
                "route": "/account-setup",
                "count": 1,
            }
        )
    store_id = owner["owner_store_id"]
    if store_id:
        asked = await _ticket_count(pool, "status = 'WAITING_FOR_USER' AND store_id = $1", str(store_id))
        if asked:
            actions.append(
                {
                    "key": "ticket_reply",
                    "title": f"Support is waiting for your reply on {asked} ticket(s)",
                    "message": "Open the ticket and answer so we can continue.",
                    "severity": "HIGH",
                    "route": "/support",
                    "count": asked,
                }
            )
        shop = await pool.fetchrow(
            "SELECT shop_name, status FROM shops WHERE id = $1", store_id
        )
        if shop and shop["status"] == "SUSPENDED":
            actions.append(
                {
                    "key": "shop_suspended",
                    "title": f"{shop['shop_name']} is suspended",
                    "message": "Billing is blocked until the admin reactivates this shop.",
                    "severity": "HIGH",
                    "route": "/settings",
                    "count": 1,
                }
            )
    return actions
