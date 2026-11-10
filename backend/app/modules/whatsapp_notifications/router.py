"""API router for WhatsApp & Notifications (Module 10)."""

from __future__ import annotations

from fastapi import APIRouter, Depends

from app.modules.customers_refills_prescriptions.dependencies import (
    ensure_read,
    require_store_access,
)
from app.modules.customers_refills_prescriptions.interfaces import AuthContext
from app.modules.whatsapp_notifications.schemas import UdhaarReminderStatusListOut
from app.modules.whatsapp_notifications.storage import get_udhaar_reminder_storage
from app.modules.whatsapp_notifications.templates import (
    EN,
    REFILL_READY_TEMPLATE_ID,
    TE,
    render_refill_ready,
)

router = APIRouter(prefix="/stores/{store_id}/whatsapp", tags=["WhatsApp & Notifications"])


@router.get("/templates")
async def list_whatsapp_templates(
    context: AuthContext = Depends(require_store_access),
) -> dict:
    ensure_read(context)
    return {
        "templates": [
            {
                "id": REFILL_READY_TEMPLATE_ID,
                "languages": [TE, EN],
                "sample_te": render_refill_ready(
                    TE,
                    customer_name="Ramesh",
                    honorific=True,
                    medicine_name="Telma 40",
                    store_name="Sri Lakshmi Medical",
                ),
                "sample_en": render_refill_ready(
                    EN,
                    customer_name="Ramesh",
                    honorific=True,
                    medicine_name="Telma 40",
                    store_name="Sri Lakshmi Medical",
                ),
            }
        ]
    }


@router.get("/udhaar-reminders/status", response_model=UdhaarReminderStatusListOut)
async def whatsapp_udhaar_reminder_status(
    context: AuthContext = Depends(require_store_access),
    storage=Depends(get_udhaar_reminder_storage),
) -> dict:
    ensure_read(context)
    rows = await storage.latest_by_customer(context.store_id)
    return {"items": rows}
