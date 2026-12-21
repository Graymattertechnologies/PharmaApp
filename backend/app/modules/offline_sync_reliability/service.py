"""Service layer for Module 12: Offline Sync, Integration & Reliability."""

from __future__ import annotations

from datetime import datetime, timezone
import json
import logging
from pathlib import Path
import time
from typing import Any
import uuid

from app.core.errors import ApiError

logger = logging.getLogger("pharmacy.m12")

BASE_DIR = Path(__file__).resolve().parent
CATALOGS_DIR = BASE_DIR / "src" / "translations" / "catalogs"
TOURS_DIR = BASE_DIR / "src" / "product-tour" / "tours"

DEFAULT_GUIDANCE = {
    "degraded": "Some actions may be slow. Your changes are saved and sync automatically.",
    "unavailable": "This module can't be reached right now. Work that needs it waits safely; nothing is lost.",
}

MODULE_CATALOG: list[dict[str, Any]] = [
    {
        "key": "inventory",
        "label": "Inventory",
        "scope": "store",
        "connected": True,
        "guidance": {
            "degraded": "Stock updates are delayed. Movements are saved and applied in order; don't record them twice.",
            "unavailable": "Stock can't be updated on the server. Movements queue on this device and sync when restored.",
        },
    },
    {
        "key": "sales",
        "label": "Sales",
        "scope": "store",
        "connected": True,
        "guidance": {
            "degraded": "Sales are confirming slowly. Each sale has a fixed ID, so retries never create a duplicate.",
            "unavailable": "Sales can't be confirmed right now. Bills stay pending until the server accepts them.",
        },
    },
    {
        "key": "payments",
        "label": "Payments",
        "scope": "global",
        "connected": False,
        "guidance": {
            "degraded": "Confirmations are delayed. Payments stay pending until the provider confirms. Do not take the payment again.",
            "unavailable": "Payments can't be confirmed. Record the payment intent; it is settled only after the provider confirms.",
        },
    },
    {
        "key": "procurement",
        "label": "Procurement",
        "scope": "store",
        "connected": True,
        "guidance": DEFAULT_GUIDANCE,
    },
    {
        "key": "customers",
        "label": "Customers",
        "scope": "store",
        "connected": True,
        "guidance": DEFAULT_GUIDANCE,
    },
    {
        "key": "notifications",
        "label": "Notifications / WhatsApp",
        "scope": "store",
        "connected": True,
        "guidance": {
            "degraded": "Messages are sending slowly. Each message has an ID, so customers won't get duplicates.",
            "unavailable": "Notifications queue on the server and send when restored.",
        },
    },
    {
        "key": "sync",
        "label": "Offline sync",
        "scope": "store",
        "connected": True,
        "guidance": {
            "degraded": "Some changes are taking longer than usual to sync. They are saved and retry automatically.",
            "unavailable": "Sync is paused on the server. Changes stay saved on your devices.",
        },
    },
    {
        "key": "database",
        "label": "Server database",
        "scope": "global",
        "connected": True,
        "guidance": {
            "degraded": "The server is responding slowly. Changes are saved and retry automatically.",
            "unavailable": "The server can't store changes right now. Everything stays queued on your device.",
        },
    },
]

# In-memory state for fast runtime operation in dev/test alongside PostgreSQL
_SYNC_OPERATIONS: dict[tuple[str, str], dict[str, Any]] = {}
_IDEMPOTENCY_RECORDS: dict[tuple[str, str, str], dict[str, Any]] = {}
_SYNC_CHANGES: dict[str, list[dict[str, Any]]] = {}
_USER_LANGUAGES: dict[str, dict[str, Any]] = {}
_TOUR_PROGRESS: dict[tuple[str, str], dict[str, Any]] = {}


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


# ---------------------------------------------------------------------------
# Integration Health
# ---------------------------------------------------------------------------


# What each module needs from the database to work. A module without an entry
# (and without "connected") is reported as not connected.
_HEALTH_QUERY = {
    "inventory": "SELECT 1 FROM stock_balances LIMIT 1",
    "sales": "SELECT 1 FROM bills LIMIT 1",
    "procurement": "SELECT 1 FROM app_documents WHERE collection = 'suppliers' LIMIT 1",
    "customers": "SELECT 1 FROM customers LIMIT 1",
    "notifications": "SELECT 1 FROM notifications LIMIT 1",
    "sync": "SELECT 1 FROM idempotency_keys LIMIT 1",
    "database": "SELECT 1",
}
_SLOW_SECONDS = 1.5
# key -> (last time it worked, failures in a row) since the server started
_HEALTH_HISTORY: dict[str, tuple[str | None, int]] = {}


