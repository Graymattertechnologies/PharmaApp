"""API tests for /stores/{store_id}/special-orders.

Self-contained: builds a small FastAPI app with only this router, the real
``PostgresSpecialOrderStorage`` on an in-memory SQLite database, the repo's
``InMemoryRepository`` for customers.
"""

from __future__ import annotations

from contextlib import asynccontextmanager
from datetime import date, timedelta

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy import event
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.pool import StaticPool

from app.db.models import Base, Customer
from app.modules.customer_order_notifications.models import (
    SpecialOrder,
    SpecialOrderItem,
    SpecialOrderMessage,
)
from app.modules.customer_order_notifications.router import router
from app.modules.customer_order_notifications.storage import (
    PostgresSpecialOrderStorage,
    get_special_order_storage,
)
from app.modules.customers_refills_prescriptions.dependencies import (
    ApiError,
    api_error_handler,
    get_repository,
    get_store_profile,
)
from app.modules.customers_refills_prescriptions.interfaces import StoreProfile
from app.modules.customers_refills_prescriptions.repository import InMemoryRepository

BASE = "/api/v1/stores/s1/special-orders"
TABLES = [Customer.__table__, SpecialOrder.__table__, SpecialOrderItem.__table__, SpecialOrderMessage.__table__]


def _build_app(repo: InMemoryRepository) -> FastAPI:
    @asynccontextmanager
    async def lifespan(app: FastAPI):
        engine = create_async_engine(
            "sqlite+aiosqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False},
        )

        # pysqlite/aiosqlite need this for SAVEPOINT (begin_nested) to work.
        @event.listens_for(engine.sync_engine, "connect")
        def _connect(dbapi_connection, _record):
            dbapi_connection.isolation_level = None

        @event.listens_for(engine.sync_engine, "begin")
        def _begin(connection):
            connection.exec_driver_sql("BEGIN")

        async with engine.begin() as connection:
            await connection.run_sync(lambda sync: Base.metadata.create_all(sync, tables=TABLES))
        app.state.sessionmaker = async_sessionmaker(engine, expire_on_commit=False)
        yield
        await engine.dispose()

    app = FastAPI(lifespan=lifespan)
    app.add_exception_handler(ApiError, api_error_handler)
    app.include_router(router, prefix="/api/v1")

    async def storage_override():
        async with app.state.sessionmaker() as session:
            async with session.begin():
                yield PostgresSpecialOrderStorage(session)

    app.dependency_overrides[get_special_order_storage] = storage_override
    app.dependency_overrides[get_repository] = lambda: repo
    app.dependency_overrides[get_store_profile] = lambda: StoreProfile(store_id="s1", name="Sri Sai Medicals")
    return app


@pytest.fixture
def repo():
    return InMemoryRepository()


@pytest.fixture
def client(repo):
    with TestClient(_build_app(repo)) as test_client:
        yield test_client


@pytest.fixture
def add_customer(client, repo):
    def _add(customer_id="c1", *, mobile="9876543210", consent=True, language="en", archived=False):
        doc = {
            "_id": customer_id, "store_id": "s1", "name": "Lakshmi", "honorific": True,
            "mobile": mobile, "whatsapp_same": True, "reminder_language": language,
            "whatsapp_consent": consent, "archived": archived,
            "created_at": "2026-11-01T00:00:00+00:00", "updated_at": "2026-11-01T00:00:00+00:00",
        }
        client.portal.call(repo.insert_customer, doc)
        return customer_id

    return _add


def _headers(key=None, role="owner"):
    headers = {"X-Store-Role": role, "X-User-Id": "pharmacist-1"}
    if key:
        headers["Idempotency-Key"] = key
    return headers


def _order_payload(customer_id="c1"):
    return {
        "customer_id": customer_id,
        "po_ref": "PO-000123",
        "note": "Keep aside for Lakshmi",
        "items": [
            {"medicine_id": "MED-000101", "medicine_name": "Dolo 650", "quantity": 2, "unit": "strip"},
            {"medicine_name": "Thyronorm 50", "quantity": 1, "unit": "bottle"},
        ],
    }


