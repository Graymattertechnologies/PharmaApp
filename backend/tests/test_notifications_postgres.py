"""Alerts: who gets them, one alert per event, links, paging and settings.

Uses the same disposable database as test_bugfixes_dec15_postgres.py.
"""

from __future__ import annotations

import os
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Any

import pytest

from app.modules.auth.schemas import AlertKind
from app.modules.notifications import jobs, service
from tests.test_bugfixes_dec15_postgres import World, anyio_backend, world  # noqa: F401

pytestmark = [
    pytest.mark.skipif(not os.getenv("BUGFIX_TEST_DSN", ""), reason="BUGFIX_TEST_DSN is not set"),
    pytest.mark.anyio,
]

TODAY = date.today()


def _pool() -> Any:
    from app.main import app

    return app.state.pg_pool


async def _alerts(world: World, **params: Any) -> dict[str, Any]:
    res = await world.call("GET", "/notifications", params=params)
    assert res.status_code == 200, res.text
    return res.json()


async def _titles(world: World) -> list[str]:
    return [n["title"] for n in (await _alerts(world))["items"]]


async def _stock(world: World, name: str, quantity: int, expiry: date | None = None, reorder: int = 10) -> str:
    """A medicine with one batch; returns the batch id."""
    batch = f"BAT-{uuid.uuid4().hex[:12]}"
    product = f"P-{uuid.uuid4().hex[:12]}"
    now = datetime.now(timezone.utc)
    await world.conn.execute(
        """INSERT INTO stock_products (store_id, product_id, name, base_unit, selling_price, archived, created_at, updated_at)
           VALUES ($1, $2, $3, 'TABLET', 5, FALSE, $4, $4)""", world.shop, product, name, now)
    await world.conn.execute(
        """INSERT INTO inventory_thresholds (id, store_id, product_id, reorder_point, safety_stock_level,
                                             reorder_quantity, lead_time_days, created_at, updated_at)
           VALUES ($1, $2, $3, $4, 0, 10, 2, $5, $5)""", f"T-{uuid.uuid4().hex[:12]}", world.shop, product, reorder, now)
    await world.conn.execute(
        """INSERT INTO batches (id, store_id, product_id, batch_number, expiry_date, mrp, purchase_rate,
                                current_quantity, base_unit, is_active, created_at, updated_at)
           VALUES ($1, $2, $3, 'B1', $4, 5, 3, $5, 'TABLET', TRUE, $6, $6)""",
        batch, world.shop, product, expiry or TODAY + timedelta(days=700), quantity, now)
    return batch


async def _bill(world: World, batch: str, quantity: int = 1) -> dict[str, Any]:
    res = await world.call("POST", "/bills", json={
        "items": [{"inventoryItemId": batch, "medicineName": "x", "quantity": quantity, "unitPrice": 5}],
        "paidAmount": 5 * quantity, "storeId": world.shop,
    })
    assert res.status_code == 201, res.text
    return res.json()["bill"]


async def _set_owner_shop(world: World) -> None:
    await world.conn.execute("UPDATE users SET owner_store_id = $1 WHERE id = $2", world.shop, world.owner["sub"])


async def test_owner_is_told_about_others_work_but_not_their_own(world: World) -> None:
    await _set_owner_shop(world)
    batch = await _stock(world, "Dolo", 500)
    await _bill(world, batch)
    assert "Bill created" not in await _titles(world)

    world.sign_in(world.admin)
    bill = await _bill(world, batch)
    assert "Bill created" not in await _titles(world)
    world.sign_in(world.owner)
    told = next(n for n in (await _alerts(world))["items"] if n["title"] == "Bill created")
    assert (told["linkType"], told["linkId"], told["shopName"]) == ("bill", bill["_id"], "Bugfix Shop")


async def test_low_stock_is_told_once_until_it_recovers(world: World) -> None:
    await _set_owner_shop(world)
    batch = await _stock(world, "Telma", 12)

    async def count() -> int:
        return (await _titles(world)).count("Low stock alert")

    await _bill(world, batch)
    assert await count() == 0
    await _bill(world, batch)  # 10 left: the reorder level
    assert await count() == 1
    await _bill(world, batch)
    assert await count() == 1

    # Any other way stock changes: seen by the regular check.
    await world.conn.execute("UPDATE batches SET current_quantity = 50 WHERE id = $1", batch)
    assert await jobs.check_low_stock(_pool(), world.shop) == 0
    await world.conn.execute("UPDATE batches SET current_quantity = 4 WHERE id = $1", batch)
    assert await jobs.check_low_stock(_pool(), world.shop) == 1
    assert await jobs.check_low_stock(_pool(), world.shop) == 0
    assert await count() == 2


async def test_many_low_medicines_make_one_alert(world: World) -> None:
    for name in ("A", "B", "C", "D", "E"):
        await _stock(world, name, 1)
    assert await jobs.check_low_stock(_pool(), world.shop) == 5
    items = (await _alerts(world))["items"]
    assert [(n["title"], n["message"]) for n in items] == [("5 medicines are low on stock", "A, B, C and 2 more")]