async def _build_module_health(info: dict[str, Any], pool: Any) -> dict[str, Any]:
    """Runs a real query for the module and reports what happened."""
    key = info["key"]
    result: dict[str, Any] = {
        "key": key,
        "label": info["label"],
        "status": "NOT_CONNECTED",
        "message": "Not connected yet. This module has not published a health check.",
        "guidance": None,
        "lastCheckedAt": None,
        "lastOkAt": None,
        "consecutiveFailures": 0,
    }
    if not info.get("connected", False):
        return result
    now = _now_iso()
    last_ok, failures = _HEALTH_HISTORY.get(key, (None, 0))
    started = time.monotonic()
    try:
        if pool is None:
            raise RuntimeError("no database")
        await pool.fetchval(_HEALTH_QUERY[key], timeout=5)
        slow = time.monotonic() - started > _SLOW_SECONDS
        status, message = ("DEGRADED", "Responding slowly.") if slow else ("OPERATIONAL", None)
        last_ok, failures = now, 0
    except Exception:
        logger.exception("Health check failed for %s", key)
        status, message, failures = "UNAVAILABLE", "The server could not read this module's data.", failures + 1
    _HEALTH_HISTORY[key] = (last_ok, failures)
    result.update(
        status=status,
        message=message,
        guidance=info["guidance"].get(status.lower()),
        lastCheckedAt=now,
        lastOkAt=last_ok,
        consecutiveFailures=failures,
    )
    return result


async def get_integration_health(pool: Any) -> dict[str, Any]:
    modules = [await _build_module_health(m, pool) for m in MODULE_CATALOG]
    found = {m["status"] for m in modules}
    overall = next((s for s in ("UNAVAILABLE", "DEGRADED") if s in found), "OPERATIONAL")
    return {"overall": overall, "checkedAt": _now_iso(), "refreshAfterSec": 300, "modules": modules}


async def recheck_integration_health(pool: Any, key: str) -> dict[str, Any]:
    info = next((m for m in MODULE_CATALOG if m["key"] == key), None)
    if not info:
        raise ApiError(404, "MODULE_NOT_FOUND", "Unknown module.")
    return {"module": await _build_module_health(info, pool), "checkedAt": _now_iso()}


# ---------------------------------------------------------------------------
# Translations & Languages
# ---------------------------------------------------------------------------


def _load_catalog_file(code: str) -> dict[str, Any]:
    path = CATALOGS_DIR / f"{code}.json"
    if not path.exists():
        raise ApiError(404, "LANGUAGE_NOT_AVAILABLE", "This language is not available.")
    raw = json.loads(path.read_text(encoding="utf-8"))
    messages = {k: v for k, v in raw.items() if not k.startswith("@@") and isinstance(v, str)}
    return {
        "code": raw.get("@@locale", code),
        "name": raw.get("@@name", code.upper()),
        "nativeName": raw.get("@@nativeName", code.upper()),
        "version": str(raw.get("@@version", "1")),
        "reviewed": bool(raw.get("@@reviewed", False)),
        "messages": messages,
    }


def list_languages() -> dict[str, Any]:
    en = _load_catalog_file("en")
    en_keys = set(en["messages"].keys())
    total_en = len(en_keys) or 1
    codes = ["en", "hi", "ta", "te"]
    langs = []
    for c in codes:
        if not (CATALOGS_DIR / f"{c}.json").exists():
            continue
        cat = _load_catalog_file(c)
        missing = sorted(en_keys - set(cat["messages"].keys()))
        coverage = round((total_en - len(missing)) / total_en, 3)
        langs.append(
            {
                "code": cat["code"],
                "name": cat["name"],
                "nativeName": cat["nativeName"],
                "isDefault": c == "en",
                "catalogVersion": cat["version"],
                "reviewed": cat["reviewed"],
                "coverage": coverage,
                "missingCount": len(missing),
            }
        )
    return {
        "defaultLanguage": "en",
        "languages": langs,
    }


def get_translation_catalog(code: str) -> dict[str, Any]:
    en = _load_catalog_file("en")
    cat = _load_catalog_file(code)
    en_keys = set(en["messages"].keys())
    total_en = len(en_keys) or 1
    missing = sorted(en_keys - set(cat["messages"].keys()))
    coverage = round((total_en - len(missing)) / total_en, 3)
    return {
        "languageCode": cat["code"],
        "catalogVersion": cat["version"],
        "reviewed": cat["reviewed"],
        "coverage": coverage,
        "missingKeys": missing,
        "messages": cat["messages"],
    }


