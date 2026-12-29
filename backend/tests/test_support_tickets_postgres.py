"""Support tickets between a shop owner and the Super Admin, on a real database.

Uses the same disposable database as test_bugfixes_dec15_postgres.py.
"""

from __future__ import annotations

import os
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

import pytest

from tests.test_bugfixes_dec15_postgres import World, anyio_backend, world  # noqa: F401

pytestmark = [
    pytest.mark.skipif(not os.getenv("BUGFIX_TEST_DSN", ""), reason="BUGFIX_TEST_DSN is not set"),
    pytest.mark.anyio,
]


async def _open_ticket(world: World, **extra: Any) -> dict[str, Any]:
    world.sign_in(world.owner)
    made = await world.call("POST", "/tickets", json={
        "subject": "Bill total wrong", "description": "Off by 1", "category": "BUG", "priority": "HIGH",
        "clientRequestId": str(uuid.uuid4()), **extra,
    })
    assert made.status_code == 201, made.text
    return made.json()


async def _admin(world: World, method: str, ticket: dict[str, Any], path: str = "", **kwargs: Any) -> Any:
    world.sign_in(world.admin)
    return await world.call(method, f"/admin/tickets/{ticket['id']}{path}", **kwargs)


async def _shop(world: World, method: str, ticket: dict[str, Any], path: str = "", **kwargs: Any) -> Any:
    world.sign_in(world.owner)
    return await world.call(method, f"/tickets/{ticket['id']}{path}", **kwargs)


async def _alerts(world: World, user: dict[str, Any]) -> list[str]:
    world.sign_in(user)
    return [n["title"] for n in (await world.call("GET", "/notifications")).json()["items"]]


async def test_both_sides_see_each_message_and_are_alerted(world: World) -> None:
    ticket = await _open_ticket(world)
    number = ticket["ticketNumber"]
    assert f"{number}: new ticket" in await _alerts(world, world.admin)

    assert (await _admin(world, "POST", ticket, "/messages", json={"body": "Which bill?"})).status_code == 200
    assert f"{number}: support replied" in await _alerts(world, world.owner)
    seen = (await _shop(world, "GET", ticket)).json()
    assert seen["status"] == "IN_PROGRESS"  # an answered ticket is no longer just "open"
    assert "Which bill?" in [e["body"] for e in seen["events"]]

    await _shop(world, "POST", ticket, "/messages", json={"body": "Bill 1045"})
    assert f"{number}: the shop replied" in await _alerts(world, world.admin)
    admin_view = (await _admin(world, "GET", ticket)).json()
    assert "Bill 1045" in [e["body"] for e in admin_view["events"]]
    assert admin_view["shop"]["name"] == "Bugfix Shop"


async def test_waiting_work_shows_in_action_required_for_each_side(world: World) -> None:
    async def steps(user: dict[str, Any]) -> dict[str, Any]:
        world.sign_in(user)
        return {i["key"]: i for i in (await world.call("GET", "/notifications/action-required")).json()["items"]}

    await world.conn.execute("UPDATE users SET owner_store_id = $1 WHERE id = $2", world.shop, world.owner["sub"])
    ticket = await _open_ticket(world)
    before = (await steps(world.admin))["open_issues"]
    assert (before["count"] >= 1, before["route"]) == (True, "/admin-issues")
    assert "ticket_reply" not in await steps(world.owner)

    await _admin(world, "PATCH", ticket, "/status", json={"status": "WAITING_FOR_USER"})
    after = (await steps(world.admin)).get("open_issues", {"count": 0})
    assert after["count"] == before["count"] - 1
    assert (await steps(world.owner))["ticket_reply"]["route"] == "/support"


