# Module 4: Purchase Invoice Scanning & Inward

Owner: Member 4

Status: Phase 4 removes purchase-invoice AWS OCR; manual draft entry is available; store authorization remains pending

Backend Prefix: `/api/v1/stores/{store_id}/purchase-invoices`

Frontend Namespace: `lib/modules/purchase_invoice_scanning/`

---

## 1. Module Overview & Purpose

The **Purchase Invoice Scanning & Inward** module automates and streamlines the ingestion of supplier purchase invoices into the pharmacy management system. It provides:
1. **Invoice File Upload & Secure Storage**: Uploading supplier invoices (PDF, JPEG, PNG, WEBP) with document validation.
2. **OCR Extraction Pipeline**: OCR is intentionally unavailable; uploaded invoices remain blank drafts until manually entered.
3. **Interactive Review & Correction**: Human-in-the-loop review interface allowing pharmacists to verify and correct extracted details and match line items against the medicine catalogue.
4. **Catalogue & Supplier Matching**: Disambiguation and linkage to existing catalogue medicines (Module 2) and suppliers (Module 3).
5. **Invoice Validation & Strict Confirmation**: Validation of totals, taxes, batch codes, and duplicate invoice detection (`store_id` + `supplier_id` + `invoice_number`).
6. **Stock Inward Integration**: Posting confirmed purchases to the authoritative Stock Ledger (Module 5) via controlled, idempotent stock-in transactions.

---

## 2. Inviolable Safety & Data Integrity Rules

1. **Draft Invariance**: Uploading an invoice, running OCR, or saving/editing drafts **never changes stock**.
2. **Explicit Human Confirmation**: Stock movements are posted **only** when an authorized user explicitly reviews and confirms the purchase.
3. **Idempotent Posting**: Every confirmation requires an `Idempotency-Key` preventing duplicate purchases or double-posting stock upon network retries.
4. **Append-Only Stock Ledger**: Inward stock movements are recorded via the central stock ledger service (Module 5). Confirmed purchases are immutable; errors must be corrected through formal reversals/adjustments.
5. **Traceability**: An auditable link is maintained between the original invoice file, OCR draft output, user adjustments, confirmation record, and stock ledger entries.
6. **Tenant Isolation**: Every API endpoint and database query is strictly scoped by `store_id` with server-side authorization.

---

## 3. Integration Boundaries & Dependencies

| Upstream / Downstream Module | Interface / Boundary | Contract & Dependency Status |
|---|---|---|
| **Module 1: Authentication & Roles** | Approved authentication and store-membership dependency from Module 1 (not yet defined) | Blocked: Module 1 is a scaffold; invoice routes currently have no authentication or store-authorization dependency. |
| **Module 2: Medicine Catalogue** | Product Search & Synonym Matching | Matches invoice line item descriptions to catalogue products and base units. |
| **Module 3: Suppliers & Purchase Orders** | Supplier Lookup & PO Association | Verifies supplier identity and allows linking invoice to purchase orders. |
| **Module 5: Inventory & Stock Ledger** | Inward Movement Service | Authoritative destination for confirmed stock-in transactions with batch details. |

Module 1 and Module 5 are scaffolds. Do not treat a `store_id` URL path as authorization. Production access must remain blocked until the Module 1 owner provides an approved authentication and store-membership dependency. Module 4 does not substitute a local authorization implementation.

The integration seam is at the Module 4 route boundary: the approved Module 1 dependency must establish the authenticated principal and permission to access the requested store before route handling. No dependency name, token format, user identity, or membership rule is assumed here because no approved contract exists yet.

---

## 4. Planned Endpoints (`/api/v1/stores/{store_id}/purchase-invoices`)

- `GET /connectivity` — Module connectivity and route health check.
- `POST /upload` — Upload invoice file (PDF/Image), create traceable invoice record. Duplicate file hashes and duplicate supplier/invoice references return `409`.
- `POST /manual` — Validate supplier, invoice, line-item and financial details and save a `REVIEW_REQUIRED` draft without stock changes.
- `POST /{invoice_id}/process` — Returns `503 OCR_NOT_CONFIGURED`; no OCR provider is configured.
- `GET /` — List store purchase invoices with statuses, dates, and suppliers.
- `GET /{invoice_id}` — Get invoice details and extracted draft.
- `GET /{invoice_id}/file` — Stream secure invoice preview file.

Saved-draft editing, confirmation, and stock posting endpoints are not implemented. Manual entry allows users to edit line items before saving. Upload and manual draft creation do not modify stock.

## Upload storage and deployment notes

- Supported files: PDF, JPEG, PNG, WEBP; maximum file size: 10 MiB.
- Request streaming is bounded to the file limit plus multipart overhead. Files are stored under the backend's private `uploads/purchase_invoices/` directory unless `PURCHASE_INVOICE_UPLOAD_DIR` is configured.
- The API detects duplicate file content and supplier-name/invoice-number references within a store and returns `409 Conflict`.
- File extensions are checked against detected file content; an absent invoice date remains unset, and a malformed supplied date is rejected rather than replaced with today's date.
- `init_purchase_invoice_indexes()` defines a unique partial index for store/file-hash pairs. It has been initialized and read back in the configured development database. Before production deployment, check for duplicate active file hashes and coordinate the index migration.
- The upload and preview routes currently lack authentication and store-level authorization because Module 1 is not implemented. Do not expose these routes in a production environment until the owning module supplies the approved dependency.

## Manual draft entry (Phase 4)

- Manual entry requires a supplier name, invoice number, and at least one medicine line with batch, expiry, quantity, unit, pack size, and unit price. GSTIN, invoice date, discounts, taxes, totals, and notes are optional where the model supports them.
- Line quantity/price, discount, tax, MRP, expiry, and total-consistency rules are validated before a draft is persisted. Blank upload metadata and financial totals remain unset; generated supplier or invoice placeholders are not used.
- Manual invoices are stored as `REVIEW_REQUIRED` drafts in the existing `purchase_invoices` collection. The endpoint does not call inventory or ledger services.
- Purchase-invoice AWS Textract and S3 OCR support has been removed. The processing endpoint returns an explicit `503 OCR_NOT_CONFIGURED` response; no alternative OCR service is used.
- The supplier/invoice unique index now excludes empty metadata, so startup replaces the previous index definition if required. This operation drops only the obsolete index and preserves all invoice records.
- Upload and manual-entry routes remain unauthenticated because the approved Module 1 store-authorization dependency is not available. Do not expose the routes to production until that dependency is integrated.
---

## 5. Development & Testing Commands

From `backend/`:
```bash
# Activate virtual environment
.\.venv\Scripts\activate

# Run backend tests
.\.venv\Scripts\python -m pytest tests/test_purchase_invoice_scanning_scaffold.py -v
```

From `frontend/`:
```bash
flutter test
```
