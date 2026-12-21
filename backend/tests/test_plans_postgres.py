"""Plans: the Super Admin edits them and puts shops on them; owners only see theirs.

Uses the same disposable database as test_shop_access_postgres.py.
"""

from __future__ import annotations

import os
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Any

import pytest

from tests.test_shop_access_postgres import World, anyio_backend, world  # noqa: F401

pytestmark = [
    pytest.mark.skipif(not os.getenv("BUGFIX_TEST_DSN", ""), reason="BUGFIX_TEST_DSN is not set"),
    pytest.mark.anyio,
    pytest.mark.real_sign_in,
]


def _plan(**extra: Any) -> dict[str, Any]:
    return {"name": f"Plan {uuid.uuid4().hex[:8]}", "priceInr": 299, "durationDays": 30,
            "features": ["Billing"], "maxMedicines": None, "active": True, **extra}


def _shop(**extra: Any) -> dict[str, Any]:
    return {"shopName": f"Shop {uuid.uuid4().hex[:8]}", "addressLine1": "1 Main Road", "city": "Hyderabad",
            "state": "Telangana", "postalCode": "500001", "shopPhone": "9876543210", "ownerFullName": "Ravi Kumar",
            "ownerContact": f"o{uuid.uuid4().hex[:10]}@example.test", "licenceNumber": "DL-1", **extra}


async def _add(world: World, **extra: Any) -> dict[str, Any]:
    made = await world.call("admin", "POST", "/admin/plans", json=_plan(**extra))
    assert made.status_code == 201, made.text
    return made.json()["plan"]


async def _put_on(world: World, plan: dict[str, Any], **extra: Any) -> Any:
    return await world.call("admin", "PUT", f"/admin/shops/{world.shop}/plan", json={"plan": plan["id"], **extra})


async def _add_medicine(world: World, name: str) -> Any:
    return await world.call("owner", "POST", "/inventory/items", json={
        "medicineName": name, "barcode": name, "batchNumber": "B1", "quantity": 5, "sellingPrice": 10, "expiryDate": "2030-01-31"})


async def test_only_the_admin_edits_plans(world: World) -> None:
    plan = await _add(world)
    for method, path, body in (
        ("GET", "/admin/plans", None),
        ("POST", "/admin/plans", _plan()),
        ("PUT", f"/admin/plans/{plan['id']}", _plan()),
        ("DELETE", f"/admin/plans/{plan['id']}", None),
        ("PUT", f"/admin/shops/{world.shop}/plan", {"plan": plan["id"]}),
    ):
        assert await world.status("owner", method, path, json=body) == 403, path
        assert await world.status(None, method, path, json=body) == 401, path
    # Nor through the profile, which used to accept any text.
    await world.call("owner", "PATCH", "/users/me", json={"plan": plan["id"], "fullName": "Owner"})
    assert (await world.call("owner", "GET", "/plans")).json()["currentPlan"] == "TRIAL"


async def test_changes_reach_the_owner(world: World) -> None:
    plan = await _add(world, priceInr=250)
    assert (await _put_on(world, plan)).status_code == 200
    changed = _plan(name=plan["name"], priceInr=275, features=["Billing", "Reports"], maxMedicines=50)
    assert await world.status("admin", "PUT", f"/admin/plans/{plan['id']}", json=changed) == 200

    seen = (await world.call("owner", "GET", "/plans")).json()
    assert seen["currentPlan"] == plan["id"]
    assert seen["current"]["plan"]["priceInr"] == 275
    assert seen["current"]["plan"]["features"] == ["Billing", "Reports"]
    ends = datetime.fromisoformat(seen["current"]["expiresAt"].replace("Z", "+00:00"))
    assert timedelta(days=29) < ends - datetime.now(timezone.utc) < timedelta(days=32)
    told = await world.conn.fetchval(
        "SELECT count(*) FROM notifications WHERE store_id::text = $1 AND type = 'PLAN'", world.shop)
    assert told == 1


async def test_last_day_can_be_chosen(world: World) -> None:
    plan = await _add(world)
    last = date.today() + timedelta(days=100)
    done = await _put_on(world, plan, lastDay=last.isoformat())
    # The end of that day in India.
    assert done.json()["plan"]["expiresAt"] == f"{last}T18:29:59.000Z"
    assert (await _put_on(world, plan, lastDay="2020-01-01")).status_code == 400


