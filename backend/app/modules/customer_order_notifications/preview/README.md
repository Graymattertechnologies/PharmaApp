# Module preview

Runs **only** the Customer Order Notification module with sample data, so you can see and try it without starting
the whole app or touching the team's database.

## Run it (from the pharmacy-app root, in two terminals)

```powershell
cd backend
python -m app.modules.customer_order_notifications.preview.server
```
This serves the API at http://127.0.0.1:8010 (docs at http://127.0.0.1:8010/docs).

```powershell
cd frontend
flutter run -d chrome -t lib/modules/customer_order_notifications/preview/main.dart
```
Chrome opens on **Customer orders**. The purple button switches the labels between Telugu and English.

## What the preview uses

| Part | In the preview |
|---|---|
| Module API (`/stores/{store_id}/special-orders`) | the module's real code |
| Customers and medicines API | the app's real `customers_refills_prescriptions` router and seed catalogue |
| Database | a SQLite file in the system temp folder, `customer_orders_preview.sqlite`, with 3 sample customers. It never uses `DATABASE_URL` and writes nothing into the repo |
| Login | development headers (`X-Store-Role`, default `owner`), as when the app runs locally |
| Udhaar balance, WhatsApp delivery | harmless fakes. Messages go out via WhatsApp click-to-chat from the app, as in the real app |

### Sample customers

| Customer | WhatsApp consent | Message language |
|---|---|---|
| Lakshmi | yes | Telugu |
| Ravi Kumar | yes | English |
| Sita | **no** (messages are blocked) | Telugu |

## Options

| Setting | Effect |
|---|---|
| `$env:CUSTOMER_ORDERS_PREVIEW_RESET = "1"` | start again with fresh sample data |
| `$env:CUSTOMER_ORDERS_PREVIEW_PORT = "8020"` | use another port; then pass `--dart-define=API_BASE_URL=http://127.0.0.1:8020/api/v1` to Flutter |
| `$env:CUSTOMER_ORDERS_PREVIEW_DB = "<sqlalchemy async url>"` | store the preview data somewhere else |
| `--dart-define=STORE_ROLE=staff` (Flutter) | read-only role: saving changes is refused |

On Windows with Smart App Control, set `$env:DISABLE_SQLALCHEMY_CEXT_RUNTIME = "1"` before starting the backend if
SQLAlchemy's compiled extension is blocked.
