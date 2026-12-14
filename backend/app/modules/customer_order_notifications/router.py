"""Customer special orders and the three WhatsApp notifications sent about them.

Flow: customer asks for out-of-stock medicines -> pharmacist orders them from a
supplier (optional ``po_ref``) -> the app sends, via WhatsApp click-to-chat,
1) order placed, 2) ETA update per medicine, 3) ready to collect (+ delays).
The backend renders a default text (preview), the pharmacist edits it, sends it
from WhatsApp, and the app records the final text here.
"""

from __future__ import annotations

import hashlib
import json
import re
from datetime import date, datetime, timedelta, timezone
from typing import Any

from fastapi import APIRouter, Depends, Header, Query

from app.modules.customer_order_notifications import templates
from app.modules.customer_order_notifications.schemas import (
    Language,
    MessageCreate,
    MessageKind,
    MessagePreviewOut,
    OrderStatus,
    SpecialOrderCollect,
    SpecialOrderCreate,
    SpecialOrderItemOut,
    SpecialOrderItemUpdate,
    SpecialOrderListOut,
    SpecialOrderMessageListOut,
    SpecialOrderMessageOut,
    SpecialOrderOut,
    SpecialOrderUpdate,
)
from app.modules.customer_order_notifications.storage import get_special_order_storage
from app.modules.customers_refills_prescriptions.dependencies import (
    ApiError,
    ensure_read,
    ensure_write,
    get_repository,
    get_store_profile,
    require_store_access,
)
from app.modules.customers_refills_prescriptions.interfaces import AuthContext, StoreProfile
from app.modules.customers_refills_prescriptions.repository import Repository

router = APIRouter(prefix="/stores/{store_id}/special-orders")

CLOSED_STATUSES = ("collected", "cancelled")
# A message may move the order forward, never backwards.
_STATUS_RANK = {"ordered": 0, "eta_shared": 1, "ready": 2, "collected": 3, "cancelled": 3}
_STATUS_AFTER_MESSAGE = {"eta_update": "eta_shared", "ready_to_collect": "ready"}
# Medicines that are finished with: handed over, or no longer wanted by the customer.
DONE_ITEM_STATUSES = ("collected", "cancelled")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _today() -> date:
    return _now().date()


def _require_key(key: str | None) -> str:
    if not key:
        raise ApiError(400, "Idempotency-Key header is required for this operation", "IDEMPOTENCY_KEY_REQUIRED")
    return key


def _valid_phone(raw_phone: str | None) -> bool:
    """Same rule as ``udhaar_credit_payments.router._valid_reminder_phone``."""
    digits = re.sub(r"[^0-9]", "", raw_phone or "")
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    return re.fullmatch(r"[6-9][0-9]{9}", digits) is not None


