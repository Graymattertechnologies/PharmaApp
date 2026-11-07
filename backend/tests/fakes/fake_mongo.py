"""Async in-memory MongoDB fake for tests.

Emulates PyMongo AsyncMongoClient / AsyncDatabase collections in memory without
running a local MongoDB daemon or falling back silently in production.
"""

from copy import deepcopy
from datetime import datetime
import re
from typing import Any, AsyncIterator, Dict, List, Optional


class FakeAsyncCursor:
    def __init__(self, docs: List[Dict[str, Any]]):
        self._docs = deepcopy(docs)
        self._skip = 0
        self._limit: Optional[int] = None
        self._sort_key: Optional[str] = None
        self._sort_dir: int = 1

    def skip(self, count: int) -> "FakeAsyncCursor":
        self._skip = count
        return self

    def limit(self, count: int) -> "FakeAsyncCursor":
        self._limit = count
        return self

    def sort(self, key_or_list: Any, direction: int = 1) -> "FakeAsyncCursor":
        if isinstance(key_or_list, list):
            if key_or_list:
                self._sort_key, self._sort_dir = key_or_list[0]
        else:
            self._sort_key = key_or_list
            self._sort_dir = direction
        return self

    def _execute(self) -> List[Dict[str, Any]]:
        result = list(self._docs)
        if self._sort_key:
            rev = self._sort_dir == -1

            def _sort_val(d: dict) -> Any:
                v = d.get(self._sort_key)
                if isinstance(v, datetime):
                    return v.isoformat()
                return "" if v is None else str(v)

            result.sort(key=_sort_val, reverse=rev)
        if self._skip:
            result = result[self._skip :]
        if self._limit is not None:
            result = result[: self._limit]
        return result

    async def to_list(self, length: Optional[int] = None) -> List[Dict[str, Any]]:
        res = self._execute()
        if length is not None:
            res = res[:length]
        return deepcopy(res)

    def __aiter__(self) -> AsyncIterator[Dict[str, Any]]:
        async def _gen():
            for item in self._execute():
                yield deepcopy(item)

        return _gen()


def _match_val(expected: Any, actual: Any) -> bool:
    if isinstance(expected, dict):
        if "$regex" in expected:
            pattern = expected["$regex"]
            flags = re.IGNORECASE if "i" in expected.get("$options", "") else 0
            return bool(re.search(pattern, str(actual or ""), flags=flags))
        if "$gt" in expected:
            return actual is not None and actual > expected["$gt"]
        if "$gte" in expected:
            return actual is not None and actual >= expected["$gte"]
        if "$lt" in expected:
            return actual is not None and actual < expected["$lt"]
        if "$lte" in expected:
            return actual is not None and actual <= expected["$lte"]
        if "$ne" in expected:
            return actual != expected["$ne"]
        if "$in" in expected:
            return actual in expected["$in"]
        if "$nin" in expected:
            return actual not in expected["$nin"]
    return actual == expected


def _doc_matches(doc: Dict[str, Any], filter_dict: Dict[str, Any]) -> bool:
    for k, v in filter_dict.items():
        if k == "$or":
            if not any(_doc_matches(doc, cond) for cond in v):
                return False
        elif k == "$and":
            if not all(_doc_matches(doc, cond) for cond in v):
                return False
        else:
            val = doc.get(k)
            if not _match_val(v, val):
                return False
    return True