def _create_order(client, key="order-1", customer_id="c1"):
    response = client.post(BASE, json=_order_payload(customer_id), headers=_headers(key))
    assert response.status_code == 201, response.text
    return response.json()


def _send(client, order_id, kind, text, key):
    return client.post(
        f"{BASE}/{order_id}/messages",
        json={"kind": kind, "language": "en", "text": text},
        headers=_headers(key),
    )


# ---- create / read -------------------------------------------------------


def test_create_order_with_catalogue_and_free_text_items(client, add_customer):
    add_customer()
    order = _create_order(client)
    assert order["status"] == "ordered"
    assert order["po_ref"] == "PO-000123"
    assert order["created_by"] == "pharmacist-1"
    assert [i["medicine_name"] for i in order["items"]] == ["Dolo 650", "Thyronorm 50"]
    assert order["items"][0]["medicine_id"] == "MED-000101"
    assert order["items"][1]["medicine_id"] is None
    assert all(i["status"] == "ordered" for i in order["items"])
    assert "request_hash" not in order

    fetched = client.get(f"{BASE}/{order['id']}", headers=_headers()).json()
    assert fetched["id"] == order["id"]
    listed = client.get(BASE, headers=_headers(), params={"customer_id": "c1"}).json()["items"]
    assert [o["id"] for o in listed] == [order["id"]]


def test_create_is_idempotent_and_rejects_key_reuse(client, add_customer):
    add_customer()
    first = _create_order(client, key="same-key")
    replay = client.post(BASE, json=_order_payload(), headers=_headers("same-key"))
    assert replay.status_code == 201
    assert replay.json()["id"] == first["id"]
    assert len(client.get(BASE, headers=_headers()).json()["items"]) == 1

    other = _order_payload()
    other["items"][0]["quantity"] = 5
    reused = client.post(BASE, json=other, headers=_headers("same-key"))
    assert reused.status_code == 409
    assert reused.json()["code"] == "IDEMPOTENCY_KEY_REUSED"


def test_create_requires_idempotency_key(client, add_customer):
    add_customer()
    response = client.post(BASE, json=_order_payload(), headers=_headers())
    assert response.status_code == 400
    assert response.json()["code"] == "IDEMPOTENCY_KEY_REQUIRED"


def test_create_rejects_unknown_or_archived_customer_and_stores_any_medicine_id(client, add_customer):
    missing = client.post(BASE, json=_order_payload("nobody"), headers=_headers("k1"))
    assert missing.status_code == 404
    assert missing.json()["code"] == "CUSTOMER_NOT_FOUND"

    add_customer("archived", archived=True)
    archived = client.post(BASE, json=_order_payload("archived"), headers=_headers("k2"))
    assert archived.status_code == 409
    assert archived.json()["code"] == "CUSTOMER_ARCHIVED"

    add_customer()
    payload = _order_payload()
    payload["items"][0]["medicine_id"] = "MED-999999"  # not in any catalogue: stored as-is
    accepted = client.post(BASE, json=payload, headers=_headers("k3"))
    assert accepted.status_code == 201
    assert accepted.json()["items"][0]["medicine_id"] == "MED-999999"


def test_create_validates_items(client, add_customer):
    add_customer()
    empty = client.post(BASE, json={"customer_id": "c1", "items": []}, headers=_headers("v1"))
    assert empty.status_code == 422
    bad_qty = _order_payload()
    bad_qty["items"][0]["quantity"] = 0
    assert client.post(BASE, json=bad_qty, headers=_headers("v2")).status_code == 422


def test_unknown_order_is_404(client):
    response = client.get(f"{BASE}/missing", headers=_headers())
    assert response.status_code == 404
    assert response.json()["code"] == "SPECIAL_ORDER_NOT_FOUND"


