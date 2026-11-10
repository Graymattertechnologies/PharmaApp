from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any

from pymongo import ReturnDocument


class Repository(ABC):
    @abstractmethod
    async def insert_customer(self, doc: dict[str, Any]) -> dict[str, Any]: ...

    @abstractmethod
    async def get_customer(self, store_id: str, customer_id: str) -> dict[str, Any] | None: ...

    @abstractmethod
    async def find_customer_by_mobile(self, store_id: str, mobile: str) -> dict[str, Any] | None: ...

    @abstractmethod
    async def list_customers(self, store_id: str, search: str | None = None) -> list[dict[str, Any]]: ...

    @abstractmethod
    async def update_customer(self, store_id: str, customer_id: str, updates: dict[str, Any]) -> dict[str, Any] | None: ...

    @abstractmethod
    async def insert_refill(self, doc: dict[str, Any]) -> dict[str, Any]: ...

    @abstractmethod
    async def get_refill(self, store_id: str, refill_id: str) -> dict[str, Any] | None: ...

    @abstractmethod
    async def list_refills(self, store_id: str, customer_id: str | None = None) -> list[dict[str, Any]]: ...

    @abstractmethod
    async def update_refill(self, store_id: str, refill_id: str, updates: dict[str, Any]) -> dict[str, Any] | None: ...

    @abstractmethod
    async def insert_reminder_event(self, doc: dict[str, Any]) -> dict[str, Any]: ...

    @abstractmethod
    async def insert_reminder_log(self, doc: dict[str, Any]) -> dict[str, Any]: ...

    @abstractmethod
    async def list_reminder_events(self, store_id: str, refill_id: str) -> list[dict[str, Any]]: ...

    @abstractmethod
    async def insert_prescription(self, doc: dict[str, Any]) -> dict[str, Any]: ...

    @abstractmethod
    async def save_prescription_photo(self, doc: dict[str, Any]) -> dict[str, Any]: ...

    @abstractmethod
    async def list_prescriptions(self, store_id: str, customer_id: str) -> list[dict[str, Any]]: ...

    @abstractmethod
    async def delete_prescription(self, store_id: str, customer_id: str, prescription_id: str) -> dict[str, Any] | None: ...

    @abstractmethod
    async def get_idempotent(self, store_id: str, scope: str, key: str) -> dict[str, Any] | None: ...

    @abstractmethod
    async def save_idempotent(self, doc: dict[str, Any]) -> None: ...


