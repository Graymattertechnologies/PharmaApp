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

Opening balances submitted through the Customer create endpoint are recorded
in this same ledger. The customer document remains the source for names, phone
numbers, reminder preferences, and archive state; no duplicate customer is
created by Udhaar.

## Integration and database setup

Store authorization is injected through `StoreAccessProvider`. Until the
authentication module supplies that provider, the scaffold header fallback is
restricted to development mode and production requests fail closed.

Configure a private `DATABASE_URL` and `DATABASE_BACKEND=postgresql` in
`backend/.env`. The migration chain is `20261022_0001` -> `20261023_0002` ->
`20261023_0003`. The files are prepared but unapplied; obtain database-owner
approval before running `alembic upgrade head` from `backend/`. A reminder
history row means staff confirmed the action; it does not mean WhatsApp delivery
occurred.
