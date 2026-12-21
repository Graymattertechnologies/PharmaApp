"""Subscription plans: the list the Super Admin edits, and each shop's plan.

A shop's plan is saved on its owner (``users.plan`` with its start and end).
"""

import re
import uuid
from datetime import date, datetime, time, timedelta, timezone
from typing import Any

from asyncpg import UniqueViolationError

from app.core.errors import ApiError
from app.db.postgres import get_pg_connection
from app.modules.plans.catalog import DEFAULT_PLAN_ID, STARTER_PLANS
from app.modules.users import service as users

INDIA = timezone(timedelta(hours=5, minutes=30))

# Keep in step with the "Plans" section of schema.sql.
_TABLE = (
    """
    CREATE TABLE IF NOT EXISTS subscription_plans (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        price_inr INTEGER NOT NULL DEFAULT 0 CHECK (price_inr >= 0),
        duration_days INTEGER NOT NULL CHECK (duration_days > 0),
        features JSONB NOT NULL DEFAULT '[]'::jsonb,
        max_medicines INTEGER CHECK (max_medicines > 0),
        active BOOLEAN NOT NULL DEFAULT TRUE,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )
    """,
    "CREATE UNIQUE INDEX IF NOT EXISTS uq_subscription_plans_name ON subscription_plans (lower(name))",
)

_SHOPS_ON_PLAN = """
    (SELECT COUNT(*) FROM shops s JOIN users u ON u.id = s.owner_user_id
      WHERE COALESCE(u.plan, '{default}') = p.id) AS shop_count
""".format(default=DEFAULT_PLAN_ID)
_MEDICINES = "(SELECT COUNT(*) FROM stock_products m WHERE m.store_id = {store} AND NOT m.archived)"


async def ensure_plan_table(pool: Any) -> None:
    """Create the table, with the starter plans when it is new. Run at startup."""
    async with pool.acquire() as conn, conn.transaction():
        # One server at a time, so two starting together cannot clash.
        await conn.execute("SELECT pg_advisory_xact_lock(hashtext('subscription_plans'))")
        for statement in _TABLE:
            await conn.execute(statement)
        if await conn.fetchval("SELECT EXISTS(SELECT 1 FROM subscription_plans)"):
            return
        for plan in STARTER_PLANS:
            await conn.execute(
                """INSERT INTO subscription_plans
                     (id, name, price_inr, duration_days, features, max_medicines, created_at)
                   VALUES ($1, $2, $3, $4, $5::jsonb, $6, clock_timestamp())""",
                plan["id"],
                plan["name"],
                plan["price_inr"],
                plan["duration_days"],
                plan["features"],
                plan["max_medicines"],
            )


def describe(row: Any) -> dict[str, Any]:
    plan = {
        "id": row["id"],
        "name": row["name"],
        "priceInr": row["price_inr"],
        "durationDays": row["duration_days"],
        "features": row["features"],
        "maxMedicines": row["max_medicines"],
        "active": row["active"],
    }
    if "shop_count" in row.keys():
        plan["shopCount"] = row["shop_count"]
    return plan


async def list_plans(db: Any, *, active_only: bool) -> list[dict[str, Any]]:
    pool = await get_pg_connection(db)
    rows = await pool.fetch(
        f"""SELECT p.*{'' if active_only else ', ' + _SHOPS_ON_PLAN}
              FROM subscription_plans p {'WHERE p.active' if active_only else ''}
             ORDER BY p.price_inr, p.created_at"""
    )
    return [describe(row) for row in rows]


async def get_plan(db: Any, plan_id: str) -> dict[str, Any]:
    pool = await get_pg_connection(db)
    row = await pool.fetchrow(
        f"SELECT p.*, {_SHOPS_ON_PLAN} FROM subscription_plans p WHERE p.id = $1", plan_id
    )
    if not row:
        raise ApiError(404, "PLAN_NOT_FOUND", "This plan no longer exists")
    return describe(row)


async def create_plan(db: Any, values: dict[str, Any]) -> dict[str, Any]:
    slug = re.sub(r"[^A-Z0-9]+", "_", values["name"].upper()).strip("_")[:20] or "PLAN"
    plan_id = f"{slug}_{uuid.uuid4().hex[:6].upper()}"
    pool = await get_pg_connection(db)
    try:
        await pool.execute(
            """INSERT INTO subscription_plans
                 (id, name, price_inr, duration_days, features, max_medicines, active)
               VALUES ($1, $2, $3, $4, $5::jsonb, $6, $7)""",
            plan_id,
            *_columns(values),
        )
    except UniqueViolationError:
        raise _name_taken() from None
    return await get_plan(db, plan_id)


async def update_plan(db: Any, plan_id: str, values: dict[str, Any]) -> dict[str, Any]:
    if not values["active"]:
        await _keep_one_offered(db, plan_id)
    pool = await get_pg_connection(db)
    try:
        await pool.execute(
            """UPDATE subscription_plans
                  SET name = $2, price_inr = $3, duration_days = $4, features = $5::jsonb,
                      max_medicines = $6, active = $7, updated_at = NOW()
                WHERE id = $1""",
            plan_id,
            *_columns(values),
        )
    except UniqueViolationError:
        raise _name_taken() from None
    return await get_plan(db, plan_id)