def test_read_only_role_cannot_write(client, add_customer):
    add_customer()
    response = client.post(BASE, json=_order_payload(), headers=_headers("ro", role="staff"))
    assert response.status_code == 403
    assert response.json()["code"] == "FORBIDDEN"
    assert client.get(BASE, headers=_headers(role="staff")).status_code == 200


# ---- items / ETA ----------------------------------------------------------


def test_item_eta_sets_expected_date_and_can_be_cleared(client, add_customer):
    add_customer()
    order = _create_order(client)
    item_id = order["items"][1]["id"]
    url = f"{BASE}/{order['id']}/items/{item_id}"

    updated = client.patch(url, json={"eta_days": 4}, headers=_headers()).json()
    assert updated["eta_days"] == 4
    assert updated["expected_date"] == (date.today() + timedelta(days=4)).isoformat()

    delayed = client.patch(url, json={"status": "delayed", "delay_note": "Supplier short"}, headers=_headers()).json()
    assert delayed["status"] == "delayed"
    assert delayed["eta_days"] == 4  # untouched fields keep their values

    cleared = client.patch(url, json={"eta_days": None}, headers=_headers()).json()
    assert cleared["eta_days"] is None and cleared["expected_date"] is None

    missing = client.patch(f"{BASE}/{order['id']}/items/nope", json={"eta_days": 1}, headers=_headers())
    assert missing.status_code == 404
    assert client.patch(url, json={"eta_days": 400}, headers=_headers()).status_code == 422


# ---- previews --------------------------------------------------------------


def test_preview_uses_customer_language_and_reports_blockers(client, add_customer):
    add_customer(language="te")  # customer prefers Telugu -> message starts in Telugu
    order = _create_order(client)

    placed = client.get(f"{BASE}/{order['id']}/messages/order_placed/preview", headers=_headers()).json()
    assert placed["language"] == "te"
    assert placed["text"].startswith("నమస్తే")
    english = client.get(
        f"{BASE}/{order['id']}/messages/order_placed/preview", headers=_headers(), params={"language": "en"}
    ).json()
    assert english["language"] == "en" and english["text"].startswith("Namaste Lakshmi garu,")
    assert placed["can_send"] is True
    assert placed["recipient_mobile"] == "9876543210"
    assert "Dolo 650 × 2 strip" in placed["text"]
    assert "Keep aside for Lakshmi" in placed["text"]
    assert placed["text"].endswith("— Sri Sai Medicals")

    eta = client.get(
        f"{BASE}/{order['id']}/messages/eta_update/preview", headers=_headers(), params={"language": "en"}
    ).json()
    assert eta["language"] == "en"
    assert eta["can_send"] is False and eta["blocked_reason"] == "NO_ETA_SET"

    ready = client.get(f"{BASE}/{order['id']}/messages/ready_to_collect/preview", headers=_headers()).json()
    assert ready["blocked_reason"] == "NO_VERIFIED_ITEMS"

    bad_kind = client.get(f"{BASE}/{order['id']}/messages/hello/preview", headers=_headers())
    assert bad_kind.status_code == 422