def _request_hash(payload: SpecialOrderCreate) -> str:
    canonical = json.dumps(payload.model_dump(mode="json"), sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


async def _load_order(storage: Any, store_id: str, order_id: str) -> dict[str, Any]:
    order = await storage.get_order(store_id, order_id)
    if order is None:
        raise ApiError(404, "Special order not found", "SPECIAL_ORDER_NOT_FOUND")
    return order


async def _load_customer(repo: Repository, store_id: str, customer_id: str) -> dict[str, Any]:
    customer = await repo.get_customer(store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    return customer


def _blocked_reason(kind: str, order: dict[str, Any], customer: dict[str, Any]) -> str | None:
    if order["status"] in CLOSED_STATUSES:
        return "ORDER_CLOSED"
    if not bool(customer.get("whatsapp_consent", False)):
        return "REMINDER_OPTED_OUT"
    if not _valid_phone(customer.get("mobile")):
        return "REMINDER_INVALID_PHONE"
    # An ETA update can report a date and/or a delay: allowed once any medicine has an
    # ETA or is marked delayed (so a single delayed medicine can be reported too).
    if kind == "eta_update" and not any(
        item["eta_days"] is not None or item["status"] == "delayed"
        for item in order["items"]
        if item["status"] not in DONE_ITEM_STATUSES
    ):
        return "NO_ETA_SET"
    if kind == "ready_to_collect" and not any(item["status"] == "verified" for item in order["items"]):
        return "NO_VERIFIED_ITEMS"
    return None


_BLOCKED_MESSAGES = {
    "ORDER_CLOSED": "This order is already collected or cancelled",
    "REMINDER_OPTED_OUT": "Customer opted out of WhatsApp reminders",
    "REMINDER_INVALID_PHONE": "Customer phone number is invalid",
    "NO_ETA_SET": "Set an ETA or mark a medicine as delayed first",
    "NO_VERIFIED_ITEMS": "Mark at least one medicine as verified first",
}


def _status_after_collect(order: dict[str, Any], remaining: list[dict[str, Any]]) -> str:
    """Order status once some medicines are handed over or cancelled.

    Nothing left: the order closes, as collected if anything was handed over, else as
    cancelled. Otherwise it stays open: "ready" while another verified medicine waits,
    else back to the ETA stage for the rest.
    """
    if not remaining:
        return "collected" if any(item["status"] == "collected" for item in order["items"]) else "cancelled"
    if any(item["status"] == "verified" for item in remaining):
        return "ready"
    return "eta_shared" if _STATUS_RANK[order["status"]] >= _STATUS_RANK["eta_shared"] else order["status"]


@router.post("", response_model=SpecialOrderOut, status_code=201)
async def create_special_order(
    payload: SpecialOrderCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    storage=Depends(get_special_order_storage),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_key(idempotency_key)
    request_hash = _request_hash(payload)
    prior = await storage.get_order_by_key(context.store_id, key)
    if prior is not None:
        if prior["request_hash"] != request_hash:
            raise ApiError(409, "Idempotency key reused for another order", "IDEMPOTENCY_KEY_REUSED")
        return prior

    customer = await _load_customer(repo, context.store_id, payload.customer_id)
    if bool(customer.get("archived", False)):
        raise ApiError(409, "Customer is archived", "CUSTOMER_ARCHIVED")

    # medicine_id is stored as an optional reference and deliberately not checked:
    # the app's wired catalogue (SeedCatalogueService) only knows 10 demo IDs, and
    # out-of-stock items are often not in the catalogue at all. medicine_name is
    # always what the messages use.
    items = [item.model_dump() for item in payload.items]

    return await storage.create_order(
        store_id=context.store_id,
        customer_id=payload.customer_id,
        po_ref=payload.po_ref,
        note=payload.note,
        items=items,
        actor_id=context.user_id,
        key=key,
        request_hash=request_hash,
        now=_now(),
    )


@router.get("", response_model=SpecialOrderListOut)
async def list_special_orders(
    status: OrderStatus | None = Query(default=None),
    customer_id: str | None = Query(default=None),
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_special_order_storage),
) -> dict[str, Any]:
    ensure_read(context)
    rows = await storage.list_orders(context.store_id, status=status, customer_id=customer_id)
    return {"items": rows}


@router.get("/{order_id}", response_model=SpecialOrderOut)
async def get_special_order(
    order_id: str,
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_special_order_storage),
) -> dict[str, Any]:
    ensure_read(context)
    return await _load_order(storage, context.store_id, order_id)


@router.patch("/{order_id}", response_model=SpecialOrderOut)
async def update_special_order(
    order_id: str,
    payload: SpecialOrderUpdate,
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_special_order_storage),
) -> dict[str, Any]:
    ensure_write(context)
    order = await _load_order(storage, context.store_id, order_id)
    changes = payload.model_dump(exclude_unset=True)
    if order["status"] in CLOSED_STATUSES:
        raise ApiError(409, _BLOCKED_MESSAGES["ORDER_CLOSED"], "ORDER_CLOSED")
    if "status" in changes:
        target = changes["status"]
        if target is None:
            changes.pop("status")
        elif target == "collected" and order["status"] != "ready":
            raise ApiError(409, "Only a ready order can be marked collected", "INVALID_STATUS_TRANSITION")
    if not changes:
        return order
    updated = await storage.update_order(context.store_id, order_id, changes, _now())
    assert updated is not None
    return updated


@router.post("/{order_id}/collect", response_model=SpecialOrderOut)
async def collect_special_order_items(
    order_id: str,
    payload: SpecialOrderCollect,
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_special_order_storage),
) -> dict[str, Any]:
    """Hand verified medicines to the customer. The order closes only when nothing is left.

    Repeating the call for medicines already collected changes nothing, so a retry is safe.
    """
    ensure_write(context)
    order = await _load_order(storage, context.store_id, order_id)
    if order["status"] in CLOSED_STATUSES:
        raise ApiError(409, _BLOCKED_MESSAGES["ORDER_CLOSED"], "ORDER_CLOSED")
    items = {item["id"]: item for item in order["items"]}
    if payload.item_ids is None:
        chosen = [item for item in order["items"] if item["status"] == "verified"]
    else:
        unknown = [item_id for item_id in payload.item_ids if item_id not in items]
        if unknown:
            raise ApiError(404, "Special order item not found", "SPECIAL_ORDER_ITEM_NOT_FOUND")
        chosen = [items[item_id] for item_id in dict.fromkeys(payload.item_ids)]
        not_ready = [item for item in chosen if item["status"] not in ("verified", "collected")]
        if not_ready:
            raise ApiError(
                409,
                "Only verified medicines can be handed over: " + ", ".join(i["medicine_name"] for i in not_ready),
                "ITEM_NOT_VERIFIED",
            )
        chosen = [item for item in chosen if item["status"] == "verified"]
        if not chosen:
            return order
    if not chosen:
        raise ApiError(409, _BLOCKED_MESSAGES["NO_VERIFIED_ITEMS"], "NO_VERIFIED_ITEMS")

    now = _now()
    for item in chosen:
        await storage.update_item(context.store_id, order_id, item["id"], {"status": "collected"}, now)
    collected_ids = {item["id"] for item in chosen}
    after = [{**item, "status": "collected"} if item["id"] in collected_ids else item for item in order["items"]]
    remaining = [item for item in after if item["status"] not in DONE_ITEM_STATUSES]
    updated = await storage.update_order(
        context.store_id, order_id, {"status": _status_after_collect({**order, "items": after}, remaining)}, now
    )
    assert updated is not None
    return updated


