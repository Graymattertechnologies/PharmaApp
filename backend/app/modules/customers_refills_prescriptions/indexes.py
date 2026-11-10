from __future__ import annotations

from typing import Any


async def ensure_indexes(db: Any) -> None:
    await db["customers"].create_index(
        [("store_id", 1), ("mobile", 1)],
        unique=True,
        name="uniq_store_mobile",
        partialFilterExpression={"mobile": {"$type": "string"}},
    )
    await db["refills"].create_index(
        [("store_id", 1), ("next_due_date", 1)], name="store_next_due"
    )
    await db["refills"].create_index(
        [("store_id", 1), ("customer_id", 1)], name="store_customer"
    )
    await db["idempotency_keys"].create_index(
        [("store_id", 1), ("scope", 1), ("key", 1)], unique=True, name="uniq_idempotency"
    )
    await db["reminder_events"].create_index(
        [("store_id", 1), ("refill_id", 1)], name="store_refill_events"
    )
    await db["reminder_logs"].create_index(
        [("store_id", 1), ("idempotency_key", 1)],
        unique=True,
        name="uniq_store_reminder_log_key",
    )
    await db["reminder_logs"].create_index(
        [("store_id", 1), ("customer_id", 1), ("sent_at", -1)],
        name="store_customer_reminder_logs",
    )
    await db["prescriptions"].create_index(
        [("store_id", 1), ("customer_id", 1)], name="store_customer_prescriptions"
    )
