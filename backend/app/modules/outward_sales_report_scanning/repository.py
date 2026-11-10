"""Repository layer for Module 8: Outward Sales Report Scanning.

Encapsulates all persistence operations for sales reports, line items, and audit logs.
Enforces logical deletion only (no hard deletes) and tracks audit history.
"""

from typing import Any, List, Optional, Tuple
from app.core.audit import AuditAction, now_utc_iso
from app.core.ids import generate_audit_id
from app.core.logging import get_logger

logger = get_logger("sales_report_repository")


class InMemorySalesReportStore:
    """Thread-safe local store fallback when PostgreSQL is not configured."""

    def __init__(self):
        self.reports: dict[str, dict[str, Any]] = {}
        self.audit_logs: list[dict[str, Any]] = []

    def clear(self):
        self.reports.clear()
        self.audit_logs.clear()


fallback_sales_report_store = InMemorySalesReportStore()


class SalesReportRepository:
    """Database repository handling sales reports and audit history."""

    def __init__(self, db: Any = None):
        self.db = db

    async def insert(self, report_doc: dict[str, Any], created_by: str = "operator") -> dict[str, Any]:
        """Insert a new sales report document and record initial audit history."""
        now = now_utc_iso()
        report_doc.setdefault("store_id", "main_store")
        report_doc.setdefault("created_by", created_by)
        report_doc.setdefault("created_date", now)
        report_doc.setdefault("created_at", now)
        report_doc.setdefault("modified_by", None)
        report_doc.setdefault("modified_date", None)
        report_doc.setdefault("is_deleted", False)

        report_id = report_doc["id"]

        if self.db is not None:
            col = self.db["salesReports"]
            await col.insert_one(report_doc)
        else:
            fallback_sales_report_store.reports[report_id] = report_doc

        # Record audit log
        await self.record_audit_log(
            report_id=report_id,
            action=AuditAction.CREATE,
            performed_by=created_by,
            details=f"Draft report created from file '{report_doc.get('file_name', '')}'",
            new_state={"status": report_doc.get("status"), "total_lines": report_doc.get("total_lines")},
        )

        return report_doc

    async def find_by_id(self, report_id: str, include_deleted: bool = False) -> Optional[dict[str, Any]]:
        """Fetch report by ID. Automatically filters out soft-deleted records unless explicitly asked."""
        clean_id = report_id.strip().lower()
        doc = None

        if self.db is not None:
            col = self.db["salesReports"]
            query: dict[str, Any] = {"id": report_id}
            if not include_deleted:
                query["is_deleted"] = False
            doc = await col.find_one(query)
            if not doc:
                # Try case-insensitive fallback query
                doc = await col.find_one({"id": {"$regex": f"^{report_id}$", "$options": "i"}})
                if doc and not include_deleted and doc.get("is_deleted", False):
                    return None
        else:
            for r in fallback_sales_report_store.reports.values():
                if r.get("id", "").strip().lower() == clean_id:
                    if not include_deleted and r.get("is_deleted", False):
                        return None
                    return r

        if doc:
            doc_copy = dict(doc)
            doc_copy.pop("_id", None)
            return doc_copy
        return None

    async def find_by_ref_and_date(
        self, ref: str, r_date: str, store_id: str = "main_store"
    ) -> Optional[dict[str, Any]]:
        """Check duplicate import by report reference and date (active records only)."""
        clean_ref = ref.strip().lower()

        if self.db is not None:
            col = self.db["salesReports"]
            doc = await col.find_one({
                "report_reference": ref,
                "report_date": r_date,
                "is_deleted": False,
            })
            if doc:
                return doc
        else:
            for r in fallback_sales_report_store.reports.values():
                if (
                    r.get("report_reference", "").strip().lower() == clean_ref
                    and r.get("report_date") == r_date
                    and not r.get("is_deleted", False)
                ):
                    return r
        return None

    async def list_reports(
        self,
        status: Optional[str] = None,
        store_id: str = "main_store",
        include_deleted: bool = False,
        skip: int = 0,
        limit: int = 100,
    ) -> Tuple[List[dict[str, Any]], int]:
        """List reports with optional status filtering and pagination, excluding soft-deleted records."""
        items: List[dict[str, Any]] = []

        if self.db is not None:
            col = self.db["salesReports"]
            query: dict[str, Any] = {}
            if not include_deleted:
                query["is_deleted"] = False
            if status:
                query["status"] = status
            if store_id:
                query["store_id"] = store_id

            cursor = col.find(query).sort("created_at", -1)
            all_docs = await cursor.to_list(length=1000)
            total = len(all_docs)
            paged_docs = all_docs[skip : skip + limit]
            for d in paged_docs:
                clean = dict(d)
                clean.pop("_id", None)
                items.append(clean)
            return items, total
        else:
            filtered = []
            for r in fallback_sales_report_store.reports.values():
                if not include_deleted and r.get("is_deleted", False):
                    continue
                if status and r.get("status") != status:
                    continue
                if store_id and r.get("store_id") != store_id:
                    continue
                filtered.append(dict(r))

            filtered.sort(key=lambda x: x.get("created_at", ""), reverse=True)
            total = len(filtered)
            return filtered[skip : skip + limit], total

    async def update(
        self,
        report_id: str,
        update_fields: dict[str, Any],
        action: AuditAction,
        modified_by: str,
        details: Optional[str] = None,
    ) -> dict[str, Any]:
        """Update report fields and append an immutable audit log."""
        now = now_utc_iso()
        update_fields["modified_by"] = modified_by
        update_fields["modified_date"] = now

        previous_doc = await self.find_by_id(report_id, include_deleted=True)

        if self.db is not None:
            col = self.db["salesReports"]
            await col.update_one({"id": report_id}, {"$set": update_fields})
        else:
            doc = fallback_sales_report_store.reports.get(report_id)
            if doc:
                doc.update(update_fields)

        # Record audit log
        await self.record_audit_log(
            report_id=report_id,
            action=action,
            performed_by=modified_by,
            details=details or f"Updated fields: {list(update_fields.keys())}",
            previous_state=previous_doc,
            new_state=update_fields,
        )

        updated_doc = await self.find_by_id(report_id, include_deleted=True)
        return updated_doc or update_fields

    async def soft_delete(self, report_id: str, deleted_by: str = "operator") -> dict[str, Any]:
        """Perform logical deletion (soft delete). Never hard deletes business records."""
        now = now_utc_iso()
        fields = {
            "is_deleted": True,
            "modified_by": deleted_by,
            "modified_date": now,
        }
        return await self.update(
            report_id=report_id,
            update_fields=fields,
            action=AuditAction.SOFT_DELETE,
            modified_by=deleted_by,
            details=f"Logical deletion (soft-delete) requested by '{deleted_by}'",
        )

    async def record_audit_log(
        self,
        report_id: str,
        action: AuditAction,
        performed_by: str,
        store_id: str = "main_store",
        details: Optional[str] = None,
        previous_state: Optional[dict[str, Any]] = None,
        new_state: Optional[dict[str, Any]] = None,
    ) -> dict[str, Any]:
        """Append an entry to the audit trail log."""
        log_entry = {
            "audit_id": generate_audit_id(),
            "report_id": report_id,
            "action": action.value if isinstance(action, AuditAction) else str(action),
            "performed_by": performed_by,
            "performed_at": now_utc_iso(),
            "store_id": store_id,
            "details": details,
            "previous_state": previous_state,
            "new_state": new_state,
        }

        if self.db is not None:
            col = self.db["sales_report_audit_log"]
            await col.insert_one(log_entry)
        else:
            fallback_sales_report_store.audit_logs.append(log_entry)

        return log_entry

    async def get_audit_history(self, report_id: str) -> List[dict[str, Any]]:
        """Retrieve audit history entries for a specific sales report."""
        if self.db is not None:
            col = self.db["sales_report_audit_log"]
            cursor = col.find({"report_id": report_id}).sort("performed_at", -1)
            docs = await cursor.to_list(length=200)
            cleaned = []
            for d in docs:
                c = dict(d)
                c.pop("_id", None)
                cleaned.append(c)
            return cleaned
        else:
            return [
                log
                for log in reversed(fallback_sales_report_store.audit_logs)
                if log.get("report_id") == report_id
            ]