async def test_daily_alerts_for_expiry_udhaar_and_refills_are_sent_once(world: World) -> None:
    for days in (20, 50, 80, 200, -5):
        await _stock(world, f"Exp{days}", 100, TODAY + timedelta(days=days))
    now = datetime.now(timezone.utc)
    customer, account = f"C-{uuid.uuid4().hex[:10]}", f"A-{uuid.uuid4().hex[:10]}"
    await world.conn.execute(
        """INSERT INTO crm_customers (id, store_id, name, honorific, whatsapp_same, reminder_language, whatsapp_consent,
                                      delivers_to_home, opening_udhaar_balance, archived, created_at, updated_at)
           VALUES ($1, $2, 'Ravi', TRUE, TRUE, 'te', TRUE, FALSE, 0, FALSE, $3, $3)""", customer, world.shop, now)
    await world.conn.execute(
        "INSERT INTO udhaar_accounts VALUES ($1, $2, $3, 50000, $4, $4)", account, world.shop, customer, now)
    await world.conn.execute(
        """INSERT INTO udhaar_transactions (id, account_id, store_id, customer_id, transaction_type, amount_paise,
                                            transaction_date, created_at, actor_id, idempotency_key)
           VALUES ($1, $2, $3, $4, 'CREDIT', 50000, $5, $6, 'x', 'k')""",
        f"U-{uuid.uuid4().hex[:10]}", account, world.shop, customer, TODAY - timedelta(days=45), now)
    await world.conn.execute(
        """INSERT INTO refills (id, store_id, customer_id, medicine_id, medicine_name, quantity, unit, repeat_days,
                                first_due_date, next_due_date, remind_offset, status, reminder_send_count,
                                delivery_count, created_at, updated_at)
           VALUES ($1, $2, $3, 'm', 'Telma 40', 1, 'strip', 30, $4, $4, 0, 'active', 0, 0, $5, $5)""",
        f"R-{uuid.uuid4().hex[:10]}", world.shop, customer, TODAY, now)

    await jobs.run_daily(_pool(), world.shop, TODAY)
    by_title = {n["title"]: n for n in (await _alerts(world))["items"]}
    assert set(by_title) == {
        "1 batch expiring within 30 days", "1 batch expiring within 60 days", "1 batch expiring within 90 days",
        "Udhaar overdue", "Refill due",
    }
    assert by_title["Udhaar overdue"]["message"] == "Ravi owes ₹500.00, pending for 45 days."
    assert by_title["Refill due"]["message"] == "Telma 40 for Ravi is due today."

    await jobs.run_daily(_pool(), world.shop, TODAY)
    assert len(await _titles(world)) == 5
    # 30 days on, each batch has moved into the next window (one alert each).
    await jobs.run_daily(_pool(), world.shop, TODAY + timedelta(days=30))
    assert (await _titles(world)).count("1 batch expiring within 30 days") == 2


async def test_paging_shop_filter_delete_and_read(world: World) -> None:
    for i in range(7):
        await service.notify(_pool(), user_id=world.owner["sub"], store_id=world.shop, title=f"n{i}", message="m")
    await service.notify(_pool(), user_id=world.owner["sub"], store_id=world.other_shop, title="other", message="m")

    first = await _alerts(world, limit=5)
    assert (len(first["items"]), first["hasMore"], len(first["shops"])) == (5, True, 2)
    second = await _alerts(world, limit=5, before=first["items"][-1]["_id"])
    assert (len(second["items"]), second["hasMore"]) == (3, False)
    assert len({n["_id"] for n in first["items"] + second["items"]}) == 8
    other = await _alerts(world, storeId=world.other_shop)
    assert [n["title"] for n in other["items"]] == ["other"]

    await world.call("POST", "/notifications/read-all", params={"storeId": world.other_shop})
    badge = (await world.call("GET", "/notifications/unread-count")).json()
    assert (badge["count"], badge["latest"]["title"]) == (7, "n6")
    assert badge["actionCount"] >= 0
    gone = first["items"][0]["_id"]
    assert (await world.call("DELETE", f"/notifications/{gone}")).status_code == 200
    assert gone not in [n["_id"] for n in (await _alerts(world))["items"]]


async def test_settings_are_kept_on_the_account_and_stop_that_kind(world: World) -> None:
    prefs = {"enabled": True, "sounds": False, "types": {"bills": False}}
    saved = await world.call("PATCH", "/users/me", json={"notificationPrefs": prefs})
    assert saved.status_code == 200, saved.text
    assert saved.json()["user"]["notificationPrefs"] == prefs
    for type_ in ("BILL", "PAYMENT"):
        await service.notify(_pool(), user_id=world.owner["sub"], title=type_, message="m", type_=type_)
    assert await _titles(world) == ["PAYMENT"]
    bad = await world.call("PATCH", "/users/me", json={"notificationPrefs": {"types": {"nonsense": False}}})
    assert bad.status_code == 422 or bad.status_code == 400


async def test_old_alerts_are_cleaned_up(world: World) -> None:
    ages = {"new": (1, True), "old read": (100, True), "old unread": (100, False), "ancient": (200, False)}
    for title, (days, read) in ages.items():
        await world.conn.execute(
            "INSERT INTO notifications (user_id, title, message, is_read, created_at) VALUES ($1, $2, 'm', $3, $4)",
            world.owner["sub"], title, read, datetime.now(timezone.utc) - timedelta(days=days))
    await jobs.clean_up(_pool())
    assert await _titles(world) == ["new", "old unread"]


def test_every_switch_is_accepted_by_the_api() -> None:
    assert set(AlertKind.__args__) == set(service.SWITCHES.values())
