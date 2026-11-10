# Module 3: Medicine Catalogue, Search & Units

**Status:** Implemented (Authoritative Master Catalogue).

## Scope
Authoritative medicine master catalogue, multi-field search engine, and unit conversion system for Indian retail pharmacy operations.

## Architecture
Follows the modular-monolith `Router -> Service -> Repository -> Database` architecture:
- `router.py`: Thin HTTP routing for `/api/v1/products`
- `schemas.py`: Pydantic request and response models
- `service.py`: Business logic, duplicate checks, ranking, unit conversions
- `repository.py`: Queries on the `products` collection
- `models.py`: Internal domain models

## Endpoints
- `POST /api/v1/products`: Create a new medicine entry
- `GET /api/v1/products`: List medicines with filters (status, category, form, scope)
- `GET /api/v1/products/search`: Multi-attribute fuzzy search (name, generic name, manufacturer)
- `GET /api/v1/products/{product_id}`: Retrieve detailed medicine record
- `PATCH /api/v1/products/{product_id}`: Update medicine attributes
- `POST /api/v1/products/{product_id}/deactivate`: Soft deactivation
- `POST /api/v1/products/convert`: Pack and loose-unit conversion calculator

## Rules
- Follow the PostgreSQL and API guidance in the repository README and `docs/database-setup.md`.
- Enforce authentication and store-level authorization on the backend.
- Add tests for success, validation errors, permissions, retries, and relevant integration paths.
- Update this README when endpoints, collections, environment variables, or setup steps are added.