def get_user_language(user_id: str) -> dict[str, Any]:
    pref = _USER_LANGUAGES.get(user_id)
    return {
        "languageCode": pref["languageCode"] if pref else None,
        "updatedAt": pref["updatedAt"] if pref else None,
    }


def set_user_language(user_id: str, language_code: str) -> dict[str, Any]:
    if not (CATALOGS_DIR / f"{language_code}.json").exists():
        raise ApiError(400, "LANGUAGE_NOT_AVAILABLE", "This language is not available.")
    pref = {"languageCode": language_code, "updatedAt": _now_iso()}
    _USER_LANGUAGES[user_id] = pref
    return pref


# ---------------------------------------------------------------------------
# Product Tour
# ---------------------------------------------------------------------------


def get_tour_definition(version: str) -> dict[str, Any]:
    tour_files = sorted(TOURS_DIR.glob("*.json"))
    if not tour_files:
        raise ApiError(404, "TOUR_NOT_FOUND", "No product tour definitions found.")
    if version == "latest":
        target = tour_files[-1]
    else:
        target = TOURS_DIR / f"{version}.json"
        if not target.exists():
            raise ApiError(404, "TOUR_NOT_FOUND", "This tour version does not exist.")
    return json.loads(target.read_text(encoding="utf-8"))


def get_tour_progress(user_id: str, version: str) -> dict[str, Any]:
    defn = get_tour_definition(version)
    v = defn["version"]
    prog = _TOUR_PROGRESS.get((user_id, v))
    return {"tourVersion": v, "progress": prog}


def save_tour_progress(user_id: str, tour_version: str, step_id: str, status: str) -> dict[str, Any]:
    defn = get_tour_definition(tour_version)
    v = defn["version"]
    step_ids = [s["id"] for s in defn.get("steps", [])]
    if step_id not in step_ids:
        raise ApiError(400, "UNKNOWN_STEP", "Unknown tour step.")
    existing = _TOUR_PROGRESS.get((user_id, v))
    now = _now_iso()
    restarting = (
        existing is not None
        and status == "IN_PROGRESS"
        and step_id == step_ids[0]
        and existing.get("lastStepId") != step_id
    )
    curr_status = existing["status"] if existing else None
    if curr_status == "COMPLETED":
        next_status = "COMPLETED"
    elif curr_status == "SKIPPED" and status == "IN_PROGRESS" and not restarting:
        next_status = "SKIPPED"
    else:
        next_status = status

    steps_seen = list(existing["stepsSeen"]) if existing else []
    if step_id not in steps_seen:
        steps_seen.append(step_id)

    prog = {
        "status": next_status,
        "lastStepId": step_id,
        "stepsSeen": steps_seen,
        "completedAt": (existing.get("completedAt") if existing else None)
        or (now if status == "COMPLETED" else None),
        "skippedAt": (existing.get("skippedAt") if existing else None)
        or (now if status == "SKIPPED" and curr_status != "COMPLETED" else None),
        "restarts": (existing.get("restarts", 0) if existing else 0) + (1 if restarting else 0),
        "updatedAt": now,
    }
    _TOUR_PROGRESS[(user_id, v)] = prog
    return {"tourVersion": v, "progress": prog}


# ---------------------------------------------------------------------------
# Offline Sync (M12 extended endpoints)
# ---------------------------------------------------------------------------


