# Customer Order Notifications - M13 (special orders)

A customer asks for medicines that are out of stock. The pharmacist orders them from a supplier and then sends the
customer three WhatsApp notifications, each one editable before it is sent:

1. **Order placed**: the medicines, quantities and an optional note.
2. **ETA update**: when each medicine is expected (medicines can have different ETAs), including any delay with
   its reason and new date. This works even when the order has only one medicine.
3. **Ready to collect**: the medicines the pharmacist has verified, plus any that are delayed or still on the way.

Messages go out through **WhatsApp click-to-chat**, the same way refill and udhaar reminders do:
1. The backend renders the default text, in the customer's preferred language (`reminder_language`).
2. The pharmacist can switch it between Telugu and English and edit it in the app.
3. The app opens `wa.me` and staff press Send in WhatsApp.
4. The app asks "Did you send it?". Only **Yes, sent** records the final text here.

No WhatsApp or SMS API is called.

## Try it on its own (module preview)

```powershell
cd backend;  python -m app.modules.customer_order_notifications.preview.server        # http://127.0.0.1:8010/docs
cd frontend; flutter run -d chrome -t lib/modules/customer_order_notifications/preview/main.dart
```
The preview uses its own SQLite file in the temp folder with 3 sample customers, and never touches `DATABASE_URL`. See
[preview/README.md](preview/README.md).

## Files

| Path | Role |
|---|---|
| `router.py` | the 8 endpoints below. Uses `require_store_access`, `ensure_read` / `ensure_write` and `ApiError` from `customers_refills_prescriptions.dependencies` |
| `schemas.py` | Pydantic request and response models |
| `models.py` | SQLAlchemy tables on the shared `app.db.models.Base` |
| `storage.py` | database access through `app.db.postgres.get_db_session` (one transaction per request) |
| `templates.py` | default Telugu/English text for the 3 messages (one sentence per medicine, by status) |
| `preview/` | runs only this module with sample data |
| Frontend: `frontend/lib/modules/customer_order_notifications/` | screens (list, new order, details, editable send sheet), API client, Telugu/English labels, and a theme copied from Module 12's |

## Endpoints

All endpoints are under `/api/v1/stores/{store_id}/special-orders` (also served under `/api`).

| Method | Path | Notes |
|---|---|---|
| POST | `` | Create an order with items. Requires `Idempotency-Key`. Returns 201 |
| GET | `` | List orders. Filters: `status`, `customer_id` |
| GET | `/{order_id}` | Order with its items, plus `last_message_kind` and `last_message_at` |
| PATCH | `/{order_id}` | Change `po_ref` or `note`, or set `status` to `collected` (only from `ready`) or `cancelled` |
| PATCH | `/{order_id}/items/{item_id}` | Change `status` (`ordered`, `delayed`, `arrived`, `verified`), `eta_days` (0–365; also sets `expected_date`) or `delay_note` |
| GET | `/{order_id}/messages/{kind}/preview?language=te\|en` | Default text, plus `can_send` and `blocked_reason`. Language defaults to the customer's `reminder_language` |
| POST | `/{order_id}/messages` | `{kind, language, text}`. Requires `Idempotency-Key`. Records the edited text that was sent. Returns 201 |
| GET | `/{order_id}/messages` | Sent-message history, newest first |

The `kind` value is one of `order_placed`, `eta_update` or `ready_to_collect`.

## Rules

- **Auth:** same as the Group 3 modules. Reads use `ensure_read` (owner, manager, staff). Writes use `ensure_write`
  (owner, manager).
- **Medicines:** each item needs `medicine_name`, which is what the messages use. `medicine_id` is an optional
  reference that is stored **without** a catalogue check. The catalogue wired into the app (`SeedCatalogueService`)
  only knows 10 demo IDs, and out-of-stock items are often not in the catalogue at all.
- **Medicine status:**
  - `ordered`: waiting for the supplier; has "arrives in N days".
  - `delayed`: has a reason, and the app adds "delayed by N days" to the current expected date.
  - `arrived`: at the pharmacy.
  - `verified`: arrived and checked by the pharmacist. In the app, this is the **Verified by pharmacist** tick under
    *Arrived*.
- **Customer:** must exist (404 `CUSTOMER_NOT_FOUND`) and must not be archived (409 `CUSTOMER_ARCHIVED`).
- **Sending a message:** any of these blocks it with a 409. The preview reports the same reasons in `blocked_reason`
  instead of returning an error.
  - `ORDER_CLOSED`: the order is collected or cancelled.
  - `REMINDER_OPTED_OUT`: the customer has no WhatsApp consent.
  - `REMINDER_INVALID_PHONE`: the customer's mobile is not a valid Indian number.
  - `NO_ETA_SET`: an ETA update needs at least one medicine with an ETA or marked delayed.
  - `NO_VERIFIED_ITEMS`: a ready-to-collect message needs at least one verified medicine.
- **Order status:** `ordered` → `eta_shared` (after an ETA update) → `ready` (after ready to collect) → `collected`.
  A message never moves an order backwards. An order can be `cancelled` at any time before it is closed, and
  collected or cancelled orders are locked.
- **Idempotency:** the same key with the same payload returns the original record. The same key with a different
  payload returns 409 `IDEMPOTENCY_KEY_REUSED`.
- **Errors:** responses use the Group 3 shape, `{"detail": "...", "code": "..."}`.

## Tables

Defined in `models.py` on the shared `app.db.models.Base`. Two ways to create them:
- `python -m scripts.init_db` creates them through `create_all`, once `init_db.py` imports this module's models (a
  one-line change).
- Alembic: migration `backend/migrations/versions/20261111_0004_special_orders.py`
  (`down_revision = 20261023_0003`).

| Table | Key columns |
|---|---|
| `special_orders` | `id`, `store_id`, `customer_id` (FK to `customers.id`, RESTRICT), `status`, `po_ref`, `note`, `created_by`, `idempotency_key` (unique per store), `request_hash` |
| `special_order_items` | `(store_id, order_id)` (FK to `special_orders`, CASCADE), `position`, `medicine_id?`, `medicine_name`, `quantity > 0`, `unit`, `status`, `eta_days?` (0–365), `expected_date?`, `delay_note?` |
| `special_order_messages` | `(store_id, order_id)` (FK, CASCADE), `customer_id`, `kind`, `language`, `message` (the final text), `channel`, `status = sent_manual`, `sent_by`, `sent_at`, `idempotency_key` (unique per store) |

The customer foreign key is on `customers.id`, the primary key in both `customers` layouts in the repo (`schema.sql`
and `app/db/models.py`), so the table always creates. Store scoping is enforced in the API.

## Not included yet

- Medicines are verified by hand in the app. They aren't verified automatically from goods receipts.
- There are no per-store editable templates. The defaults are in `templates.py`, and the Telugu text needs review by a
  native speaker.
- There is no real WhatsApp or SMS delivery through `NotificationService.deliver`.