async def delete_plan(db: Any, plan_id: str) -> None:
    plan = await get_plan(db, plan_id)
    if plan["shopCount"]:
        raise ApiError(
            409,
            "PLAN_IN_USE",
            f"{plan['shopCount']} shop(s) use this plan. Move them to another plan, or stop offering it instead.",
        )
    if plan_id == DEFAULT_PLAN_ID:
        raise ApiError(409, "PLAN_IS_DEFAULT", "Shops without a plan use this one, so it cannot be deleted")
    await _keep_one_offered(db, plan_id)
    pool = await get_pg_connection(db)
    await pool.execute("DELETE FROM subscription_plans WHERE id = $1", plan_id)


def _columns(values: dict[str, Any]) -> tuple[Any, ...]:
    return (
        values["name"],
        values["priceInr"],
        values["durationDays"],
        values["features"],
        values["maxMedicines"],
        values["active"],
    )


def _name_taken() -> ApiError:
    return ApiError(409, "PLAN_NAME_EXISTS", "Another plan already has this name")


async def _keep_one_offered(db: Any, plan_id: str) -> None:
    pool = await get_pg_connection(db)
    if not await pool.fetchval("SELECT EXISTS(SELECT 1 FROM subscription_plans WHERE active AND id <> $1)", plan_id):
        raise ApiError(409, "LAST_PLAN", "Keep at least one plan on offer for new shops")


# ---------------------------------------------------------------------------
# A shop's plan
# ---------------------------------------------------------------------------


async def plan_for_new_shop(db: Any, plan_id: str | None) -> dict[str, Any]:
    """The plan picked while creating a shop, checked before anything is saved."""
    plan = await get_plan(db, plan_id or DEFAULT_PLAN_ID)
    if plan_id and not plan["active"]:
        raise ApiError(409, "PLAN_NOT_OFFERED", "This plan is no longer offered. Choose another one.")
    return plan


async def give_plan(db: Any, owner_id: str, plan: dict[str, Any], *, last_day: date | None = None) -> datetime:
    """Put an owner on a plan from now until the end of ``last_day`` (India time)."""
    now = datetime.now(timezone.utc)
    last_day = last_day or (now.astimezone(INDIA) + timedelta(days=plan["durationDays"])).date()
    expires = datetime.combine(last_day, time(23, 59, 59), INDIA)
    await users.update_profile_fields(
        db,
        owner_id,
        {
            "plan": plan["id"],
            "planStartedAt": now,
            "planExpiresAt": expires,
            "planPaymentStatus": "SET_BY_ADMIN",
        },
    )
    return expires


async def change_shop_plan(
    db: Any, store_id: str, plan_id: str, last_day: date | None
) -> tuple[str, dict[str, Any], datetime]:
    """Returns the owner, the plan and its end."""
    current = await shop_plan(db, store_id)
    if not current:
        raise ApiError(409, "SHOP_HAS_NO_OWNER", "This shop has no owner account to put on a plan")
    plan = await get_plan(db, plan_id)
    if not plan["active"] and current["plan"]["id"] != plan_id:
        raise ApiError(409, "PLAN_NOT_OFFERED", "This plan is no longer offered. Choose another one.")
    if last_day and last_day < datetime.now(INDIA).date():
        raise ApiError(400, "PLAN_DATE_PAST", "Choose today or a later date")
    expires = await give_plan(db, current["ownerId"], plan, last_day=last_day)
    return current["ownerId"], plan, expires


async def shop_plan(db: Any, store_id: str | None) -> dict[str, Any] | None:
    """The shop's plan, its dates and how many medicines it uses."""
    if not store_id:
        return None
    pool = await get_pg_connection(db)
    row = await pool.fetchrow(
        f"""SELECT u.id AS owner_id, u.plan_started_at, u.plan_expires_at, p.*,
                   {_MEDICINES.format(store='s.id::text')} AS medicines
              FROM shops s
              JOIN users u ON u.id = s.owner_user_id
              JOIN subscription_plans p ON p.id = COALESCE(u.plan, '{DEFAULT_PLAN_ID}')
             WHERE s.id::text = $1""",
        store_id,
    )
    if not row:
        return None
    expires = row["plan_expires_at"]
    return {
        "ownerId": str(row["owner_id"]),
        "plan": describe(row),
        "startedAt": row["plan_started_at"],
        "expiresAt": expires,
        "expired": bool(expires and expires < datetime.now(timezone.utc)),
        "medicinesUsed": row["medicines"],
    }


async def check_medicine_limit(conn: Any, store_id: str, *, adding: int = 1) -> None:
    """Refuse new medicines past the plan's limit. Existing stock is never blocked."""
    row = await conn.fetchrow(
        f"""SELECT p.name, p.max_medicines, {_MEDICINES.format(store='$1')} AS medicines
              FROM shops s
              JOIN users u ON u.id = s.owner_user_id
              JOIN subscription_plans p ON p.id = COALESCE(u.plan, '{DEFAULT_PLAN_ID}')
             WHERE s.id::text = $1 AND p.max_medicines IS NOT NULL""",
        store_id,
    )
    if row and row["medicines"] + adding > row["max_medicines"]:
        raise ApiError(
            403,
            "PLAN_LIMIT_REACHED",
            f"The {row['name']} plan allows {row['max_medicines']} medicines and this shop has "
            f"{row['medicines']}. Contact support to change the plan.",
        )
