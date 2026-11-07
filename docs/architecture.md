# Architecture & Engineering Standards

```mermaid
flowchart TD
    U["Mobile-first Flutter Frontend"] -->|HTTPS JSON REST| API["FastAPI Backend (Canonical /api/v1)"]
    API --> AUTH["Store Authorization & User Context (app/common/auth.py)"]
    API --> ROUTER["Canonical Router (app/api/v1/router.py)"]
    ROUTER --> MOD3["Module 3: Catalogue & Unit Conversion"]
    ROUTER --> MOD2["Module 2: Authoritative Inventory & Batches"]
    ROUTER --> MOD4["Module 4: Suppliers & Purchase Orders"]
    MOD3 --> SVC3["Catalogue Service"]
    MOD2 --> SVC2["Inventory Service (FEFO)"]
    MOD4 --> SVC4["Purchase Order Service"]
    SVC3 --> REP3["Catalogue Repository"]
    SVC2 --> REP2["Inventory Repository"]
    SVC4 --> REP4["Supplier PO Repository"]
    REP3 --> DB[("MongoDB Collections")]
    REP2 --> DB
    REP4 --> DB
```

## Layered Modular Monolith
The architecture strictly enforces:
```text
Router -> Service -> Repository -> Database
```

1. **Router Layer (`router.py`)**:
   - Thin HTTP concerns only (request parameter parsing, status code selection).
   - Validates store authorization via `verify_store_access`.
   - Delegates all business execution to the Service layer.

2. **Service Layer (`service.py`)**:
   - Authoritative business rules, domain invariants, and validations.
   - Raises structured domain exceptions from `app.common.exceptions` (e.g. `ValidationException`, `ConflictException`, `NotFoundException`, `InsufficientStockException`).
   - Does NOT run database queries directly; calls the Repository layer.

3. **Repository Layer (`repository.py`)**:
   - Encapsulates all database collection queries and updates.
   - Enforces logical deletion (`is_deleted: True`, never hard delete).
   - Stamps audit fields (`created_date`, `modified_date`, `created_by`, `modified_by`, `store_id`).
   - Fails fast with `DatabaseNotConfiguredException` (503) if the database is unconfigured. Never falls back silently to in-memory data structures in production.

4. **Shared Common Infrastructure (`backend/app/common/`)**:
   - `exceptions.py`: Application exception hierarchy.
   - `error_handlers.py`: Standardizes errors to `{"detail": "...", "code": "..."}`.
   - `audit.py`: Reusable audit stamping and soft delete filters.
   - `auth.py`: Centralized `get_current_user` and `verify_store_access`.
   - `pagination.py`: Reusable pagination query params and `PaginatedResponse[T]`.
   - `logging.py`: Structured application logging without credential leakage.

5. **Shared Frontend API Client (`frontend/lib/core/api/api_client.dart`)**:
   - Single central client for all feature modules.
   - Centralizes base URL configuration, auth token headers, idempotency keys, timeouts, JSON serialization, and error mapping into `ApiException(message, code, statusCode)`.
