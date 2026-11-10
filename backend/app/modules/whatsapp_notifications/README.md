# WhatsApp & Notifications (Module 10)

**Status:** Implemented

## Scope
Bilingual (Telugu & English) WhatsApp message templates, manual and guided bulk WhatsApp reminder logging, refill reminder dispatch, and Udhaar WhatsApp reminder status tracking.

## Endpoints
- `GET /api/v1/stores/{store_id}/whatsapp/templates`
- `GET /api/v1/stores/{store_id}/whatsapp/udhaar-reminders/status`
- `GET /api/v1/stores/{store_id}/refills/{refill_id}/reminders`
- `POST /api/v1/stores/{store_id}/refills/{refill_id}/reminders/send-now`
- `POST /api/v1/stores/{store_id}/refills/{refill_id}/reminders/manual-sent`
- `POST /api/v1/stores/{store_id}/refills/{refill_id}/reminders/call`
- `POST /api/v1/stores/{store_id}/customers/{customer_id}/reminder-logs/manual-sent`
- `GET /api/v1/stores/{store_id}/udhaar/reminders/status`
- `POST /api/v1/stores/{store_id}/udhaar/{customer_id}/reminder`
