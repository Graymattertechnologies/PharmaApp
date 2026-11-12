"""Checks the Customer Order Notification router is registered in the app.

Passes once `backend/app/api/router.py` includes `customer_order_notifications_router`
(the app mounts every module under both /api and /api/v1).
"""

import pytest

main = pytest.importorskip("app.main", exc_type=ImportError)

EXPECTED_OPERATIONS = {
    ("/stores/{store_id}/special-orders", "post"),
    ("/stores/{store_id}/special-orders", "get"),
    ("/stores/{store_id}/special-orders/{order_id}", "get"),
    ("/stores/{store_id}/special-orders/{order_id}", "patch"),
    ("/stores/{store_id}/special-orders/{order_id}/items/{item_id}", "patch"),
    ("/stores/{store_id}/special-orders/{order_id}/messages/{kind}/preview", "get"),
    ("/stores/{store_id}/special-orders/{order_id}/messages", "post"),
    ("/stores/{store_id}/special-orders/{order_id}/messages", "get"),
}


@pytest.mark.parametrize("prefix", ["/api", "/api/v1"])
def test_customer_order_notification_routes_are_registered(prefix: str) -> None:
    paths = main.app.openapi()["paths"]
    registered = {(path, method) for path, operations in paths.items() for method in operations}
    expected = {(prefix + path, method) for path, method in EXPECTED_OPERATIONS}
    missing = expected - registered
    assert not missing, f"not registered: {sorted(missing)}"
