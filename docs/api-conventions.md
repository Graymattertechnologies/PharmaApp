# API Conventions

- Prefix all application feature routes with the canonical `/api/v1` prefix.
- Use JSON request/response bodies and plural resource names where practical.
- Scope store-specific data under `/stores/{store_id}/...`; server-side authorization must verify the signed-in user can access that store via `verify_store_access`.
- Validate request fields and base units on the backend; do not trust frontend-only validation.
- Standard HTTP status codes:
  - `200` OK (reads and updates)
  - `201` Created
  - `204` No Content (soft deletions)
  - `400` Bad Request (workflow/state invalid)
  - `401` Unauthorized (authentication missing)
  - `403` Forbidden (store access denied)
  - `404` Not Found (missing resource)
  - `409` Conflict (duplicate unique identifiers / codes)
  - `422` Unprocessable Entity (validation errors, insufficient stock)
  - `503` Service Unavailable (`DATABASE_NOT_CONFIGURED`, `DATABASE_UNAVAILABLE`)
- Return a stable error shape:
  ```json
  {
    "detail": "Human-readable explanation",
    "code": "STABLE_ERROR_CODE"
  }
  ```
- Use an idempotency key (`Idempotency-Key` header) for retryable create/confirm operations that must not be applied twice.
- Standard pagination format:
  - Query parameters: `page=1`, `page_size=20` (max 100)
  - Response envelope:
    ```json
    {
      "items": [],
      "total": 120,
      "page": 1,
      "page_size": 20,
      "has_next": true
    }
    ```
- Enforce logical deletion only: business records are flagged with `is_deleted: True`, never hard deleted.
- Never return credentials, secrets, internal stack traces, or cross-store data.