async def test_shop_reply_reopens_a_resolved_ticket_for_14_days(world: World) -> None:
    ticket = await _open_ticket(world)
    await _admin(world, "PATCH", ticket, "/status", json={"status": "RESOLVED", "note": "Fixed rounding"})
    seen = (await _shop(world, "GET", ticket)).json()
    assert (seen["status"], seen["canReply"]) == ("RESOLVED", True)
    reopened = (await _shop(world, "POST", ticket, "/messages", json={"body": "Still wrong"})).json()
    assert (reopened["status"], reopened["resolvedAt"]) == ("OPEN", None)

    await _admin(world, "PATCH", ticket, "/status", json={"status": "RESOLVED", "note": "Fixed again"})
    await world.conn.execute(
        "UPDATE tickets SET resolved_at = $1 WHERE id = $2", datetime.now(timezone.utc) - timedelta(days=15), ticket["id"]
    )
    assert (await _shop(world, "GET", ticket)).json()["canReply"] is False
    assert (await _shop(world, "POST", ticket, "/messages", json={"body": "Late"})).status_code == 409


async def test_staff_only_changes_stay_with_support_and_say_what_changed(world: World) -> None:
    ticket = await _open_ticket(world)
    await _admin(world, "PATCH", ticket, "/assignee", json={"assigneeUserId": world.admin["sub"]})
    changed = (await _admin(world, "PATCH", ticket, "/priority", json={"priority": "CRITICAL"})).json()
    meta = {e["type"]: e["meta"] for e in changed["events"]}
    assert meta["ASSIGNMENT"] == {"from": None, "to": world.admin["sub"]}
    assert meta["PRIORITY_CHANGE"] == {"from": "HIGH", "to": "CRITICAL"}
    assert [e["type"] for e in (await _shop(world, "GET", ticket)).json()["events"]] == ["CREATED"]
    not_staff = await _admin(world, "PATCH", ticket, "/assignee", json={"assigneeUserId": world.owner["sub"]})
    assert not_staff.status_code == 400


async def test_a_retried_message_is_saved_once(world: World) -> None:
    ticket = await _open_ticket(world)
    for send, text in ((_admin, "From support"), (_shop, "From shop")):
        body = {"body": text, "clientRequestId": str(uuid.uuid4())}
        for _ in range(2):
            detail = await send(world, "POST", ticket, "/messages", json=body)
            assert detail.status_code == 200, detail.text
        assert [e["body"] for e in detail.json()["events"]].count(text) == 1


async def test_only_allowed_changes_are_accepted(world: World) -> None:
    ticket = await _open_ticket(world)
    assert (await _shop(world, "PATCH", ticket, "/status", json={"status": "RESOLVED"})).status_code == 409
    assert (await _shop(world, "POST", ticket, "/messages", json={"body": "  "})).status_code == 400
    assert (await _admin(world, "PATCH", ticket, "/status", json={"status": "NONSENSE"})).status_code == 409
    assert (await _admin(world, "PATCH", ticket, "/priority", json={"priority": "NONSENSE"})).status_code == 400
    assert (await _admin(world, "PATCH", ticket, "/status", json={"status": "CLOSED"})).status_code == 200
    assert (await _admin(world, "PATCH", ticket, "/status", json={"status": "OPEN"})).status_code == 409
    world.sign_in(world.owner)
    assert (await world.call("POST", "/tickets", json={"subject": "x", "priority": "NONSENSE"})).status_code == 400


async def test_shop_opens_files_it_can_see_but_not_those_on_internal_notes(world: World) -> None:
    ticket = await _open_ticket(world)
    ids = {}
    for internal in (True, False):
        file = await _admin(world, "POST", ticket, "/attachments", files={"file": (f"{internal}.pdf", b"%PDF", "")})
        assert (file.status_code, file.json()["contentType"]) == (201, "application/pdf")
        ids[internal] = file.json()["id"]
        await _admin(world, "POST", ticket, "/messages", json={"body": "See file", "internal": internal, "attachmentIds": [ids[internal]]})
    assert (await _shop(world, "GET", ticket, f"/attachments/{ids[False]}")).content == b"%PDF"
    assert (await _shop(world, "GET", ticket, f"/attachments/{ids[True]}")).status_code == 404
    world.sign_in(world.other_owner)
    assert (await world.call("GET", f"/tickets/{ticket['id']}/attachments/{ids[False]}")).status_code == 404
    bad = await _admin(world, "POST", ticket, "/attachments", files={"file": ("run.exe", b"x", "image/png")})
    assert bad.status_code == 415


