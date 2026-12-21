from typing import Any

from app.db.postgres import get_pg_connection


async def find_by_shop(db: Any, shop_id: str) -> list[dict[str, Any]]:
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        rows = await conn.fetch(
            "SELECT * FROM prescriptions WHERE shop_id = $1 ORDER BY created_at DESC",
            shop_id
        )
        return [dict(row) for row in rows]


