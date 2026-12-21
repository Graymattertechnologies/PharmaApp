import re
from typing import Any

from asyncpg import UniqueViolationError

from app.core.errors import ApiError
from app.db.postgres import get_pg_connection
from app.modules.users.service import object_id


async def list_customers(
    db: Any,
    store_id: str,
    search: str | None = None,
    limit: int = 100,
) -> list[dict[str, Any]]:
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        query = "SELECT * FROM customers WHERE store_id = $1"
        args = [store_id]
        if search and search.strip():
            pattern = f"%{search.strip()}%"
            query += " AND (name ILIKE $" + str(len(args) + 1) + " OR phone ILIKE $" + str(len(args) + 2) + ")"
            args.extend([pattern, pattern])
        query += " ORDER BY updated_at DESC"
        query += " LIMIT $" + str(len(args) + 1)
        args.append(limit)
        rows = await conn.fetch(query, *args)
        return [dict(row) for row in rows]


async def find_customer(db: Any, store_id: str, customer_id: str) -> dict[str, Any]:
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        row = await conn.fetchrow(
            "SELECT * FROM customers WHERE id = $1 AND store_id = $2",
            customer_id, store_id
        )
        if row:
            return dict(row)
    raise ApiError(404, "CUSTOMER_NOT_FOUND", "Customer not found")


async def customer_detail(db: Any, store_id: str, customer_id: str) -> dict[str, Any]:
    customer = await find_customer(db, store_id, customer_id)
    pool = await get_pg_connection(db)
    async with pool.acquire() as conn:
        bills_rows = await conn.fetch(
            "SELECT * FROM bills WHERE store_id = $1 AND customer_id = $2 ORDER BY created_at DESC LIMIT 50",
            store_id, customer_id
        )
        payments_rows = await conn.fetch(
            "SELECT * FROM customer_payments WHERE store_id = $1 AND customer_id = $2 ORDER BY created_at DESC LIMIT 50",
            store_id, customer_id
        )
    return {
        "customer": customer,
        "bills": [dict(row) for row in bills_rows],
        "payments": [dict(row) for row in payments_rows],
    }


