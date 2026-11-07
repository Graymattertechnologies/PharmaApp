# Customers, Refills & Prescriptions

**Status:** Implemented, including customer-scoped prescription photo upload and viewing.

Customer records, Udhaar opening balances, medicine refills, WhatsApp reminder
scheduling with Telugu/English templates, and customer prescription-photo management.

## Scope
- Customers: name (+ "garu" honorific), optional mobile (+91, 10 digits), WhatsApp
  same-as-mobile flag, reminder language (Telugu/English), WhatsApp consent,
  delivers-to-home, address/landmark, notes, opening Udhaar balance.
- Refills: per-customer regular medicine, quantity, repeat (15/30/60/custom days),
  first due date, reminder offset (on due day / 3 days before), next-due math and
  a Delivered action that advances the due date once.
- Reminders: scheduling state, send count / next send time, repeat until Delivered,
  Telugu/English wording, Send now and Call actions. Delivery is delegated to
  Module 10 through an interface.
- Prescriptions: owners can upload, view, and replace JPG/JPEG/PNG images from the
  customer profile. Image bytes are stored in the configured local storage directory;
  the existing prescription record stores an opaque reference scoped to store/customer.

## Rules
- Follow `docs/api-conventions.md` and `docs/data-and-stock-rules.md`.
- All routes are under `/api/v1/stores/{store_id}/...`; authentication and
  store-level authorization are enforced server-side.
- Opening Udhaar balances are written through Module 9's ledger interface, never as
  a bare customer field.
- Delivered never edits stock directly; stock (if any) must change through Module 5's
  inventory movement service.
- Every document carries `store_id`, `created_at` and `updated_at`.

## Collections
- `customers` - unique partial index `(store_id, mobile)` where `mobile` is a string.
- `refills` - index `(store_id, next_due_date)`; `(store_id, customer_id)`.
- `reminder_events` - index `(store_id, refill_id)`. Send/call log.
- `prescriptions` - index `(store_id, customer_id)`.
- `idempotency_keys` - unique `(store_id, scope, key)`.

## Endpoints
| Method | Path | Notes |
|---|---|---|
| POST | `/stores/{store_id}/customers` | 201; `Idempotency-Key` required; duplicate mobile -> 409 with existing name |
| GET | `/stores/{store_id}/customers` | `search`, `filter=all\|refill_due\|owes`; returns items + counts; masked phones |
| GET | `/stores/{store_id}/customers/{customer_id}` | 200/404 |
| PATCH | `/stores/{store_id}/customers/{customer_id}` | 200/404/409 |
| POST | `/stores/{store_id}/customers/{customer_id}/archive` | soft-delete: hides from list, stops active refills, keeps records; idempotent |
| POST | `/stores/{store_id}/customers/{customer_id}/restore` | undo archive; refills stay stopped |
| POST | `/stores/{store_id}/customers/{customer_id}/refills` | 201; `Idempotency-Key` required |
| GET | `/stores/{store_id}/customers/{customer_id}/refills` | list a customer's refills |
| GET | `/stores/{store_id}/refills/due` | `bucket=due\|today\|late\|this_week\|delivered` |
| POST | `/stores/{store_id}/refills/{refill_id}/delivered` | 200; `Idempotency-Key` required; advances due date once |
| GET | `/stores/{store_id}/refills/{refill_id}/reminders` | reminder/call event log |
| POST | `/stores/{store_id}/refills/{refill_id}/reminders/send-now` | 200; `Idempotency-Key` required |
| POST | `/stores/{store_id}/refills/{refill_id}/reminders/call` | logs a call action |
| POST | `/stores/{store_id}/customers/{customer_id}/prescriptions` | 202 metadata endpoint |
| GET | `/stores/{store_id}/customers/{customer_id}/prescriptions` | Prescription metadata, scoped to customer |
| POST | `/stores/{store_id}/customers/{customer_id}/prescriptions/photo` | Multipart image upload; JPG/JPEG/PNG, max 10 MB; updates the customer's existing prescription when replacing |
| GET | `/stores/{store_id}/customers/{customer_id}/prescriptions/photo` | Streams the selected customer's stored image |

Error shape is `{"detail": "...", "code": "STABLE_CODE"}`.

## Cross-module interfaces
Defined as Protocols in `interfaces.py`; wired via app state and overridable in tests.
- **Module 1** `StoreAccessProvider`: `authorize(...)`, `get_store_profile(...)`.
  Until Module 1 ships, a development fallback reads `X-User-Id` and `X-Store-Role`
  (`owner`/`manager`/`staff`) and `X-Store-Name`.
- **Module 2** `CatalogueService`: `get_medicine`, `search_medicines`.
- **Module 5** `InventoryService`: `post_movement` (used only if stock must change).
- **Module 9** `UdhaarService`: `create_opening_balance`, `get_outstanding_balance`.
- **Module 10** `NotificationService`: `deliver` (module 8 owns wording/scheduling;
  Module 10 owns sending).

Services are attached to `app.state` (e.g. `app.state.catalogue_service`). Requests
that need an unconfigured service return `503` with a stable code.

## Setup
PostgreSQL is the target persistence backend. Configure a private `DATABASE_URL`
and `DATABASE_BACKEND=postgresql` in `backend/.env`. Prescription images are
stored under `PRESCRIPTION_STORAGE_DIR` (default `data/prescriptions`) and should
use protected persistent storage in deployment.

The migration chain is `20261022_0001` -> `20261023_0002` -> `20261023_0003`.
The migration files are prepared but unapplied. Obtain database-owner approval
before running `alembic upgrade head` from `backend/`. No MongoDB data migration
is included. Unit tests use in-memory repositories and synthetic fixtures.

## Tests
`pytest` from `backend/`: validation, duplicate-mobile 409, store isolation,
permission 403, idempotent create and Delivered, due-date math at month ends,
reminder repeat/stop, and name-only customer.
