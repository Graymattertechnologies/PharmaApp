"""Repository layer for Module 3: Medicine Catalogue, Search and Units.

All PostgreSQL document persistence and database collection access for medicines.
"""

from datetime import datetime, timezone
import re
from typing import Any, Dict, List, Optional

from app.common.exceptions import DatabaseNotConfiguredException


class CatalogueRepository:
    def __init__(self, db: Any = None):
        self.db = db

    def _ensure_db(self) -> Any:
        if self.db is None:
            raise DatabaseNotConfiguredException()
        return self.db

    @property
    def collection(self) -> Any:
        return self._ensure_db()["products"]

    async def insert_medicine(self, doc: Dict[str, Any]) -> Dict[str, Any]:
        coll = self.collection
        to_insert = dict(doc)
        if "_id" not in to_insert:
            to_insert["_id"] = doc.get("id")
        await coll.insert_one(to_insert)
        return doc

    async def get_medicine_by_id(self, product_id: str) -> Optional[Dict[str, Any]]:
        coll = self.collection
        query = {
            "$or": [
                {"id": product_id},
                {"productId": product_id},
                {"_id": product_id},
            ],
            "is_deleted": {"$ne": True},
        }
        doc = await coll.find_one(query)
        if doc:
            doc.pop("_id", None)
            doc["id"] = str(doc.get("id") or doc.get("productId") or "")
        return doc

    async def list_medicines(
        self,
        status: Optional[str] = "active",
        scope: Optional[str] = None,
        category: Optional[str] = None,
        form: Optional[str] = None,
        limit: int = 100,
    ) -> List[Dict[str, Any]]:
        coll = self.collection
        query: Dict[str, Any] = {"is_deleted": {"$ne": True}}
        if status and status != "all":
            query["status"] = status
        if scope:
            query["catalogue_scope"] = scope
        if category:
            query["category"] = category
        if form:
            query["form"] = form

        cursor = coll.find(query).limit(limit)
        docs = await cursor.to_list(length=limit)
        results = []
        for d in docs:
            d.pop("_id", None)
            d["id"] = str(d.get("id") or d.get("productId") or "")
            results.append(d)
        return results

    async def update_medicine(self, product_id: str, updates: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        coll = self.collection
        query = {
            "$or": [{"id": product_id}, {"productId": product_id}, {"_id": product_id}],
            "is_deleted": {"$ne": True},
        }
        updates["updated_at"] = datetime.now(timezone.utc).isoformat()
        res = await coll.find_one_and_update(query, {"$set": updates}, return_document=True)
        if res:
            res.pop("_id", None)
            res["id"] = str(res.get("id") or res.get("productId") or product_id)
        return res