class InMemoryRepository(Repository):
    def __init__(self) -> None:
        self._customers: dict[str, dict[str, Any]] = {}
        self._refills: dict[str, dict[str, Any]] = {}
        self._reminder_events: dict[str, dict[str, Any]] = {}
        self._reminder_logs: dict[str, dict[str, Any]] = {}
        self._prescriptions: dict[str, dict[str, Any]] = {}
        self._idempotency: dict[tuple[str, str, str], dict[str, Any]] = {}

    async def insert_customer(self, doc: dict[str, Any]) -> dict[str, Any]:
        self._customers[doc["_id"]] = dict(doc)
        return dict(doc)

    async def get_customer(self, store_id: str, customer_id: str) -> dict[str, Any] | None:
        doc = self._customers.get(customer_id)
        if doc is None or doc["store_id"] != store_id:
            return None
        return dict(doc)

    async def find_customer_by_mobile(self, store_id: str, mobile: str) -> dict[str, Any] | None:
        for doc in self._customers.values():
            if doc["store_id"] == store_id and doc.get("mobile") == mobile:
                return dict(doc)
        return None

    async def list_customers(self, store_id: str, search: str | None = None) -> list[dict[str, Any]]:
        rows = [
            dict(d)
            for d in self._customers.values()
            if d["store_id"] == store_id and not d.get("archived")
        ]
        if search:
            needle = search.lower()
            rows = [
                d
                for d in rows
                if needle in d.get("name", "").lower() or needle in (d.get("mobile") or "")
            ]
        rows.sort(key=lambda d: d.get("created_at", ""))
        return rows

    async def update_customer(self, store_id: str, customer_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        doc = self._customers.get(customer_id)
        if doc is None or doc["store_id"] != store_id:
            return None
        doc.update(updates)
        return dict(doc)

    async def insert_refill(self, doc: dict[str, Any]) -> dict[str, Any]:
        self._refills[doc["_id"]] = dict(doc)
        return dict(doc)

    async def get_refill(self, store_id: str, refill_id: str) -> dict[str, Any] | None:
        doc = self._refills.get(refill_id)
        if doc is None or doc["store_id"] != store_id:
            return None
        return dict(doc)

    async def list_refills(self, store_id: str, customer_id: str | None = None) -> list[dict[str, Any]]:
        rows = [dict(d) for d in self._refills.values() if d["store_id"] == store_id]
        if customer_id is not None:
            rows = [d for d in rows if d["customer_id"] == customer_id]
        rows.sort(key=lambda d: d.get("next_due_date", ""))
        return rows

    async def update_refill(self, store_id: str, refill_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        doc = self._refills.get(refill_id)
        if doc is None or doc["store_id"] != store_id:
            return None
        doc.update(updates)
        return dict(doc)

    async def insert_reminder_event(self, doc: dict[str, Any]) -> dict[str, Any]:
        self._reminder_events[doc["_id"]] = dict(doc)
        return dict(doc)

    async def insert_reminder_log(self, doc: dict[str, Any]) -> dict[str, Any]:
        self._reminder_logs[doc["_id"]] = dict(doc)
        return dict(doc)

    async def list_reminder_events(self, store_id: str, refill_id: str) -> list[dict[str, Any]]:
        rows = [
            dict(d)
            for d in self._reminder_events.values()
            if d["store_id"] == store_id and d["refill_id"] == refill_id
        ]
        rows.sort(key=lambda d: d.get("sent_at", ""))
        return rows

    async def insert_prescription(self, doc: dict[str, Any]) -> dict[str, Any]:
        self._prescriptions[doc["_id"]] = dict(doc)
        return dict(doc)

    async def save_prescription_photo(self, doc: dict[str, Any]) -> dict[str, Any]:
        matching = [
            row for row in self._prescriptions.values()
            if row["store_id"] == doc["store_id"] and row["customer_id"] == doc["customer_id"]
        ]
        if matching:
            row = max(matching, key=lambda item: item.get("created_at", ""))
            row.update({"photo_ref": doc["photo_ref"], "photo_upload_enabled": True,
                        "status": "uploaded", "updated_at": doc["updated_at"]})
            return dict(row)
        self._prescriptions[doc["_id"]] = dict(doc)
        return dict(doc)

    async def list_prescriptions(self, store_id: str, customer_id: str) -> list[dict[str, Any]]:
        return [
            dict(d)
            for d in self._prescriptions.values()
            if d["store_id"] == store_id and d["customer_id"] == customer_id
        ]

    async def delete_prescription(self, store_id: str, customer_id: str, prescription_id: str) -> dict[str, Any] | None:
        doc = self._prescriptions.get(prescription_id)
        if doc is None or doc["store_id"] != store_id or doc["customer_id"] != customer_id:
            return None
        return self._prescriptions.pop(prescription_id)

    async def get_idempotent(self, store_id: str, scope: str, key: str) -> dict[str, Any] | None:
        doc = self._idempotency.get((store_id, scope, key))
        return dict(doc) if doc else None

    async def save_idempotent(self, doc: dict[str, Any]) -> None:
        self._idempotency[(doc["store_id"], doc["scope"], doc["key"])] = dict(doc)


class MongoRepository(Repository):
    def __init__(self, db: Any) -> None:
        self._db = db

    @property
    def _customers(self) -> Any:
        return self._db["customers"]

    @property
    def _refills(self) -> Any:
        return self._db["refills"]

    @property
    def _reminder_events(self) -> Any:
        return self._db["reminder_events"]

    @property
    def _reminder_logs(self) -> Any:
        return self._db["reminder_logs"]

    @property
    def _prescriptions(self) -> Any:
        return self._db["prescriptions"]

    @property
    def _idempotency(self) -> Any:
        return self._db["idempotency_keys"]

    async def insert_customer(self, doc: dict[str, Any]) -> dict[str, Any]:
        await self._customers.insert_one(dict(doc))
        return dict(doc)

    async def get_customer(self, store_id: str, customer_id: str) -> dict[str, Any] | None:
        return await self._customers.find_one({"_id": customer_id, "store_id": store_id})

    async def find_customer_by_mobile(self, store_id: str, mobile: str) -> dict[str, Any] | None:
        return await self._customers.find_one({"store_id": store_id, "mobile": mobile})

    async def list_customers(self, store_id: str, search: str | None = None) -> list[dict[str, Any]]:
        query: dict[str, Any] = {"store_id": store_id, "archived": {"$ne": True}}
        if search:
            query["$or"] = [
                {"name": {"$regex": search, "$options": "i"}},
                {"mobile": {"$regex": search}},
            ]
        cursor = self._customers.find(query).sort("created_at", 1)
        return [doc async for doc in cursor]

    async def update_customer(self, store_id: str, customer_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        return await self._customers.find_one_and_update(
            {"_id": customer_id, "store_id": store_id},
            {"$set": updates},
            return_document=ReturnDocument.AFTER,
        )

    async def insert_refill(self, doc: dict[str, Any]) -> dict[str, Any]:
        await self._refills.insert_one(dict(doc))
        return dict(doc)

    async def get_refill(self, store_id: str, refill_id: str) -> dict[str, Any] | None:
        return await self._refills.find_one({"_id": refill_id, "store_id": store_id})

    async def list_refills(self, store_id: str, customer_id: str | None = None) -> list[dict[str, Any]]:
        query: dict[str, Any] = {"store_id": store_id}
        if customer_id is not None:
            query["customer_id"] = customer_id
        cursor = self._refills.find(query).sort("next_due_date", 1)
        return [doc async for doc in cursor]

    async def update_refill(self, store_id: str, refill_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        return await self._refills.find_one_and_update(
            {"_id": refill_id, "store_id": store_id},
            {"$set": updates},
            return_document=ReturnDocument.AFTER,
        )

    async def insert_reminder_event(self, doc: dict[str, Any]) -> dict[str, Any]:
        await self._reminder_events.insert_one(dict(doc))
        return dict(doc)

    async def insert_reminder_log(self, doc: dict[str, Any]) -> dict[str, Any]:
        await self._reminder_logs.insert_one(dict(doc))
        return dict(doc)

    async def list_reminder_events(self, store_id: str, refill_id: str) -> list[dict[str, Any]]:
        cursor = self._reminder_events.find({"store_id": store_id, "refill_id": refill_id}).sort("sent_at", 1)
        return [doc async for doc in cursor]

    async def insert_prescription(self, doc: dict[str, Any]) -> dict[str, Any]:
        await self._prescriptions.insert_one(dict(doc))
        return dict(doc)

    async def save_prescription_photo(self, doc: dict[str, Any]) -> dict[str, Any]:
        current = await self._prescriptions.find_one(
            {"store_id": doc["store_id"], "customer_id": doc["customer_id"]},
            sort=[("created_at", -1)],
        )
        if current is None:
            await self._prescriptions.insert_one(dict(doc))
            return dict(doc)
        await self._prescriptions.update_one(
            {"_id": current["_id"], "store_id": doc["store_id"], "customer_id": doc["customer_id"]},
            {"$set": {"photo_ref": doc["photo_ref"], "photo_upload_enabled": True,
                      "status": "uploaded", "updated_at": doc["updated_at"]}},
        )
        current.update({"photo_ref": doc["photo_ref"], "photo_upload_enabled": True,
                        "status": "uploaded", "updated_at": doc["updated_at"]})
        return current

    async def list_prescriptions(self, store_id: str, customer_id: str) -> list[dict[str, Any]]:
        cursor = self._prescriptions.find({"store_id": store_id, "customer_id": customer_id})
        return [doc async for doc in cursor]

    async def delete_prescription(self, store_id: str, customer_id: str, prescription_id: str) -> dict[str, Any] | None:
        return await self._prescriptions.find_one_and_delete({
            "_id": prescription_id,
            "store_id": store_id,
            "customer_id": customer_id,
        })

    async def get_idempotent(self, store_id: str, scope: str, key: str) -> dict[str, Any] | None:
        return await self._idempotency.find_one({"store_id": store_id, "scope": scope, "key": key})

    async def save_idempotent(self, doc: dict[str, Any]) -> None:
        await self._idempotency.insert_one(dict(doc))