def test_single_delayed_medicine_can_be_reported_in_eta_update(client, add_customer):
    add_customer()
    response = client.post(
        BASE,
        json={"customer_id": "c1", "items": [{"medicine_name": "Thyronorm 50", "quantity": 1, "unit": "bottle"}]},
        headers=_headers("single-delayed"),
    )
    order = response.json()
    item_id = order["items"][0]["id"]
    preview_url = f"{BASE}/{order['id']}/messages/eta_update/preview"

    # Not delayed and no ETA yet: nothing to report.
    assert client.get(preview_url, headers=_headers()).json()["blocked_reason"] == "NO_ETA_SET"

    # Marked delayed (no new date yet): the ETA update can now be sent and explains the delay.
    client.patch(
        f"{BASE}/{order['id']}/items/{item_id}",
        json={"status": "delayed", "delay_note": "Supplier is out of stock"},
        headers=_headers(),
    )
    preview = client.get(preview_url, headers=_headers()).json()
    assert preview["can_send"] is True
    assert ("Thyronorm 50 × 1 bottle: Sorry, this medicine is delayed (Supplier is out of stock). "
            "We will share the new date with you soon.") in preview["text"]

    sent = _send(client, order["id"], "eta_update", preview["text"], "single-delayed-msg")
    assert sent.status_code == 201
    assert client.get(f"{BASE}/{order['id']}", headers=_headers()).json()["status"] == "eta_shared"

    # Later a new date is known: the next ETA update shows it with the delay.
    client.patch(f"{BASE}/{order['id']}/items/{item_id}", json={"eta_days": 4}, headers=_headers())
    again = client.get(preview_url, headers=_headers()).json()["text"]
    assert "Sorry, this medicine is delayed (Supplier is out of stock). It is now expected in 4 days" in again


def test_opted_out_or_invalid_phone_cannot_be_messaged(client, add_customer):
    add_customer("optout", consent=False)
    add_customer("badphone", mobile="12345")
    opted = _create_order(client, key="o1", customer_id="optout")
    bad = _create_order(client, key="o2", customer_id="badphone")

    preview = client.get(f"{BASE}/{opted['id']}/messages/order_placed/preview", headers=_headers()).json()
    assert preview["blocked_reason"] == "REMINDER_OPTED_OUT"

    blocked = _send(client, opted["id"], "order_placed", "hi", "m1")
    assert blocked.status_code == 409 and blocked.json()["code"] == "REMINDER_OPTED_OUT"
    invalid = _send(client, bad["id"], "order_placed", "hi", "m2")
    assert invalid.status_code == 409 and invalid.json()["code"] == "REMINDER_INVALID_PHONE"


# ---- full flow --------------------------------------------------------------


def test_full_notification_flow_advances_status(client, add_customer):
    add_customer()
    order = _create_order(client)
    order_id = order["id"]
    dolo, thyro = (item["id"] for item in order["items"])

    placed = _send(client, order_id, "order_placed", "Edited: we ordered your medicines", "msg-1")
    assert placed.status_code == 201, placed.text
    assert placed.json()["message"] == "Edited: we ordered your medicines"
    assert placed.json()["status"] == "sent_manual"
    assert placed.json()["sent_by"] == "pharmacist-1"
    assert client.get(f"{BASE}/{order_id}", headers=_headers()).json()["status"] == "ordered"

    blocked_eta = _send(client, order_id, "eta_update", "eta", "msg-2")
    assert blocked_eta.status_code == 409 and blocked_eta.json()["code"] == "NO_ETA_SET"

    client.patch(f"{BASE}/{order_id}/items/{dolo}", json={"eta_days": 2}, headers=_headers())
    client.patch(f"{BASE}/{order_id}/items/{thyro}", json={"eta_days": 6}, headers=_headers())
    preview = client.get(f"{BASE}/{order_id}/messages/eta_update/preview", headers=_headers()).json()
    assert "Dolo 650 × 2 strip: Expected to arrive in 2 days" in preview["text"]
    assert "Thyronorm 50 × 1 bottle: Expected to arrive in 6 days" in preview["text"]
    assert _send(client, order_id, "eta_update", preview["text"], "msg-3").status_code == 201
    assert client.get(f"{BASE}/{order_id}", headers=_headers()).json()["status"] == "eta_shared"

    client.patch(f"{BASE}/{order_id}/items/{dolo}", json={"status": "verified"}, headers=_headers())
    client.patch(
        f"{BASE}/{order_id}/items/{thyro}",
        json={"status": "delayed", "eta_days": 3, "delay_note": "Supplier out of stock"},
        headers=_headers(),
    )
    ready_preview = client.get(f"{BASE}/{order_id}/messages/ready_to_collect/preview", headers=_headers()).json()
    assert ready_preview["can_send"] is True
    assert "Dolo 650 × 2 strip" in ready_preview["text"]
    assert "Thyronorm 50 × 1 bottle: Sorry, this medicine is delayed (Supplier out of stock). It is now expected in 3 days" in ready_preview["text"]
    assert "Supplier out of stock" in ready_preview["text"]
    assert _send(client, order_id, "ready_to_collect", ready_preview["text"], "msg-4").status_code == 201

    current = client.get(f"{BASE}/{order_id}", headers=_headers()).json()
    assert current["status"] == "ready"
    assert current["last_message_kind"] == "ready_to_collect"

    # A later ETA message must not move the order backwards.
    assert _send(client, order_id, "eta_update", "new eta", "msg-5").status_code == 201
    assert client.get(f"{BASE}/{order_id}", headers=_headers()).json()["status"] == "ready"

    history = client.get(f"{BASE}/{order_id}/messages", headers=_headers()).json()["items"]
    assert len(history) == 4
    assert {m["kind"] for m in history} == {"order_placed", "eta_update", "ready_to_collect"}

    collected = client.patch(f"{BASE}/{order_id}", json={"status": "collected"}, headers=_headers())
    assert collected.status_code == 200 and collected.json()["status"] == "collected"
    closed = _send(client, order_id, "order_placed", "again", "msg-6")
    assert closed.status_code == 409 and closed.json()["code"] == "ORDER_CLOSED"
    locked = client.patch(f"{BASE}/{order_id}/items/{dolo}", json={"eta_days": 1}, headers=_headers())
    assert locked.status_code == 409