async def test_a_plan_in_use_or_withdrawn(world: World) -> None:
    plan = await _add(world)
    await _put_on(world, plan)
    assert await world.status("admin", "DELETE", f"/admin/plans/{plan['id']}") == 409
    off = _plan(name=plan["name"], active=False)
    assert await world.status("admin", "PUT", f"/admin/plans/{plan['id']}", json=off) == 200
    # The shop keeps it and can be renewed; nobody new gets it.
    assert (await _put_on(world, plan)).status_code == 200
    assert await world.status("admin", "PUT", f"/admin/shops/{world.other_shop}/plan", json={"plan": plan["id"]}) == 409
    assert await world.status("admin", "POST", "/admin/shops", json=_shop(plan=plan["id"])) == 409

    unused = await _add(world)
    assert await world.status("admin", "DELETE", f"/admin/plans/{unused['id']}") == 200
    assert await world.status("admin", "DELETE", "/admin/plans/TRIAL") == 409


async def test_bad_plans_are_refused(world: World) -> None:
    plan = await _add(world)
    same = await world.status("admin", "POST", "/admin/plans", json=_plan(name=plan["name"].upper()))
    assert same == 409
    for bad in ({"name": " "}, {"priceInr": -1}, {"durationDays": 0}, {"maxMedicines": 0}):
        assert await world.status("admin", "POST", "/admin/plans", json=_plan(**bad)) in (400, 422), bad


async def test_new_shop_gets_its_plan_and_language(world: World) -> None:
    plan = await _add(world)
    made = await world.call("admin", "POST", "/admin/shops", json=_shop(plan=plan["id"], preferredLanguage="te"))
    assert made.status_code == 201, made.text
    owner = made.json()["owner"]
    assert (owner["plan"], owner["language"]) == (plan["id"], "te")
    detail = (await world.call("admin", "GET", f"/admin/shops/{made.json()['shop']['_id']}")).json()
    assert detail["plan"]["plan"]["name"] == plan["name"]

    # A wrong choice saves nothing, not even the owner.
    for bad, code in (({"plan": "NOPE"}, 404), ({"preferredLanguage": "xx"}, None)):
        body = _shop(**bad)
        got = await world.status("admin", "POST", "/admin/shops", json=body)
        assert got == code if code else got in (400, 422)
        assert not await world.conn.fetchval(
            "SELECT count(*) FROM users WHERE email_normalized = $1", body["ownerContact"])
    # Older app versions send neither.
    plain = await world.call("admin", "POST", "/admin/shops", json=_shop())
    assert plain.json()["owner"]["plan"] == "TRIAL"


async def test_medicine_limit(world: World) -> None:
    await _put_on(world, await _add(world, maxMedicines=2))
    assert (await _add_medicine(world, "Dolo 650")).status_code in (200, 201)
    assert (await _add_medicine(world, "Crocin")).status_code in (200, 201)
    refused = await _add_medicine(world, "Azithral")
    assert refused.status_code == 403
    assert "2 medicines" in refused.text
    assert await world.conn.fetchval("SELECT count(*) FROM stock_products WHERE store_id = $1", world.shop) == 2

    # More stock of a medicine the shop has is always fine.
    again = await world.call("owner", "POST", "/inventory/items", json={
        "medicineName": "Crocin", "barcode": "Crocin", "batchNumber": "B2", "quantity": 5, "sellingPrice": 10, "expiryDate": "2030-01-31"})
    assert again.status_code in (200, 201)

    await _put_on(world, await _add(world, maxMedicines=3))
    assert (await _add_medicine(world, "Azithral")).status_code in (200, 201)


async def test_a_bill_over_the_limit_is_not_saved_half_way(world: World) -> None:
    from app.core.errors import ApiError
    from app.modules.stock import core as stock

    await _put_on(world, await _add(world, maxMedicines=2))
    lines = [{"product_id": f"P-{n}", "product_name": n} for n in ("A", "B", "C")]
    await stock.check_room_for(world.conn, world.shop, lines[:2])
    with pytest.raises(ApiError):
        await stock.check_room_for(world.conn, world.shop, lines)
