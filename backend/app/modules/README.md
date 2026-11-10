# Pharmacy Application Backend Modules

Each module has its own router and service. The active API router in `app/api/router.py` registers the module routes under the `/api` and `/api/v1` prefixes. Require authentication and enforce store-level authorization before exposing shop data. PostgreSQL is the primary database; use `backend/schema.sql` and `python scripts/init_db.py` to provision it.

## Architectural Pattern: Modular Monolith
All backend modules adhere to the layered structure:
```text
HTTP Request -> Router -> Service -> Repository -> Database
```

Shared cross-cutting infrastructure is centralized under `app/common/`.
