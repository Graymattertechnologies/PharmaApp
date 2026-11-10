# Outward Sales Report Scanning & Stock Deduction (Module 8 / Member 7)

**Status:** Implemented & Verified (Clean Modular Monolith Architecture).

## Overview
This module automates the ingestion of end-of-day counter sales registers and sheets via camera scan or image upload, extracts medicine line items via OCR, matches lines to catalogue entries with confidence scores, and executes atomic FEFO (First-Expiry-First-Out) stock deductions via the Authoritative Inventory Service.

## Architecture & Responsibilities
- **`router.py`**: Thin presentation layer handling HTTP routing, request validation, idempotency header forwarding, and standard HTTP responses.
- **`service.py`**: Business domain logic orchestrating OCR extraction, fuzzy catalogue matching, loose-unit conversions (e.g., strips to loose tablets), upfront all-or-nothing stock availability validation, and stock deduction delegation.
- **`repository.py`**: Data access layer managing persistence with support for PostgreSQL (via `app_documents`) and durable fallback store. Enforces logical deletion only (`is_deleted=True`) and immutable audit log persistence.
- **`schemas.py`**: Pydantic v2 domain contracts, request/response models, audit log payloads, and status enumerations.
- **`models.py`**: Domain database entities with required audit fields (`store_id`, `product_id`, `batch_id`, `created_by`, `created_date`, `modified_by`, `modified_date`, `is_deleted`).

## API Endpoints
- `POST /api/v1/sales-reports/scan` — Uploads and extracts report lines into a draft.
- `GET /api/v1/sales-reports` — Lists reports with status and pagination filters (`skip`, `limit`, `store_id`, `status`).
- `GET /api/v1/sales-reports/{report_id}` — Retrieves report details and line items.
- `PUT /api/v1/sales-reports/{report_id}/lines` — Resolves/edits line items and triggers audit logging.
- `POST /api/v1/sales-reports/{report_id}/confirm-and-post` — All-or-nothing FEFO confirmation and stock deduction (idempotent).
- `GET /api/v1/sales-reports/{report_id}/receipt` — Retrieves confirmation receipt.
- `POST /api/v1/sales-reports/{report_id}/reject` — Rejects draft without stock changes.
- `DELETE /api/v1/sales-reports/{report_id}` — Performs logical deletion (soft-delete). Hard deletion is prohibited.
- `GET /api/v1/sales-reports/{report_id}/audit-trail` — Retrieves full immutable lifecycle audit trail.

## Inventory Integration
Stock deduction strictly calls the canonical inventory module at `app.modules.inventory_batches_stock_ledger.service.InventoryService`. Partial deductions on stock shortage are completely prevented via upfront validation.