def test_message_replay_is_idempotent_and_key_reuse_rejected(client, add_customer):
    add_customer()
    order = _create_order(client)
    first = _send(client, order["id"], "order_placed", "hello", "dup")
    replay = _send(client, order["id"], "order_placed", "hello", "dup")
    assert replay.status_code == 201 and replay.json()["id"] == first.json()["id"]
    reused = _send(client, order["id"], "order_placed", "different text", "dup")
    assert reused.status_code == 409 and reused.json()["code"] == "IDEMPOTENCY_KEY_REUSED"
    assert len(client.get(f"{BASE}/{order['id']}/messages", headers=_headers()).json()["items"]) == 1


def test_storage_duplicate_key_race_returns_existing_or_conflicts(client):
    """Bypass the router pre-check to exercise the SAVEPOINT + IntegrityError path."""
    from datetime import datetime, timezone

    async def scenario():
        now = datetime.now(timezone.utc)
        items = [{"medicine_id": None, "medicine_name": "Dolo 650", "quantity": 1, "unit": "strip"}]
        common = dict(store_id="s1", customer_id="c1", po_ref=None, note=None, items=items,
                      actor_id="u", key="race", now=now)
        async with client.app.state.sessionmaker() as session:
            async with session.begin():
                storage = PostgresSpecialOrderStorage(session)
                first = await storage.create_order(request_hash="h1", **common)
                same = await storage.create_order(request_hash="h1", **common)
                assert same["id"] == first["id"]
                with pytest.raises(ApiError) as conflict:
                    await storage.create_order(request_hash="h2", **common)
                assert conflict.value.code == "IDEMPOTENCY_KEY_REUSED"

                kwargs = dict(store_id="s1", order_id=first["id"], customer_id="c1", kind="order_placed",
                              language="en", actor_id="u", key="msg-race", now=now, new_status=None)
                message = await storage.record_message(text="hi", **kwargs)
                again = await storage.record_message(text="hi", **kwargs)
                assert again["id"] == message["id"]
                with pytest.raises(ApiError):
                    await storage.record_message(text="other", **kwargs)
                assert len(await storage.list_messages("s1", first["id"])) == 1

    client.portal.call(scenario)


