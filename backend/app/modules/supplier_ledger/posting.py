"""Post a received supplier bill to the supplier ledger.

Used by both ways stock comes in on this app: a scanned/entered supplier
bill (purchase invoice) and a goods receipt against a purchase order.
Posting is idempotent per bill, and a ledger problem never undoes the stock
that was already received: it is logged and reported as not posted.
"""

from __future__ import annotations

import logging
import re
from datetime import date, timedelta
from typing import Any

from app.modules.supplier_ledger.service import SupplierLedgerService
from app.modules.supplier_ledger.tables import ensure_ledger_tables

logger = logging.getLogger(__name__)


def _norm(name: str) -> str:
    words = re.sub(r"[^a-z0-9 ]", " ", (name or "").lower()).split()
    noise = {"m", "s", "ms", "pvt", "ltd", "private", "limited", "the", "and", "co"}
    return " ".join(w for w in words if w not in noise)


def credit_days(payment_terms: str | None) -> int | None:
    """'Credit 30 Days' / 'Net 30' -> 30; 'Immediate' / 'Cash' -> 0."""
    text = (payment_terms or "").lower()
    if not text:
        return None
    if any(w in text for w in ("immediate", "cash", "advance")):
        return 0
    match = re.search(r"(\d{1,3})", text)
    return int(match.group(1)) if match else None


async def _find_or_create_supplier(
    pool: Any, db: Any, store_id: str, supplier_id: str | None, supplier_name: str, actor: str
) -> dict[str, Any] | None:
    rows = await pool.fetch(
        """SELECT document_id, payload FROM app_documents
            WHERE collection = 'suppliers' AND payload->>'store_id' = $1
              AND COALESCE(payload->>'is_deleted', 'false') <> 'true'""",
        store_id,
    )
    suppliers = []
    for r in rows:
        payload = r["payload"]
        if isinstance(payload, str):
            import json

            payload = json.loads(payload)
        suppliers.append({**payload, "id": r["document_id"]})
    if supplier_id:
        for s in suppliers:
            if s["id"] == supplier_id:
                return s
    wanted = _norm(supplier_name)
    if not wanted:
        return None
    for s in suppliers:
        if _norm(str(s.get("name") or "")) == wanted:
            return s
    if db is None:
        return None
    # A bill from a distributor the shop has not added yet: add it, so its
    # balance can be paid and tracked like any other supplier.
    from app.modules.suppliers_purchase_orders.repository import SupplierPORepository

    repo = SupplierPORepository(db)
    code = await repo.get_next_sequence(store_id, "supplier_code", "SUP-", 6)
    doc = {
        "name": supplier_name.strip()[:120],
        "code": code,
        "phone": "",
        "payment_terms": "Credit 30 Days",
        "notes": "Added automatically from a supplier bill",
        "active": True,
        "is_deleted": False,
        "created_by": actor,
    }
    return await repo.create_supplier(store_id, doc)


async def post_bill_to_ledger(
    pool: Any | None,
    db: Any,
    *,
    store_id: str,
    supplier_name: str,
    bill_id: str,
    bill_number: str,
    bill_date: date | None,
    amount: float,
    supplier_id: str | None = None,
    notes: str | None = None,
    actor: str = "system",
) -> dict[str, Any]:
    """Record what the shop owes the supplier for this bill."""
    if amount is None or float(amount) <= 0:
        return {"posted": False, "reason": "no bill amount"}
    try:
        if pool is None:
            from app.db.postgres import get_pg_connection

            pool = await get_pg_connection(db)
        await ensure_ledger_tables(pool)
        supplier = await _find_or_create_supplier(
            pool, db, store_id, supplier_id, supplier_name or "", actor
        )
        if not supplier:
            return {"posted": False, "reason": "no supplier on the bill"}
        when = bill_date or date.today()
        days = credit_days(supplier.get("payment_terms"))
        due = when + timedelta(days=days) if days else None
        await SupplierLedgerService(pool).post_purchase_invoice_payable(
            store_id=store_id,
            supplier_id=str(supplier["id"]),
            supplier_name=str(supplier.get("name") or supplier_name),
            invoice_id=bill_id,
            invoice_number=(bill_number or bill_id)[:128],
            invoice_date=when,
            payable_amount=f"{float(amount):.2f}",
            due_date=due,
            inward_transaction_id=bill_id,
            notes=notes,
            created_by=actor,
        )
        return {"posted": True, "supplier_id": supplier["id"]}
    except Exception as exc:  # stock is already in; never fail the receipt
        logger.exception("Supplier ledger posting failed for bill %s", bill_id)
        return {"posted": False, "reason": str(exc)}
