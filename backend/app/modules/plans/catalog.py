"""The plans a new database starts with.

They are copied into ``subscription_plans`` once. From then on the Super Admin
edits them in Settings > Plans, so changes here do not reach existing databases.
"""

from typing import Any

# Owners with no plan saved are on this one.
DEFAULT_PLAN_ID = "TRIAL"

STARTER_PLANS: list[dict[str, Any]] = [
    {
        "id": "TRIAL",
        "name": "Free trial",
        "price_inr": 0,
        "duration_days": 30,
        "features": [
            "Full Phase 1 app access for 30 days",
            "Billing, stock and udhaar book",
            "Email support in English",
        ],
        "max_medicines": None,
    },
    {
        "id": "BASIC",
        "name": "Basic",
        "price_inr": 199,
        "duration_days": 30,
        "features": [
            "Billing, inventory and customers",
            "Sales report (basic totals)",
        ],
        "max_medicines": 200,
    },
    {
        "id": "GROWTH",
        "name": "Growth",
        "price_inr": 399,
        "duration_days": 30,
        "features": [
            "Everything in Basic",
            "Reports with PDF/Excel export",
        ],
        "max_medicines": None,
    },
]