def test_status_transitions(client, add_customer):
    add_customer()
    order = _create_order(client)
    early = client.patch(f"{BASE}/{order['id']}", json={"status": "collected"}, headers=_headers())
    assert early.status_code == 409 and early.json()["code"] == "INVALID_STATUS_TRANSITION"

    edited = client.patch(f"{BASE}/{order['id']}", json={"po_ref": "PO-9"}, headers=_headers()).json()
    assert edited["po_ref"] == "PO-9" and edited["note"] == "Keep aside for Lakshmi"

    cancelled = client.patch(f"{BASE}/{order['id']}", json={"status": "cancelled"}, headers=_headers())
    assert cancelled.json()["status"] == "cancelled"
    again = client.patch(f"{BASE}/{order['id']}", json={"note": "x"}, headers=_headers())
    assert again.status_code == 409 and again.json()["code"] == "ORDER_CLOSED"
    by_status = client.get(BASE, headers=_headers(), params={"status": "cancelled"}).json()["items"]
    assert [o["id"] for o in by_status] == [order["id"]]


# ---- handing over part of an order ---------------------------------------


def _item_patch(client, order_id, item_id, body):
    response = client.patch(f"{BASE}/{order_id}/items/{item_id}", json=body, headers=_headers())
    assert response.status_code == 200, response.text
    return response.json()


def test_collect_ready_medicine_keeps_delayed_one_open(client, add_customer):
    add_customer()
    order = _create_order(client)
    dolo, thyro = order["items"]
    _item_patch(client, order["id"], dolo["id"], {"status": "verified"})
    _item_patch(client, order["id"], thyro["id"], {"status": "delayed", "eta_days": 13, "delay_note": "Supplier out"})
    assert _send(client, order["id"], "ready_to_collect", "Dolo ready", "msg-ready").status_code == 201

    partial = client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers())
    assert partial.status_code == 200, partial.text
    body = partial.json()
    assert body["status"] == "eta_shared"  # still open for the delayed medicine
    statuses = {i["medicine_name"]: i for i in body["items"]}
    assert statuses["Dolo 650"]["status"] == "collected"
    assert statuses["Thyronorm 50"]["status"] == "delayed"
    assert statuses["Thyronorm 50"]["eta_days"] == 13 and statuses["Thyronorm 50"]["expected_date"]

    # Retrying the same hand-over is harmless; a collected medicine can no longer be edited.
    again = client.post(f"{BASE}/{order['id']}/collect", json={"item_ids": [dolo["id"]]}, headers=_headers())
    assert again.status_code == 200 and again.json()["status"] == "eta_shared"
    locked = client.patch(f"{BASE}/{order['id']}/items/{dolo['id']}", json={"status": "ordered"}, headers=_headers())
    assert locked.status_code == 409 and locked.json()["code"] == "ITEM_COLLECTED"
    direct = client.patch(f"{BASE}/{order['id']}/items/{thyro['id']}", json={"status": "collected"}, headers=_headers())
    assert direct.status_code == 422

    # The next messages only talk about what is still to come.
    eta = client.get(f"{BASE}/{order['id']}/messages/eta_update/preview", headers=_headers()).json()
    assert eta["can_send"] and "Thyronorm 50" in eta["text"] and "Dolo 650" not in eta["text"]

    # Nothing verified is left, so there is nothing to hand over yet.
    empty = client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers())
    assert empty.status_code == 409 and empty.json()["code"] == "NO_VERIFIED_ITEMS"
    early = client.post(f"{BASE}/{order['id']}/collect", json={"item_ids": [thyro["id"]]}, headers=_headers())
    assert early.status_code == 409 and early.json()["code"] == "ITEM_NOT_VERIFIED"

    # When the last medicine arrives and is handed over, the order closes.
    _item_patch(client, order["id"], thyro["id"], {"status": "verified"})
    ready = client.get(f"{BASE}/{order['id']}/messages/ready_to_collect/preview", headers=_headers()).json()
    assert "Thyronorm 50" in ready["text"] and "Dolo 650" not in ready["text"]
    closed = client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers()).json()
    assert closed["status"] == "collected"
    assert {i["status"] for i in closed["items"]} == {"collected"}