class FakeCollection:
    def __init__(self, name: str):
        self.name = name
        self._docs: List[Dict[str, Any]] = []

    def clear(self) -> None:
        self._docs.clear()

    async def create_index(self, keys: Any, unique: bool = False, **kwargs: Any) -> str:
        return "index_created"

    async def insert_one(self, doc: Dict[str, Any]) -> Any:
        saved = deepcopy(doc)
        if "_id" not in saved:
            saved["_id"] = saved.get("id") or str(len(self._docs) + 1)
        self._docs.append(saved)

        class Result:
            inserted_id = saved["_id"]

        return Result()

    def find(self, filter: Optional[Dict[str, Any]] = None) -> FakeAsyncCursor:
        q = filter or {}
        matched = [d for d in self._docs if _doc_matches(d, q)]
        return FakeAsyncCursor(matched)

    async def find_one(self, filter: Optional[Dict[str, Any]] = None) -> Optional[Dict[str, Any]]:
        q = filter or {}
        for d in self._docs:
            if _doc_matches(d, q):
                return deepcopy(d)
        return None

    async def find_one_and_update(
        self,
        filter: Dict[str, Any],
        update: Dict[str, Any],
        upsert: bool = False,
        return_document: bool = True,
    ) -> Optional[Dict[str, Any]]:
        matched_idx = -1
        for idx, d in enumerate(self._docs):
            if _doc_matches(d, filter):
                matched_idx = idx
                break

        if matched_idx == -1:
            if not upsert:
                return None
            new_doc = deepcopy(filter)
            if "_id" not in new_doc:
                new_doc["_id"] = filter.get("_id") or filter.get("id") or str(len(self._docs) + 1)
            self._apply_update(new_doc, update, is_insert=True)
            self._docs.append(new_doc)
            return deepcopy(new_doc)

        orig = deepcopy(self._docs[matched_idx])
        self._apply_update(self._docs[matched_idx], update, is_insert=False)
        return deepcopy(self._docs[matched_idx] if return_document else orig)

    async def update_one(
        self,
        filter: Dict[str, Any],
        update: Dict[str, Any],
        upsert: bool = False,
    ) -> Any:
        res = await self.find_one_and_update(filter, update, upsert=upsert)

        class UpdateResult:
            matched_count = 1 if res else 0
            modified_count = 1 if res else 0
            upserted_id = res.get("_id") if (res and upsert) else None

        return UpdateResult()

    def _apply_update(self, doc: Dict[str, Any], update: Dict[str, Any], is_insert: bool = False) -> None:
        if "$set" in update:
            for k, v in update["$set"].items():
                doc[k] = deepcopy(v)
        if "$inc" in update:
            for k, v in update["$inc"].items():
                doc[k] = doc.get(k, 0) + v
        if "$setOnInsert" in update and is_insert:
            for k, v in update["$setOnInsert"].items():
                doc[k] = deepcopy(v)

    async def count_documents(self, filter: Optional[Dict[str, Any]] = None) -> int:
        q = filter or {}
        return sum(1 for d in self._docs if _doc_matches(d, q))

    async def distinct(self, key: str, filter: Optional[Dict[str, Any]] = None) -> List[Any]:
        q = filter or {}
        seen = set()
        out = []
        for d in self._docs:
            if _doc_matches(d, q):
                v = d.get(key)
                if v not in seen:
                    seen.add(v)
                    out.append(v)
        return out


class FakeMongoDatabase:
    def __init__(self, name: str = "pharmacy_store_dev"):
        self.name = name
        self._collections: Dict[str, FakeCollection] = {}

    def __getitem__(self, name: str) -> FakeCollection:
        if name not in self._collections:
            self._collections[name] = FakeCollection(name)
        return self._collections[name]

    def __getattr__(self, name: str) -> FakeCollection:
        return self[name]

    async def list_collection_names(self) -> List[str]:
        return list(self._collections.keys())

    async def create_collection(self, name: str) -> FakeCollection:
        return self[name]

    def clear_all(self) -> None:
        for c in self._collections.values():
            c.clear()


class FakeMongoClient:
    def __init__(self, db_name: str = "pharmacy_store_dev"):
        self.db_name = db_name
        self.db = FakeMongoDatabase(db_name)

        class Admin:
            async def command(self, cmd: str) -> dict:
                return {"ok": 1.0}

        self.admin = Admin()

    def __getitem__(self, name: str) -> FakeMongoDatabase:
        return self.db

    async def close(self) -> None:
        pass