@router.patch("/{order_id}/items/{item_id}", response_model=SpecialOrderItemOut)
async def update_special_order_item(
    order_id: str,
    item_id: str,
    payload: SpecialOrderItemUpdate,
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_special_order_storage),
) -> dict[str, Any]:
    ensure_write(context)
    order = await _load_order(storage, context.store_id, order_id)
    if order["status"] in CLOSED_STATUSES:
        raise ApiError(409, _BLOCKED_MESSAGES["ORDER_CLOSED"], "ORDER_CLOSED")
    if any(item["id"] == item_id and item["status"] == "collected" for item in order["items"]):
        raise ApiError(409, "This medicine was already given to the customer", "ITEM_COLLECTED")
    changes = payload.model_dump(exclude_unset=True)
    if changes.get("status", "") is None:
        changes.pop("status")
    if "eta_days" in changes:
        eta_days = changes["eta_days"]
        changes["expected_date"] = None if eta_days is None else _today() + timedelta(days=eta_days)
    now = _now()
    item = await storage.update_item(context.store_id, order_id, item_id, changes, now)
    if item is None:
        raise ApiError(404, "Special order item not found", "SPECIAL_ORDER_ITEM_NOT_FOUND")
    if changes.get("status") == "cancelled":
        # Cancelling the last open medicine closes the order.
        after = [item if i["id"] == item_id else i for i in order["items"]]
        if all(i["status"] in DONE_ITEM_STATUSES for i in after):
            await storage.update_order(
                context.store_id, order_id, {"status": _status_after_collect({**order, "items": after}, [])}, now
            )
    return item


@router.get("/{order_id}/messages/{kind}/preview", response_model=MessagePreviewOut)
async def preview_special_order_message(
    order_id: str,
    kind: MessageKind,
    language: Language | None = Query(default=None),
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    storage=Depends(get_special_order_storage),
    store: StoreProfile = Depends(get_store_profile),
) -> dict[str, Any]:
    ensure_read(context)
    order = await _load_order(storage, context.store_id, order_id)
    customer = await _load_customer(repo, context.store_id, order["customer_id"])
    # Default to the customer's preferred language; the pharmacist can switch it in the app.
    # Special-order texts exist in Telugu and English; other languages get English.
    preferred = customer.get("reminder_language") or "te"
    chosen = language or (preferred if preferred in ("te", "en") else "en")
    blocked = _blocked_reason(kind, order, customer)
    text = templates.render(
        kind,
        chosen,
        customer_name=customer["name"],
        honorific=bool(customer.get("honorific", True)),
        items=order["items"],
        store_name=store.name,
        note=order["note"] if kind == "order_placed" else None,
    )
    return {
        "kind": kind,
        "language": chosen,
        "text": text,
        "recipient_mobile": customer.get("mobile"),
        "can_send": blocked is None,
        "blocked_reason": blocked,
    }


@router.post("/{order_id}/messages", response_model=SpecialOrderMessageOut, status_code=201)
async def record_special_order_message(
    order_id: str,
    payload: MessageCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    storage=Depends(get_special_order_storage),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict[str, Any]:
    """Record a message the pharmacist confirmed they sent from WhatsApp."""
    ensure_write(context)
    key = _require_key(idempotency_key)
    prior = await storage.get_message_by_key(context.store_id, key)
    if prior is not None:
        if prior["order_id"] != order_id or prior["kind"] != payload.kind or prior["message"] != payload.text:
            raise ApiError(409, "Idempotency key reused for another message", "IDEMPOTENCY_KEY_REUSED")
        return prior

    order = await _load_order(storage, context.store_id, order_id)
    customer = await _load_customer(repo, context.store_id, order["customer_id"])
    blocked = _blocked_reason(payload.kind, order, customer)
    if blocked is not None:
        raise ApiError(409, _BLOCKED_MESSAGES[blocked], blocked)

    target = _STATUS_AFTER_MESSAGE.get(payload.kind)
    new_status = target if target and _STATUS_RANK[target] > _STATUS_RANK[order["status"]] else None
    return await storage.record_message(
        store_id=context.store_id,
        order_id=order_id,
        customer_id=order["customer_id"],
        kind=payload.kind,
        language=payload.language,
        text=payload.text,
        actor_id=context.user_id,
        key=key,
        now=_now(),
        new_status=new_status,
    )


@router.get("/{order_id}/messages", response_model=SpecialOrderMessageListOut)
async def list_special_order_messages(
    order_id: str,
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_special_order_storage),
) -> dict[str, Any]:
    ensure_read(context)
    await _load_order(storage, context.store_id, order_id)
    return {"items": await storage.list_messages(context.store_id, order_id)}
