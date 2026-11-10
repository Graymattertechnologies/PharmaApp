# Udhaar / Credit & Payments

Store-scoped credit and payment history for the existing Customers module.

## API

All routes use `/api/v1/stores/{store_id}/udhaar` and the existing store access
headers/auth dependency.

- `GET /` and `GET /summary`: active balances, total outstanding, customer count,
  overdue count, pending date, and age in days. Oldest unpaid credit sorts first.
- `GET /{customer_id}`: customer ledger and current balance, including fully paid
  histories.
- `POST /`: create a credit entry for an existing customer.
- `POST /{customer_id}/payments`: record a payment. Payments above the current
  balance are rejected with `409 PAYMENT_EXCEEDS_BALANCE`.

Credit/payment creates require `Idempotency-Key`. All entries are append-only.
The active list treats an account as overdue after 30 days from its oldest
unpaid credit. Payments are allocated oldest-credit-first for the pending date.

## Database

PostgreSQL stores one `udhaar_accounts` row per store/customer and append-only
`udhaar_transactions` rows. Amounts use integer paise to avoid floating-point
rounding errors. Composite store/customer foreign keys tie ledger rows to the
existing customer ID.

## Rules
- Follow the PostgreSQL and API guidance in the repository README.
- Enforce authentication and store-level authorization on the backend.
- Add tests for success, validation errors, permissions, retries, and relevant integration paths.