def sync_push_m12(store_id: str, user_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    device_id = str(payload.get("deviceId") or "unknown")
    operations = payload.get("operations") or []
    results = []
    changes = _SYNC_CHANGES.setdefault(store_id, [])

    for op in operations:
        client_op_id = str(op.get("clientOperationId") or uuid.uuid4())
        idem_key = str(op.get("idempotencyKey") or client_op_id)
        mod = str(op.get("module") or "inventory")
        op_type = str(op.get("operationType") or "stock_movement")
        op_payload = op.get("payload") or {}
        scope_key = f"{mod}.{op_type}"

        existing = _IDEMPOTENCY_RECORDS.get((store_id, scope_key, idem_key))
        if existing:
            results.append(
                {
                    "clientOperationId": client_op_id,
                    "status": "ALREADY_PROCESSED",
                    "serverResourceId": existing.get("serverResourceId"),
                    "version": existing.get("version", 1),
                }
            )
            continue

        # Simulate oversell failure if delta < -1000
        qty_delta = int(op_payload.get("quantityDelta", 0)) if isinstance(op_payload, dict) else 0
        if mod == "inventory" and qty_delta < -1000:
            res = {
                "clientOperationId": client_op_id,
                "status": "FAILED_PERMANENT",
                "errorCode": "INSUFFICIENT_STOCK",
                "message": "Not enough stock available to complete this movement.",
            }
            _SYNC_OPERATIONS[(store_id, client_op_id)] = {
                **op,
                "deviceId": device_id,
                "status": "FAILED",
                "attemptCount": 1,
                "lastErrorCode": "INSUFFICIENT_STOCK",
                "lastErrorMessage": res["message"],
                "createdAt": _now_iso(),
                "updatedAt": _now_iso(),
            }
            results.append(res)
            continue

        resource_id = str(op.get("entityId") or op_payload.get("productId") or store_id)
        seq = len(changes) + 1
        changes.append(
            {
                "seq": seq,
                "entity": "stock_balance" if mod == "inventory" else "shop_profile",
                "entityId": resource_id,
                "version": seq,
                "deleted": False,
                "data": op_payload,
                "changedAt": _now_iso(),
            }
        )
        _IDEMPOTENCY_RECORDS[(store_id, scope_key, idem_key)] = {
            "outcome": "SYNCED",
            "serverResourceId": resource_id,
            "version": seq,
        }
        _SYNC_OPERATIONS[(store_id, client_op_id)] = {
            **op,
            "deviceId": device_id,
            "status": "SYNCED",
            "serverResourceId": resource_id,
            "attemptCount": 1,
            "createdAt": _now_iso(),
            "updatedAt": _now_iso(),
            "processedAt": _now_iso(),
        }
        results.append(
            {
                "clientOperationId": client_op_id,
                "status": "SYNCED",
                "serverResourceId": resource_id,
                "version": seq,
            }
        )

    return {"results": results, "serverTime": _now_iso()}


def refuse_simulated_push(payload: dict[str, Any]) -> dict[str, Any]:
    return {
        "results": [
            {
                "clientOperationId": str(op.get("clientOperationId") or ""),
                "status": "FAILED_PERMANENT",
                "errorCode": "OPERATION_NOT_SUPPORTED",
                "message": "This action was not saved. Use the Stock or Shop screen instead.",
            }
            for op in payload.get("operations") or []
        ],
        "serverTime": _now_iso(),
    }


def sync_pull_m12(store_id: str, cursor: str | None = None, limit: int = 200) -> dict[str, Any]:
    after = int(cursor) if cursor and cursor.isdigit() else 0
    all_changes = _SYNC_CHANGES.get(store_id, [])
    filtered = [c for c in all_changes if c["seq"] > after]
    page = filtered[:limit]
    has_more = len(filtered) > limit
    next_cursor = str(page[-1]["seq"]) if page else str(after)
    return {
        "changes": page,
        "nextCursor": next_cursor,
        "hasMore": has_more,
        "resetCursor": False,
        "serverTime": _now_iso(),
    }


def get_sync_operation_m12(store_id: str, operation_id: str) -> dict[str, Any]:
    op = _SYNC_OPERATIONS.get((store_id, operation_id))
    if not op:
        raise ApiError(404, "OPERATION_NOT_FOUND", "The server has not received this operation yet.")
    return {
        "clientOperationId": op.get("clientOperationId", operation_id),
        "module": op.get("module", "inventory"),
        "operationType": op.get("operationType", "stock_movement"),
        "status": op.get("status", "SYNCED"),
        "serverResourceId": op.get("serverResourceId"),
        "attemptCount": op.get("attemptCount", 1),
        "lastErrorCode": op.get("lastErrorCode"),
        "lastErrorMessage": op.get("lastErrorMessage"),
        "createdAt": op.get("createdAt", _now_iso()),
        "updatedAt": op.get("updatedAt", _now_iso()),
        "processedAt": op.get("processedAt"),
    }


def cancel_sync_operation_m12(store_id: str, operation_id: str, payload: dict[str, Any]) -> dict[str, Any]:
    op = _SYNC_OPERATIONS.get((store_id, operation_id))
    if op and op.get("status") == "SYNCED":
        raise ApiError(
            409,
            "ALREADY_COMMITTED",
            "This change was already applied on the server, so it cannot be cancelled here.",
        )
    _SYNC_OPERATIONS[(store_id, operation_id)] = {
        **(op or {}),
        "clientOperationId": operation_id,
        "idempotencyKey": payload.get("idempotencyKey", operation_id),
        "module": payload.get("module", "inventory"),
        "operationType": payload.get("operationType", "stock_movement"),
        "status": "CANCELLED",
        "updatedAt": _now_iso(),
    }
    return {"clientOperationId": operation_id, "status": "CANCELLED"}