async def test_old_tickets_are_copied_once_with_their_history_and_numbers(world: World) -> None:
    from app.db.postgres import get_pg_connection
    from scripts.copy_old_tickets import copy_old_tickets

    if not await world.conn.fetchval("SELECT to_regclass('support_tickets')"):
        pytest.skip("this database never had the first version of tickets")
    old = str(uuid.uuid4())
    await world.conn.execute(
        """INSERT INTO support_tickets (id, ticket_number, store_id, created_by_user_id, client_request_id, subject, description)
           VALUES ($1, 'TKT-900001', $2, $3, $4, 'Old one', 'From before')""",
        old, world.shop, world.owner["sub"], str(uuid.uuid4()),
    )
    for kind, body in (("CREATED", None), ("MESSAGE", "first"), ("MESSAGE", "second")):
        await world.conn.execute(
            """INSERT INTO support_ticket_events (ticket_id, type, author_user_id, author_role, body, created_at)
               VALUES ($1, $2, $3, 'USER', $4, '2026-11-11')""",
            old, kind, world.owner["sub"], body,
        )
    try:
        pool = await get_pg_connection()
        assert "TKT-900001" in await copy_old_tickets(pool, apply=False)
        assert (await _shop(world, "GET", {"id": old})).status_code == 404  # only looked
        assert "TKT-900001" in await copy_old_tickets(pool, apply=True)
        assert await copy_old_tickets(pool, apply=True) == []
        seen = (await _shop(world, "GET", {"id": old})).json()
        assert [e["body"] for e in seen["events"]] == [None, "first", "second"]
        assert int((await _open_ticket(world))["ticketNumber"].split("-")[1]) > 900001
    finally:
        await world.conn.execute("DELETE FROM support_tickets WHERE id = $1", old)


async def test_support_replies_show_as_new_until_the_shop_opens_the_ticket(world: World) -> None:
    ticket = await _open_ticket(world)

    async def shop_list() -> dict[str, Any]:
        world.sign_in(world.owner)
        rows = (await world.call("GET", "/tickets")).json()["tickets"]
        return next(r for r in rows if r["id"] == ticket["id"])

    async def count() -> int:
        world.sign_in(world.owner)
        return (await world.call("GET", "/tickets/unread-count")).json()["count"]

    before = await count()
    assert (await shop_list())["unread"] is False  # the shop's own message is not "new"

    await _admin(world, "POST", ticket, "/messages", json={"body": "Which bill?"})
    await _admin(world, "POST", ticket, "/messages", json={"body": "Note", "internal": True})
    assert (await shop_list())["unread"] is True
    assert await count() == before + 1

    opened = (await _shop(world, "GET", ticket)).json()
    support = [e for e in opened["events"] if e["authorRole"] == "SUPPORT" and e["type"] == "MESSAGE"]
    assert [e["body"] for e in support] == ["Which bill?"]  # the internal note stays hidden
    assert support[0]["authorName"]
    assert (await shop_list())["unread"] is False
    assert await count() == before


async def test_shop_can_send_a_photo_with_or_without_words(world: World) -> None:
    ticket = await _open_ticket(world)
    world.sign_in(world.owner)
    photo = (await world.call("POST", "/tickets/attachments", files={"file": ("screen.png", b"\x89PNG", "")})).json()

    sent = await _shop(world, "POST", ticket, "/messages", json={"body": "", "attachmentIds": [photo["id"]]})
    assert sent.status_code == 200, sent.text
    last = sent.json()["events"][-1]
    assert (last["type"], last["body"], last["attachmentIds"]) == ("MESSAGE", None, [photo["id"]])
    assert photo["id"] in [a["id"] for a in sent.json()["attachments"]]
    assert (await _shop(world, "GET", ticket, f"/attachments/{photo['id']}")).content == b"\x89PNG"
    assert photo["id"] in [a["id"] for a in (await _admin(world, "GET", ticket)).json()["attachments"]]

    empty = await _shop(world, "POST", ticket, "/messages", json={"body": "  "})
    assert empty.status_code == 400
