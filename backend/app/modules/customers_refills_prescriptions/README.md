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
- Follow the PostgreSQL and API guidance in the repository README.
- All routes are under `/api/v1/stores/{store_id}/...`; authentication and
  store-level authorization are enforced server-side.
- Opening Udhaar balances are written through Module 9's ledger interface, never as
  a bare customer field.
- Delivered never edits stock directly; stock (if any) must change through Module 5's
  inventory movement service.
- Every document carries `store_id`, `created_at` and `updated_at`.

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
| POST | `/stores/{store_id}/customers/{customer_id}/prescriptions/photo` | Multipart image upload; JPG/JPEG/PNG, max 10 MB |
| GET | `/stores/{store_id}/customers/{customer_id}/prescriptions/photo` | Streams the selected customer's stored image |
