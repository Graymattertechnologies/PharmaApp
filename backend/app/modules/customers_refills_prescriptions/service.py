from __future__ import annotations

import hashlib
import json
from datetime import date, datetime, timedelta, timezone
from typing import Any
from uuid import uuid4

from app.modules.customers_refills_prescriptions import domain
from app.modules.customers_refills_prescriptions import prescription_storage
from app.modules.customers_refills_prescriptions.dependencies import ApiError, ensure_read, ensure_write
from app.modules.customers_refills_prescriptions.interfaces import (
    AuthContext,
    CatalogueService,
    NotificationService,
    StoreProfile,
    UdhaarService,
)
from app.modules.customers_refills_prescriptions.repository import Repository
from app.modules.customers_refills_prescriptions.schemas import CustomerCreate, CustomerUpdate, RefillCreate
from app.modules.customers_refills_prescriptions.templates import REFILL_READY_TEMPLATE_ID, render_refill_ready


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _now_iso() -> str:
    return utcnow().isoformat()


def _hash(payload: Any) -> str:
    if hasattr(payload, "model_dump"):
        data = payload.model_dump(mode="json")
    else:
        data = payload
    canonical = json.dumps(data, sort_keys=True, default=str, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


async def _cached_idempotent(
    repo: Repository, store_id: str, scope: str, key: str | None, request_hash: str
) -> dict[str, Any] | None:
    if not key:
        return None
    existing = await repo.get_idempotent(store_id, scope, key)
    if existing is None:
        return None
    if existing.get("request_hash") != request_hash:
        raise ApiError(409, "Idempotency key reused with a different request", "IDEMPOTENCY_KEY_REUSED")
    return existing.get("response")


async def _store_idempotent(
    repo: Repository, store_id: str, scope: str, key: str | None, request_hash: str, response: dict[str, Any]
) -> None:
    if not key:
        return
    await repo.save_idempotent(
        {
            "_id": uuid4().hex,
            "store_id": store_id,
            "scope": scope,
            "key": key,
            "request_hash": request_hash,
            "response": response,
            "created_at": _now_iso(),
            "updated_at": _now_iso(),
        }
    )


def _require_idempotency_key(key: str | None) -> str:
    if not key:
        raise ApiError(400, "Idempotency-Key header is required for this operation", "IDEMPOTENCY_KEY_REQUIRED")
    return key


def _compose_address(
    address: str | None,
    house_no: str | None,
    street_area: str | None,
    village_town: str | None,
    city: str | None,
    pin_code: str | None,
) -> str | None:
    if address and address.strip():
        return address.strip()[:240]
    parts = [p.strip() for p in (house_no, street_area, village_town, city) if p and p.strip()]
    joined = ", ".join(parts)
    if pin_code and pin_code.strip():
        joined = f"{joined} - {pin_code.strip()}" if joined else pin_code.strip()
    return joined[:240] if joined else None


def _customer_out(doc: dict[str, Any], balance: float) -> dict[str, Any]:
    return {
        "id": doc["_id"],
        "name": doc["name"],
        "honorific": doc["honorific"],
        "mobile_masked": domain.mask_mobile(doc.get("mobile")),
        "mobile": doc.get("mobile"),
        "whatsapp_same": doc["whatsapp_same"],
        "reminder_language": doc["reminder_language"],
        "whatsapp_consent": doc["whatsapp_consent"],
        "delivers_to_home": doc["delivers_to_home"],
        "address": doc.get("address"),
        "house_no": doc.get("house_no"),
        "street_area": doc.get("street_area"),
        "village_town": doc.get("village_town"),
        "city": doc.get("city"),
        "pin_code": doc.get("pin_code"),
        "landmark": doc.get("landmark"),
        "notes": doc.get("notes"),
        "opening_udhaar_balance": doc["opening_udhaar_balance"],
        "outstanding_balance": balance,
        "archived": bool(doc.get("archived", False)),
        "created_at": doc["created_at"],
        "updated_at": doc["updated_at"],
    }


def _refill_out(doc: dict[str, Any], customer_name: str) -> dict[str, Any]:
    return {
        "id": doc["_id"],
        "customer_id": doc["customer_id"],
        "customer_name": customer_name,
        "medicine_id": doc["medicine_id"],
        "medicine_name": doc["medicine_name"],
        "quantity": doc["quantity"],
        "unit": doc["unit"],
        "repeat_days": doc["repeat_days"],
        "first_due_date": doc["first_due_date"],
        "next_due_date": doc["next_due_date"],
        "remind_offset": doc["remind_offset"],
        "status": doc["status"],
        "reminder_send_count": doc.get("reminder_send_count", 0),
        "reminder_last_sent_at": doc.get("reminder_last_sent_at"),
        "reminder_next_send_at": doc.get("reminder_next_send_at"),
        "delivery_count": doc.get("delivery_count", 0),
        "created_at": doc["created_at"],
        "updated_at": doc["updated_at"],
    }


async def create_customer(
    repo: Repository,
    udhaar: UdhaarService,
    context: AuthContext,
    payload: CustomerCreate,
    idempotency_key: str | None,
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    request_hash = _hash(payload)
    cached = await _cached_idempotent(repo, context.store_id, "customers.create", key, request_hash)
    if cached is not None:
        return cached

    mobile = domain.normalize_mobile(payload.mobile)
    if not domain.is_valid_mobile(mobile):
        raise ApiError(422, "Mobile must be 10 digits starting with 6-9", "INVALID_MOBILE")
    if mobile is not None:
        existing = await repo.find_customer_by_mobile(context.store_id, mobile)
        if existing is not None:
            raise ApiError(
                409,
                f"This mobile number is already saved for {existing['name']}",
                "DUPLICATE_MOBILE",
            )

    now = _now_iso()
    customer_id = uuid4().hex

    # Write the opening Udhaar balance through Module 9 BEFORE persisting the
    # customer. If the ledger is unavailable this raises without leaving an
    # orphaned customer row behind, keeping customer creation atomic.
    if payload.opening_udhaar_balance > 0:
        await udhaar.create_opening_balance(
            store_id=context.store_id,
            customer_id=customer_id,
            amount=float(payload.opening_udhaar_balance),
            actor_id=context.user_id,
            idempotency_key=f"{key}:opening-balance",
        )

    doc = {
        "_id": customer_id,
        "store_id": context.store_id,
        "name": payload.name.strip(),
        "honorific": payload.honorific,
        "mobile": mobile,
        "whatsapp_same": payload.whatsapp_same if mobile else False,
        "reminder_language": payload.reminder_language,
        "whatsapp_consent": payload.whatsapp_consent if mobile else False,
        "delivers_to_home": payload.delivers_to_home,
        "address": _compose_address(
            payload.address,
            payload.house_no,
            payload.street_area,
            payload.village_town,
            payload.city,
            payload.pin_code,
        ),
        "house_no": payload.house_no.strip() if payload.house_no else None,
        "street_area": payload.street_area.strip() if payload.street_area else None,
        "village_town": payload.village_town.strip() if payload.village_town else None,
        "city": payload.city.strip() if payload.city else None,
        "pin_code": payload.pin_code.strip() if payload.pin_code else None,
        "landmark": payload.landmark,
        "notes": payload.notes,
        "opening_udhaar_balance": float(payload.opening_udhaar_balance),
        "archived": False,
        "archived_at": None,
        "created_at": now,
        "updated_at": now,
    }
    await repo.insert_customer(doc)

    balance = await udhaar.get_outstanding_balance(context.store_id, doc["_id"])
    response = _customer_out(doc, balance)
    await _store_idempotent(repo, context.store_id, "customers.create", key, request_hash, response)
    return response


async def get_customer(
    repo: Repository, udhaar: UdhaarService, context: AuthContext, customer_id: str
) -> dict[str, Any]:
    ensure_read(context)
    doc = await repo.get_customer(context.store_id, customer_id)
    if doc is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    balance = await udhaar.get_outstanding_balance(context.store_id, customer_id)
    return _customer_out(doc, balance)


async def update_customer(
    repo: Repository,
    udhaar: UdhaarService,
    context: AuthContext,
    customer_id: str,
    payload: CustomerUpdate,
) -> dict[str, Any]:
    ensure_write(context)
    doc = await repo.get_customer(context.store_id, customer_id)
    if doc is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")

    updates: dict[str, Any] = {}
    fields = payload.model_dump(exclude_unset=True)
    if "mobile" in fields:
        mobile = domain.normalize_mobile(fields["mobile"])
        if not domain.is_valid_mobile(mobile):
            raise ApiError(422, "Mobile must be 10 digits starting with 6-9", "INVALID_MOBILE")
        if mobile is not None and mobile != doc.get("mobile"):
            existing = await repo.find_customer_by_mobile(context.store_id, mobile)
            if existing is not None and existing["_id"] != customer_id:
                raise ApiError(
                    409,
                    f"This mobile number is already saved for {existing['name']}",
                    "DUPLICATE_MOBILE",
                )
        updates["mobile"] = mobile
    for field in (
        "name",
        "honorific",
        "whatsapp_same",
        "reminder_language",
        "whatsapp_consent",
        "delivers_to_home",
        "address",
        "house_no",
        "street_area",
        "village_town",
        "city",
        "pin_code",
        "landmark",
        "notes",
    ):
        if field in fields:
            updates[field] = fields[field]
    if any(k in fields for k in ("house_no", "street_area", "village_town", "city", "pin_code")) and "address" not in fields:
        updates["address"] = _compose_address(
            None,
            updates.get("house_no", existing.get("house_no")),
            updates.get("street_area", existing.get("street_area")),
            updates.get("village_town", existing.get("village_town")),
            updates.get("city", existing.get("city")),
            updates.get("pin_code", existing.get("pin_code")),
        )
    if "name" in updates and updates["name"] is not None:
        updates["name"] = updates["name"].strip()

    effective_mobile = updates.get("mobile", doc.get("mobile"))
    if not effective_mobile:
        updates["whatsapp_same"] = False
        updates["whatsapp_consent"] = False

    updates["updated_at"] = _now_iso()
    updated = await repo.update_customer(context.store_id, customer_id, updates)
    if updated is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    balance = await udhaar.get_outstanding_balance(context.store_id, customer_id)
    return _customer_out(updated, balance)


async def archive_customer(
    repo: Repository, udhaar: UdhaarService, context: AuthContext, customer_id: str
) -> dict[str, Any]:
    """Soft-delete a customer: hide from lists, stop reminders, keep all records.

    Idempotent: archiving an already-archived customer is a no-op that returns the
    current state. Active refills are stopped so no further reminders are sent;
    the refills and their history are retained and can be re-activated if the
    customer is restored.
    """
    ensure_write(context)
    doc = await repo.get_customer(context.store_id, customer_id)
    if doc is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")

    if not doc.get("archived"):
        now = _now_iso()
        updated = await repo.update_customer(
            context.store_id,
            customer_id,
            {"archived": True, "archived_at": now, "updated_at": now},
        )
        if updated is not None:
            doc = updated
        for refill in await repo.list_refills(context.store_id, customer_id):
            if refill.get("status") == domain.STATUS_ACTIVE:
                await repo.update_refill(
                    context.store_id, refill["_id"], {"status": domain.STATUS_STOPPED, "updated_at": now}
                )

    balance = await udhaar.get_outstanding_balance(context.store_id, customer_id)
    return _customer_out(doc, balance)


async def restore_customer(
    repo: Repository, udhaar: UdhaarService, context: AuthContext, customer_id: str
) -> dict[str, Any]:
    """Undo an archive. Refills stay stopped until the user re-activates them."""
    ensure_write(context)
    doc = await repo.get_customer(context.store_id, customer_id)
    if doc is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")

    if doc.get("archived"):
        now = _now_iso()
        updated = await repo.update_customer(
            context.store_id,
            customer_id,
            {"archived": False, "archived_at": None, "updated_at": now},
        )
        if updated is not None:
            doc = updated

    balance = await udhaar.get_outstanding_balance(context.store_id, customer_id)
    return _customer_out(doc, balance)


async def list_customers(
    repo: Repository,
    udhaar: UdhaarService,
    context: AuthContext,
    search: str | None,
    filter_name: str,
) -> dict[str, Any]:
    ensure_read(context)
    if filter_name not in ("all", "refill_due", "owes"):
        raise ApiError(422, "filter must be one of all, refill_due, owes", "INVALID_FILTER")

    customers = await repo.list_customers(context.store_id, search)
    refills = await repo.list_refills(context.store_id)
    grouped: dict[str, list[dict[str, Any]]] = {}
    for refill in refills:
        if refill["status"] == domain.STATUS_ACTIVE:
            grouped.setdefault(refill["customer_id"], []).append(refill)

    today = utcnow().date()
    items: list[dict[str, Any]] = []
    counts = {"all": 0, "refill_due": 0, "owes": 0}
    for doc in customers:
        active = grouped.get(doc["_id"], [])
        next_due = min((date.fromisoformat(r["next_due_date"]) for r in active), default=None)
        balance = await udhaar.get_outstanding_balance(context.store_id, doc["_id"])
        status = "none" if next_due is None else domain.due_bucket(next_due, today)
        medicines = [r["medicine_name"] for r in active]
        item = {
            "id": doc["_id"],
            "name": doc["name"],
            "honorific": doc["honorific"],
            "mobile_masked": domain.mask_mobile(doc.get("mobile")),
            "reminder_language": doc["reminder_language"],
            "whatsapp_consent": doc["whatsapp_consent"],
            "outstanding_balance": balance,
            "address": doc.get("address"),
            "house_no": doc.get("house_no"),
            "street_area": doc.get("street_area"),
            "village_town": doc.get("village_town"),
            "city": doc.get("city"),
            "pin_code": doc.get("pin_code"),
            "next_due_date": next_due,
            "refill_status": status,
            "medicines": medicines,
        }
        counts["all"] += 1
        if next_due is not None and next_due <= today:
            counts["refill_due"] += 1
        if balance > 0:
            counts["owes"] += 1
        items.append(item)

    if filter_name == "refill_due":
        items = [i for i in items if i["next_due_date"] is not None and i["next_due_date"] <= today]
    elif filter_name == "owes":
        items = [i for i in items if i["outstanding_balance"] > 0]

    return {"items": items, "counts": counts}


async def create_refill(
    repo: Repository,
    catalogue: CatalogueService,
    context: AuthContext,
    customer_id: str,
    payload: RefillCreate,
    idempotency_key: str | None,
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    if payload.remind_offset not in domain.REMIND_OFFSETS:
        raise ApiError(422, "remind_offset must be 0 (due day) or 3 (three days before)", "INVALID_REMIND_OFFSET")

    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")

    request_hash = _hash({"customer_id": customer_id, **payload.model_dump(mode="json")})
    cached = await _cached_idempotent(repo, context.store_id, "refills.create", key, request_hash)
    if cached is not None:
        return cached

    medicine = await catalogue.get_medicine(context.store_id, payload.medicine_id)
    if medicine is None:
        raise ApiError(404, "Medicine not found in catalogue", "MEDICINE_NOT_FOUND")

    now_dt = utcnow()
    now = now_dt.isoformat()
    unit = payload.unit or medicine.unit
    next_send = domain.first_send_at(payload.first_due_date, payload.remind_offset, now_dt)
    doc = {
        "_id": uuid4().hex,
        "store_id": context.store_id,
        "customer_id": customer_id,
        "medicine_id": medicine.medicine_id,
        "medicine_name": medicine.name,
        "quantity": float(payload.quantity),
        "unit": unit,
        "repeat_days": payload.repeat_days,
        "first_due_date": payload.first_due_date.isoformat(),
        "next_due_date": payload.first_due_date.isoformat(),
        "remind_offset": payload.remind_offset,
        "status": domain.STATUS_ACTIVE,
        "reminder_send_count": 0,
        "reminder_last_sent_at": None,
        "reminder_next_send_at": next_send.isoformat(),
        "delivery_count": 0,
        "last_delivered_at": None,
        "created_at": now,
        "updated_at": now,
    }
    await repo.insert_refill(doc)
    response = _refill_out(doc, customer["name"])
    await _store_idempotent(repo, context.store_id, "refills.create", key, request_hash, response)
    return response


async def list_customer_refills(repo: Repository, context: AuthContext, customer_id: str) -> list[dict[str, Any]]:
    ensure_read(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    refills = await repo.list_refills(context.store_id, customer_id)
    return [_refill_out(r, customer["name"]) for r in refills]


async def get_refill(repo: Repository, context: AuthContext, refill_id: str) -> dict[str, Any]:
    ensure_read(context)
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    customer = await repo.get_customer(context.store_id, refill["customer_id"])
    return _refill_out(refill, customer["name"] if customer else "")


async def list_due_refills(
    repo: Repository, context: AuthContext, bucket: str, customer_id: str | None = None
) -> list[dict[str, Any]]:
    ensure_read(context)
    if bucket not in ("due", "today", "late", "this_week", "delivered"):
        raise ApiError(422, "bucket must be one of due, today, late, this_week, delivered", "INVALID_BUCKET")

    refills = await repo.list_refills(context.store_id, customer_id)
    today = utcnow().date()
    results: list[dict[str, Any]] = []
    for refill in refills:
        customer = await repo.get_customer(context.store_id, refill["customer_id"])
        customer_name = customer["name"] if customer else ""
        honorific = customer["honorific"] if customer else True
        due = date.fromisoformat(refill["next_due_date"])
        status = domain.due_bucket(due, today)
        base = _refill_out(refill, customer_name)
        base["customer_honorific"] = honorific
        base["due_status"] = status
        if bucket == "delivered":
            if refill.get("last_delivered_at"):
                results.append(base)
            continue
        if refill["status"] != domain.STATUS_ACTIVE:
            continue
        reminder_date = due - timedelta(days=int(refill.get("remind_offset", 0)))
        if bucket == "due" and reminder_date <= today:
            results.append(base)
        elif bucket == "today" and status == "today":
            results.append(base)
        elif bucket == "late" and status == "late":
            results.append(base)
        elif bucket == "this_week" and status == "this_week":
            results.append(base)
    return results


async def mark_delivered(
    repo: Repository,
    context: AuthContext,
    refill_id: str,
    idempotency_key: str | None,
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")

    request_hash = _hash({"refill_id": refill_id})
    cached = await _cached_idempotent(repo, context.store_id, "refills.delivered", key, request_hash)
    if cached is not None:
        return cached
    if refill.get("status") == domain.STATUS_DELIVERED:
        customer = await repo.get_customer(context.store_id, refill["customer_id"])
        response = _refill_out(refill, customer["name"] if customer else "")
        await _store_idempotent(
            repo, context.store_id, "refills.delivered", key, request_hash, response
        )
        return response

    now_dt = utcnow()
    today = now_dt.astimezone(domain.IST).date()
    new_due = domain.add_days(today, refill["repeat_days"])
    next_send = domain.first_send_at(new_due, refill["remind_offset"], now_dt)
    updates = {
        "status": domain.STATUS_DELIVERED,
        "delivery_count": refill.get("delivery_count", 0) + 1,
        "last_delivered_at": now_dt.isoformat(),
        "reminder_next_send_at": None,
        "updated_at": now_dt.isoformat(),
    }
    updated = await repo.update_refill(context.store_id, refill_id, updates)
    if updated is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    next_refill = {
        key: value
        for key, value in refill.items()
        if key not in {"_id", "last_delivered_at"}
    }
    next_refill.update({
        "_id": uuid4().hex,
        "first_due_date": new_due.isoformat(),
        "next_due_date": new_due.isoformat(),
        "status": domain.STATUS_ACTIVE,
        "reminder_send_count": 0,
        "reminder_last_sent_at": None,
        "reminder_next_send_at": next_send.isoformat(),
        "delivery_count": 0,
        "last_delivered_at": None,
        "created_at": now_dt.isoformat(),
        "updated_at": now_dt.isoformat(),
    })
    await repo.insert_refill(next_refill)
    customer = await repo.get_customer(context.store_id, refill["customer_id"])
    response = _refill_out(updated, customer["name"] if customer else "")
    await _store_idempotent(repo, context.store_id, "refills.delivered", key, request_hash, response)
    return response


async def stop_refill(
    repo: Repository,
    context: AuthContext,
    refill_id: str,
    idempotency_key: str | None,
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    request_hash = _hash({"refill_id": refill_id, "action": "stop"})
    cached = await _cached_idempotent(
        repo, context.store_id, "refills.stop", key, request_hash
    )
    if cached is not None:
        return cached
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    updated = await repo.update_refill(
        context.store_id,
        refill_id,
        {"status": domain.STATUS_STOPPED, "updated_at": _now_iso()},
    )
    if updated is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    customer = await repo.get_customer(context.store_id, refill["customer_id"])
    response = _refill_out(updated, customer["name"] if customer else "")
    await _store_idempotent(
        repo, context.store_id, "refills.stop", key, request_hash, response
    )
    return response


async def send_reminder_now(
    repo: Repository,
    notifications: NotificationService,
    profile: StoreProfile,
    context: AuthContext,
    refill_id: str,
    idempotency_key: str | None,
) -> dict[str, Any]:
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")

    request_hash = _hash({"refill_id": refill_id, "action": "send-now"})
    cached = await _cached_idempotent(repo, context.store_id, "refills.send_now", key, request_hash)
    if cached is not None:
        return cached

    customer = await repo.get_customer(context.store_id, refill["customer_id"])
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    if not customer.get("mobile") or not customer.get("whatsapp_consent"):
        raise ApiError(400, "Customer has not consented to WhatsApp reminders", "REMINDER_NOT_ALLOWED")

    language = customer.get("reminder_language", profile.default_language)
    message = render_refill_ready(
        language,
        customer_name=customer["name"],
        honorific=customer["honorific"],
        medicine_name=refill["medicine_name"],
        store_name=profile.name,
    )
    now_dt = utcnow()
    delivery = await notifications.deliver(
        store_id=context.store_id,
        template_id=REFILL_READY_TEMPLATE_ID,
        recipient_mobile=customer["mobile"],
        language=language,
        payload={"text": message, "medicine_name": refill["medicine_name"]},
        idempotency_key=key,
    )

    event = {
        "_id": uuid4().hex,
        "store_id": context.store_id,
        "refill_id": refill_id,
        "customer_id": customer["_id"],
        "channel": "whatsapp",
        "language": language,
        "message": message,
        "message_id": delivery.message_id,
        "status": delivery.status,
        "sent_at": now_dt.isoformat(),
        "created_at": now_dt.isoformat(),
        "updated_at": now_dt.isoformat(),
    }
    await repo.insert_reminder_event(event)
    next_send = domain.next_daily_send_at(now_dt)
    await repo.update_refill(
        context.store_id,
        refill_id,
        {
            "reminder_send_count": refill.get("reminder_send_count", 0) + 1,
            "reminder_last_sent_at": now_dt.isoformat(),
            "reminder_next_send_at": next_send.isoformat(),
            "updated_at": now_dt.isoformat(),
        },
    )
    reminder = {
        "id": event["_id"],
        "refill_id": refill_id,
        "sent_at": event["sent_at"],
        "channel": "whatsapp",
        "language": language,
        "message_id": delivery.message_id,
        "status": delivery.status,
    }
    response = {"status": "sent", "detail": None, "refill": None, "reminder": reminder}
    await _store_idempotent(repo, context.store_id, "refills.send_now", key, request_hash, response)
    return response


async def record_manual_reminder(
    repo: Repository, context: AuthContext, refill_id: str, idempotency_key: str | None,
    language: str, reminder_time: str = "10:00",
) -> dict[str, Any]:
    """Record a reminder staff confirmed sending from WhatsApp click-to-chat."""
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    request_hash = _hash({"refill_id": refill_id, "action": "manual-sent",
        "language": language, "reminder_time": reminder_time})
    cached = await _cached_idempotent(repo, context.store_id, "refills.manual_sent", key, request_hash)
    if cached is not None:
        return cached
    customer = await repo.get_customer(context.store_id, refill["customer_id"])
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    now_dt = utcnow()
    event = {
        "_id": uuid4().hex, "store_id": context.store_id, "refill_id": refill_id,
        "customer_id": customer["_id"], "channel": "whatsapp", "language": language,
        "message": None, "message_id": None, "status": "sent_manual",
        "sent_at": now_dt.isoformat(), "created_at": now_dt.isoformat(),
        "updated_at": now_dt.isoformat(), "idempotency_key": key,
    }
    await repo.insert_reminder_event(event)
    count = refill.get("reminder_send_count", 0) + 1
    hour_text, minute_text = reminder_time.split(":", maxsplit=1)
    tomorrow = now_dt.astimezone(domain.IST).date() + timedelta(days=1)
    next_send = datetime.combine(tomorrow,
        datetime.min.time().replace(hour=int(hour_text), minute=int(minute_text)),
        tzinfo=domain.IST).astimezone(timezone.utc)
    await repo.update_refill(context.store_id, refill_id, {
        "reminder_send_count": count, "reminder_last_sent_at": now_dt.isoformat(),
        "reminder_next_send_at": next_send.isoformat(), "updated_at": now_dt.isoformat(),
    })
    reminder = {"id": event["_id"], "refill_id": refill_id, "sent_at": event["sent_at"],
        "channel": "whatsapp", "language": language, "message_id": None, "status": "sent_manual"}
    response = {"status": "recorded", "detail": None, "refill": None, "reminder": reminder}
    await _store_idempotent(repo, context.store_id, "refills.manual_sent", key, request_hash, response)
    return response


async def record_manual_customer_reminder(
    repo: Repository,
    context: AuthContext,
    customer_id: str,
    refill_ids: list[str],
    idempotency_key: str | None,
    language: str,
    reminder_time: str = "10:00",
) -> dict[str, Any]:
    """Record one click-to-chat confirmation for a customer and all due refills."""
    ensure_write(context)
    key = _require_idempotency_key(idempotency_key)
    unique_refill_ids = list(dict.fromkeys(refill_ids))
    if not unique_refill_ids:
        raise ApiError(422, "At least one refill is required", "REFILLS_REQUIRED")
    request_hash = _hash({
        "customer_id": customer_id,
        "refill_ids": sorted(unique_refill_ids),
        "language": language,
        "reminder_time": reminder_time,
    })
    cached = await _cached_idempotent(
        repo, context.store_id, "customers.manual_reminder", key, request_hash
    )
    if cached is not None:
        return cached

    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    if not customer.get("whatsapp_consent"):
        raise ApiError(403, "Customer has not consented to WhatsApp reminders", "REMINDER_NOT_ALLOWED")
    if not customer.get("mobile") or not domain.is_valid_mobile(customer.get("mobile")):
        raise ApiError(422, "Customer phone number is invalid", "INVALID_MOBILE")

    refills: list[dict[str, Any]] = []
    for refill_id in unique_refill_ids:
        refill = await repo.get_refill(context.store_id, refill_id)
        if refill is None or refill.get("customer_id") != customer_id:
            raise ApiError(404, "Refill not found for this customer", "REFILL_NOT_FOUND")
        if refill.get("status") != domain.STATUS_ACTIVE:
            raise ApiError(409, "Only active refills can be confirmed", "REFILL_NOT_ACTIVE")
        refills.append(refill)

    now_dt = utcnow()
    now = now_dt.isoformat()
    log = {
        "_id": uuid4().hex,
        "store_id": context.store_id,
        "customer_id": customer_id,
        "refill_ids": unique_refill_ids,
        "language": language,
        "sent_at": now,
        "idempotency_key": key,
        "created_at": now,
        "updated_at": now,
    }
    await repo.insert_reminder_log(log)
    hour_text, minute_text = reminder_time.split(":", maxsplit=1)
    tomorrow = now_dt.astimezone(domain.IST).date() + timedelta(days=1)
    next_send = datetime.combine(
        tomorrow,
        datetime.min.time().replace(hour=int(hour_text), minute=int(minute_text)),
        tzinfo=domain.IST,
    ).astimezone(timezone.utc)
    for refill in refills:
        event = {
            "_id": uuid4().hex,
            "store_id": context.store_id,
            "refill_id": refill["_id"],
            "customer_id": customer_id,
            "channel": "whatsapp",
            "language": language,
            "message": None,
            "message_id": None,
            "status": "sent_manual",
            "sent_at": now,
            "idempotency_key": key,
            "created_at": now,
            "updated_at": now,
        }
        await repo.insert_reminder_event(event)
        await repo.update_refill(context.store_id, refill["_id"], {
            "reminder_send_count": refill.get("reminder_send_count", 0) + 1,
            "reminder_last_sent_at": now,
            "reminder_next_send_at": next_send.isoformat(),
            "updated_at": now,
        })
    response = {
        "id": log["_id"],
        "customer_id": customer_id,
        "refill_ids": unique_refill_ids,
        "language": language,
        "sent_at": now,
        "idempotency_key": key,
    }
    await _store_idempotent(
        repo, context.store_id, "customers.manual_reminder", key, request_hash, response
    )
    return response


async def log_call(
    repo: Repository, context: AuthContext, refill_id: str
) -> dict[str, Any]:
    ensure_write(context)
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    now = _now_iso()
    event = {
        "_id": uuid4().hex,
        "store_id": context.store_id,
        "refill_id": refill_id,
        "customer_id": refill["customer_id"],
        "channel": "call",
        "language": "te",
        "message": None,
        "message_id": None,
        "status": "logged",
        "sent_at": now,
        "created_at": now,
        "updated_at": now,
    }
    await repo.insert_reminder_event(event)
    return {"status": "logged", "detail": "Call recorded", "refill": None, "reminder": None}


async def list_reminders(repo: Repository, context: AuthContext, refill_id: str) -> list[dict[str, Any]]:
    ensure_read(context)
    refill = await repo.get_refill(context.store_id, refill_id)
    if refill is None:
        raise ApiError(404, "Refill not found", "REFILL_NOT_FOUND")
    events = await repo.list_reminder_events(context.store_id, refill_id)
    return [
        {
            "id": e["_id"],
            "refill_id": e["refill_id"],
            "sent_at": e["sent_at"],
            "channel": e["channel"],
            "language": e["language"],
            "message_id": e.get("message_id"),
            "status": e["status"],
        }
        for e in events
    ]


async def create_prescription(
    repo: Repository, context: AuthContext, customer_id: str, notes: str | None
) -> dict[str, Any]:
    ensure_write(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    now = _now_iso()
    doc = {
        "_id": uuid4().hex,
        "store_id": context.store_id,
        "customer_id": customer_id,
        "notes": notes,
        "photo_ref": None,
        "status": "phase2_stub",
        "photo_upload_enabled": False,
        "created_at": now,
        "updated_at": now,
    }
    await repo.insert_prescription(doc)
    return {
        "id": doc["_id"],
        "customer_id": customer_id,
        "notes": notes,
        "photo_ref": None,
        "photo_upload_enabled": False,
        "status": "phase2_stub",
        "created_at": now,
        "updated_at": now,
    }


async def list_prescriptions(repo: Repository, context: AuthContext, customer_id: str) -> list[dict[str, Any]]:
    ensure_read(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    docs = await repo.list_prescriptions(context.store_id, customer_id)
    return [
        {
            "id": d["_id"],
            "customer_id": d["customer_id"],
            "notes": d.get("notes"),
            "photo_ref": d.get("photo_ref"),
            "photo_upload_enabled": bool(d.get("photo_ref") or d.get("photo_upload_enabled")),
            "status": d["status"],
            "created_at": d["created_at"],
            "updated_at": d["updated_at"],
        }
        for d in docs
    ]


async def save_prescription_photo(
    repo: Repository, context: AuthContext, customer_id: str, photo_ref: str
) -> dict[str, Any]:
    ensure_write(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    now = _now_iso()
    doc = {
        "_id": uuid4().hex,
        "store_id": context.store_id,
        "customer_id": customer_id,
        "notes": None,
        "photo_ref": photo_ref,
        "photo_upload_enabled": True,
        "status": "uploaded",
        "created_at": now,
        "updated_at": now,
    }
    saved = await repo.save_prescription_photo(doc)
    return {
        "id": saved["_id"],
        "customer_id": customer_id,
        "notes": saved.get("notes"),
        "photo_ref": saved.get("photo_ref"),
        "photo_upload_enabled": True,
        "status": saved["status"],
        "created_at": saved["created_at"],
        "updated_at": saved["updated_at"],
    }


async def get_prescription_photo(
    repo: Repository, context: AuthContext, customer_id: str
) -> str:
    ensure_read(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    docs = await repo.list_prescriptions(context.store_id, customer_id)
    with_photo = [doc for doc in docs if doc.get("photo_ref")]
    if not with_photo:
        raise ApiError(404, "Prescription not found", "PRESCRIPTION_NOT_FOUND")
    latest = max(with_photo, key=lambda doc: doc.get("updated_at", doc.get("created_at", "")))
    return latest["photo_ref"]


async def delete_prescription(
    repo: Repository, context: AuthContext, customer_id: str, prescription_id: str
) -> None:
    ensure_write(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    docs = await repo.list_prescriptions(context.store_id, customer_id)
    target = next((doc for doc in docs if doc.get("_id") == prescription_id), None)
    if target is None:
        raise ApiError(404, "Prescription not found", "PRESCRIPTION_NOT_FOUND")
    photo_ref = target.get("photo_ref")
    photo_data = None
    if photo_ref:
        try:
            photo_data, _ = await prescription_storage.read_photo(
                context.store_id, customer_id, photo_ref
            )
        except FileNotFoundError:
            pass
        await prescription_storage.delete_photo(context.store_id, customer_id, photo_ref)
    try:
        deleted = await repo.delete_prescription(context.store_id, customer_id, prescription_id)
    except Exception:
        if photo_ref and photo_data is not None:
            await prescription_storage.restore_photo(context.store_id, customer_id, photo_ref, photo_data)
        raise
    if deleted is None:
        if photo_ref and photo_data is not None:
            await prescription_storage.restore_photo(context.store_id, customer_id, photo_ref, photo_data)
        raise ApiError(404, "Prescription not found", "PRESCRIPTION_NOT_FOUND")