def test_collect_everything_at_once_closes_order(client, add_customer):
    add_customer()
    order = _create_order(client)
    for item in order["items"]:
        _item_patch(client, order["id"], item["id"], {"status": "verified"})
    closed = client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers())
    assert closed.json()["status"] == "collected"
    after = client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers())
    assert after.status_code == 409 and after.json()["code"] == "ORDER_CLOSED"
    unknown_order = _create_order(client, key="order-2")
    missing = client.post(f"{BASE}/{unknown_order['id']}/collect", json={"item_ids": ["nope"]}, headers=_headers())
    assert missing.status_code == 404
    read_only = client.post(f"{BASE}/{unknown_order['id']}/collect", json={}, headers=_headers(role="viewer"))
    assert read_only.status_code == 403


# ---- cancelling one medicine ---------------------------------------------


def test_cancelled_medicine_is_left_out_and_order_stays_open(client, add_customer):
    add_customer()
    order = _create_order(client)
    dolo, thyro = order["items"]
    cancelled = _item_patch(client, order["id"], thyro["id"], {"status": "cancelled"})
    assert cancelled["status"] == "cancelled"
    still_open = client.get(f"{BASE}/{order['id']}", headers=_headers()).json()
    assert still_open["status"] == "ordered"

    placed = client.get(f"{BASE}/{order['id']}/messages/order_placed/preview", headers=_headers()).json()
    assert "Dolo 650" in placed["text"] and "Thyronorm 50" not in placed["text"]
    _item_patch(client, order["id"], dolo["id"], {"eta_days": 2})
    eta = client.get(f"{BASE}/{order['id']}/messages/eta_update/preview", headers=_headers()).json()
    assert "Dolo 650" in eta["text"] and "Thyronorm 50" not in eta["text"]

    # A cancelled medicine can be put back (cancelled by mistake) and cannot be handed over.
    refused = client.post(f"{BASE}/{order['id']}/collect", json={"item_ids": [thyro["id"]]}, headers=_headers())
    assert refused.status_code == 409 and refused.json()["code"] == "ITEM_NOT_VERIFIED"

    # Handing over the only medicine left closes the order as collected.
    _item_patch(client, order["id"], dolo["id"], {"status": "verified"})
    closed = client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers()).json()
    assert closed["status"] == "collected"
    assert {i["medicine_name"]: i["status"] for i in closed["items"]} == {
        "Dolo 650": "collected",
        "Thyronorm 50": "cancelled",
    }


def test_cancelling_the_last_open_medicine_closes_the_order(client, add_customer):
    add_customer()
    # After one medicine was handed over: closes as collected.
    order = _create_order(client)
    dolo, thyro = order["items"]
    _item_patch(client, order["id"], dolo["id"], {"status": "verified"})
    client.post(f"{BASE}/{order['id']}/collect", json={}, headers=_headers())
    _item_patch(client, order["id"], thyro["id"], {"status": "cancelled"})
    assert client.get(f"{BASE}/{order['id']}", headers=_headers()).json()["status"] == "collected"

    # Every medicine cancelled: the order is cancelled.
    other = _create_order(client, key="order-2")
    for item in other["items"]:
        _item_patch(client, other["id"], item["id"], {"status": "cancelled"})
    assert client.get(f"{BASE}/{other['id']}", headers=_headers()).json()["status"] == "cancelled"

    # Put back by mistake on an open order: the medicine is on the order again.
    third = _create_order(client, key="order-3")
    first = third["items"][0]
    _item_patch(client, third["id"], first["id"], {"status": "cancelled"})
    restored = _item_patch(client, third["id"], first["id"], {"status": "ordered"})
    assert restored["status"] == "ordered"
