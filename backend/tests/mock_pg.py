import asyncio
from datetime import date, datetime, timezone
from typing import Any
from unittest.mock import AsyncMock, MagicMock

class MockCursor:
    def __init__(self, pool):
        self.pool = pool
        self.description = []
        self._rows = []
        self._idx = 0

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        pass

    async def execute(self, sql: str, params: list[Any] | tuple[Any, ...] = None):
        if self.pool.fail_error:
            raise self.pool.fail_error

        params = list(params) if params else []
        sql_clean = " ".join(sql.strip().split())

        # DELETE FROM purchase_invoices (only bills that were never confirmed)
        if sql_clean.startswith("DELETE FROM purchase_invoices "):
            inv_id, store_id, states = params[0], params[1], {str(x).upper() for x in params[2]}
            inv = self.pool.invoices.get(inv_id)
            class Col:
                def __init__(self, name): self.name = name
            self.description = [Col("id"), Col("ocr_image_url"), Col("file_path")]
            self._rows = []
            self._idx = 0
            if (
                inv
                and inv.get("store_id") == store_id
                and str(inv.get("payment_status") or "").upper() not in states
                and str(inv.get("status") or "").upper() not in states
                and not inv.get("confirmed_at")
                and not inv.get("stock_posted_at")
            ):
                del self.pool.invoices[inv_id]
                self.pool.items = [
                    it for it in self.pool.items
                    if it.get("invoice_id") != inv_id and it.get("purchase_invoice_id") != inv_id
                ]
                self._rows = [[inv_id, inv.get("ocr_image_url"), inv.get("file_path")]]
            return

        # INSERT INTO purchase_invoices
        if "INSERT INTO purchase_invoices" in sql_clean:
            import re
            m = re.search(r"INSERT\s+INTO\s+purchase_invoices\s*\(([^)]+)\)", sql_clean, re.IGNORECASE)
            if m:
                col_names = [c.strip().lower() for c in m.group(1).split(",")]
                row = dict(zip(col_names, params))
            else:
                row = {"id": params[0]}
            inv_id = row.get("id")
            store_id = row.get("store_id")
            supplier_id = row.get("supplier_id")
            supplier_name = row.get("supplier_name") or supplier_id
            inv_num = row.get("invoice_number")
            idem_key = row.get("idempotency_key")
            grand_total = row.get("grand_total") or row.get("total_amount")
            # Unique checks
            for existing in self.pool.invoices.values():
                if existing.get("store_id") == store_id and existing.get("idempotency_key") == idem_key:
                    raise Exception("duplicate key value violates unique constraint uq_store_pinv_idempotency")
                if supplier_id and inv_num and existing.get("store_id") == store_id and (existing.get("supplier_id") or "").strip().lower() == (supplier_id or "").strip().lower() and (existing.get("invoice_number") or "").strip().lower() == (inv_num or "").strip().lower():
                    raise Exception("duplicate key value violates unique constraint uq_store_supplier_invoice")
            row["total_amount"] = grand_total
            row["grand_total"] = grand_total
            row["supplier_name"] = supplier_name
            self.pool.invoices[inv_id] = row
            if self.pool.insert_callback:
                await self.pool.insert_callback(row)
            return

        # INSERT INTO purchase_invoice_items
        if "INSERT INTO purchase_invoice_items" in sql_clean:
            import re
            m = re.search(r"INSERT\s+INTO\s+purchase_invoice_items\s*\(([^)]+)\)", sql_clean, re.IGNORECASE)
            if m:
                col_names = [c.strip().lower() for c in m.group(1).split(",")]
                row = dict(zip(col_names, params))
            else:
                row = {"id": params[0]}
            item_id = row.get("id")
            inv_id = row.get("purchase_invoice_id") or row.get("invoice_id")
            row["invoice_id"] = inv_id
            row["purchase_invoice_id"] = inv_id
            prod_name = row.get("product_name") or row.get("medicine_name") or row.get("raw_medicine_name")
            row["product_name"] = prod_name
            row["medicine_name"] = prod_name
            row["raw_medicine_name"] = prod_name
            qty = row.get("quantity") if row.get("quantity") is not None else row.get("received_quantity")
            row["quantity"] = qty
            row["received_quantity"] = qty
            rate = row.get("purchase_rate") if row.get("purchase_rate") is not None else row.get("unit_cost_price")
            row["purchase_rate"] = rate
            row["unit_cost_price"] = rate
            row["base_unit"] = row.get("unit") or row.get("base_unit") or "strip"
            row["tax_percent"] = row.get("tax_rate") if row.get("tax_rate") is not None else row.get("tax_percent") or 0.0
            self.pool.items.append(row)
            return

        # SELECT for suppliers
        if "FROM suppliers" in sql_clean and "WHERE" in sql_clean:
            sid, sname = params[:2]
            match = None
            for s in self.pool.suppliers.values():
                if sid and s["id"] == sid:
                    match = s
                    break
                if sname and s["name"].strip().lower() == sname.strip().lower():
                    match = s
                    break
            class Col:
                def __init__(self, name): self.name = name
            if match:
                self.description = [Col("id"), Col("name")]
                self._rows = [[match["id"], match["name"]]]
            else:
                self.description = []
                self._rows = []
            self._idx = 0
            return

        # INSERT INTO suppliers
        if "INSERT INTO suppliers" in sql_clean:
            sid = params[0]
            sname = params[1] if len(params) > 1 else params[0]
            self.pool.suppliers[sid] = {"id": sid, "name": sname}
            return

        # SELECT for products
        if "FROM products" in sql_clean and "WHERE" in sql_clean:
            pid, pname = params[:2]
            match = None
            for p in self.pool.products.values():
                if pid and p["id"] == pid:
                    match = p
                    break
                if pname and p["name"].strip().lower() == pname.strip().lower():
                    match = p
                    break
            class Col:
                def __init__(self, name): self.name = name
            if match:
                self.description = [Col("id"), Col("name")]
                self._rows = [[match["id"], match["name"]]]
            else:
                self.description = []
                self._rows = []
            self._idx = 0
            return

        # INSERT INTO products
        if "INSERT INTO products" in sql_clean:
            pid = params[0]
            pname = params[1] if len(params) > 1 else params[0]
            self.pool.products[pid] = {"id": pid, "name": pname}
            return

        # SELECT for purchase_orders
        if "FROM purchase_orders" in sql_clean:
            poid = params[0]
            po = self.pool.purchase_orders.get(poid)
            class Col:
                def __init__(self, name): self.name = name
            if po:
                self.description = [Col("id")]
                self._rows = [[po["id"]]]
            else:
                self.description = []
                self._rows = []
            self._idx = 0
            return

        # SELECT header by id
        if "FROM purchase_invoices" in sql_clean and ("WHERE id=%s" in sql_clean or "WHERE pi.id = %s" in sql_clean or "WHERE pi.id=%s" in sql_clean):
            inv_id, store_id = params[:2]
            inv = self.pool.invoices.get(inv_id)
            if inv and inv["store_id"] == store_id:
                class Col:
                    def __init__(self, name): self.name = name
                cols = list(inv.keys())
                for needed in ["id", "store_id", "supplier_id", "supplier_name", "po_id", "invoice_number", "invoice_date", "grand_total", "total_amount", "subtotal", "tax_amount", "ocr_image_url", "payment_status", "status", "idempotency_key", "created_at", "updated_at"]:
                    if needed not in cols:
                        cols.append(needed)
                self.description = [Col(c) for c in cols]
                self._rows = [[inv.get(c) for c in cols]]
            else:
                self.description = []
                self._rows = []
            self._idx = 0
            return

        # SELECT for duplicate invoice
        if "FROM purchase_invoices" in sql_clean and "invoice_number" in sql_clean and "ORDER BY" not in sql_clean and "COUNT" not in sql_clean:
            store_id = params[0]
            supp_ref = params[1]
            inv_num = params[3] if len(params) >= 4 else params[2]
            exclude_id = params[4] if len(params) >= 5 else (params[3] if len(params) == 4 and "id !=" in sql_clean else None)
            match = None
            for inv in self.pool.invoices.values():
                if inv.get("store_id") != store_id:
                    continue
                if exclude_id and inv.get("id") == exclude_id:
                    continue
                inv_supp = (inv.get("supplier_id") or inv.get("supplier_name") or "").strip().lower()
                inv_name = (inv.get("supplier_name") or "").strip().lower()
                req_supp = (supp_ref or "").strip().lower()
                supp_match = (inv_supp == req_supp or inv_name == req_supp)
                if supp_match and (inv.get("invoice_number") or "").strip().lower() == (inv_num or "").strip().lower():
                    match = inv
                    break
            class Col:
                def __init__(self, name): self.name = name
            if match:
                self.description = [Col("id"), Col("store_id"), Col("supplier_id"), Col("invoice_number"), Col("payment_status"), Col("created_at")]
                self._rows = [[match["id"], match["store_id"], match.get("supplier_id"), match.get("invoice_number"), match.get("payment_status"), match.get("created_at")]]
            else:
                self.description = []
                self._rows = []
            self._idx = 0
            return

        # SELECT for idempotency
        if "FROM purchase_invoices" in sql_clean and ("idempotency_key = %s" in sql_clean or "idempotency_key=%s" in sql_clean):
            store_id, idem_key = params[:2]
            match = None
            for inv in self.pool.invoices.values():
                if inv["store_id"] == store_id and inv["idempotency_key"] == idem_key:
                    match = inv
                    break
            class Col:
                def __init__(self, name): self.name = name
            if match:
                self.description = [Col("id"), Col("store_id")]
                self._rows = [[match["id"], match["store_id"]]]
            else:
                self.description = []
                self._rows = []
            self._idx = 0
            return

        # SELECT items by invoice_id
        if "SELECT" in sql_clean and "FROM purchase_invoice_items" in sql_clean and "FROM purchase_invoices" not in sql_clean and ("invoice_id" in sql_clean or "purchase_invoice_id" in sql_clean):
            inv_id = params[0]
            matched_items = [it for it in self.pool.items if it.get("invoice_id") == inv_id or it.get("purchase_invoice_id") == inv_id]
            class Col:
                def __init__(self, name): self.name = name
            cols = ["id", "invoice_id", "purchase_invoice_id", "product_id", "medicine_name", "quantity", "batch_number", "expiry_date", "received_quantity", "free_quantity", "base_unit", "mrp", "purchase_rate", "tax_percent", "line_total", "product_name"]
            self.description = [Col(c) for c in cols]
            self._rows = [[it.get(c) for c in cols] for it in matched_items]
            self._idx = 0
            return

        # COUNT
        if sql_clean.startswith("SELECT COUNT(*)") and "FROM purchase_invoices" in sql_clean:
            store_id = params[0]
            status = params[1] if len(params) > 1 else None
            count = sum(1 for inv in self.pool.invoices.values() if inv.get("store_id") == store_id and (not status or inv.get("status") == status or inv.get("payment_status") == status))
            class Col:
                def __init__(self, name): self.name = name
            self.description = [Col("count")]
            self._rows = [[count]]
            self._idx = 0
            return

        # SELECT list
        if "FROM purchase_invoices" in sql_clean and ("ORDER BY" in sql_clean or "LIMIT" in sql_clean):
            store_id = params[0]
            status = params[1] if ("payment_status" in sql_clean or "status=" in sql_clean) and len(params) >= 3 else None
            matched = [inv for inv in self.pool.invoices.values() if inv.get("store_id") == store_id]
            if status:
                matched = [inv for inv in matched if inv.get("status") == status or inv.get("payment_status") == status]
            class Col:
                def __init__(self, name): self.name = name
            cols = ["id", "store_id", "supplier_id", "supplier_name", "po_id", "invoice_number", "invoice_date", "subtotal", "tax_amount", "grand_total", "total_amount", "payment_status", "status", "created_at", "updated_at", "total_items", "unmatched_items"]
            self.description = [Col(c) for c in cols]
            rows = []
            for inv in matched:
                item_count = sum(1 for it in self.pool.items if it.get("purchase_invoice_id") == inv.get("id") or it.get("invoice_id") == inv.get("id"))
                r_dict = dict(inv)
                r_dict["total_items"] = item_count
                r_dict["unmatched_items"] = sum(1 for it in self.pool.items if (it.get("purchase_invoice_id") == inv.get("id") or it.get("invoice_id") == inv.get("id")) and not it.get("product_id"))
                rows.append([r_dict.get(c) for c in cols])
            self._rows = rows
            self._idx = 0
            return

        # UPDATE purchase_invoices
        if "UPDATE purchase_invoices SET" in sql_clean:
            inv_id = params[-2]
            store_id = params[-1]
            if inv_id in self.pool.invoices:
                inv = self.pool.invoices[inv_id]
                set_part = sql_clean.split("SET", 1)[1].split("WHERE", 1)[0].strip()
                set_cols = [c.split("=")[0].strip() for c in set_part.split(",")]
                for col, val in zip(set_cols, params[:-2]):
                    inv[col] = val
            return

        # DELETE FROM purchase_invoice_items
        if "DELETE FROM purchase_invoice_items" in sql_clean:
            inv_id = params[0]
            self.pool.items = [it for it in self.pool.items if it.get("invoice_id") != inv_id and it.get("purchase_invoice_id") != inv_id]
            return

        self._rows = []
        self._idx = 0

    async def fetchone(self):
        if self._idx < len(self._rows):
            row = self._rows[self._idx]
            self._idx += 1
            return row
        return None

    async def fetchall(self):
        rows = self._rows[self._idx:]
        self._idx = len(self._rows)
        return rows


class MockTransaction:
    def __init__(self, conn):
        self.conn = conn
        self.inv_snapshot = None
        self.items_snapshot = None

    async def __aenter__(self):
        self.inv_snapshot = dict(self.conn.pool.invoices)
        self.items_snapshot = list(self.conn.pool.items)
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        if exc_type is not None:
            self.conn.pool.invoices = self.inv_snapshot
            self.conn.pool.items = self.items_snapshot


class MockConn:
    def __init__(self, pool):
        self.pool = pool

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        pass

    def cursor(self):
        return MockCursor(self.pool)

    def transaction(self):
        return MockTransaction(self)

    async def execute(self, sql: str, params=None):
        cur = MockCursor(self.pool)
        await cur.execute(sql, params)


class MockPgPool:
    def __init__(self, insert_callback=None):
        self.invoices = {}
        self.items = []
        self.suppliers = {}
        self.products = {}
        self.purchase_orders = {}
        self.insert_callback = insert_callback
        self.fail_error = None

    def connection(self):
        return MockConn(self)

    async def close(self):
        pass
