"""API router for Customers, Refills & Prescriptions.

Routes are scoped under /api/v1/stores/{store_id}/... and enforce store-level
authorization. Opening udhaar balances are written through Module 9's ledger
interface; reminder delivery goes through Module 10's notification interface.
"""

from __future__ import annotations

from fastapi import APIRouter, Depends, File, Header, Query, UploadFile
from fastapi.responses import Response

from app.modules.customers_refills_prescriptions import service
from app.modules.customers_refills_prescriptions.dependencies import (
    ApiError,
    ensure_read,
    ensure_write,
    get_catalogue_service,
    get_notification_service,
    get_repository,
    get_store_profile,
    get_udhaar_service,
    require_store_access,
)
from app.modules.customers_refills_prescriptions.interfaces import AuthContext, StoreProfile
from app.modules.customers_refills_prescriptions.repository import Repository
from app.modules.customers_refills_prescriptions import prescription_storage
from app.modules.customers_refills_prescriptions.schemas import (
    ActionAck,
    CustomerCreate,
    CustomerListOut,
    CustomerOut,
    CustomerUpdate,
    ManualReminderLogCreate,
    ManualReminderLogOut,
    PrescriptionCreate,
    PrescriptionOut,
    RefillCreate,
    RefillDueItem,
    RefillOut,
    ReminderEventOut,
)

router = APIRouter(prefix="/stores/{store_id}")


@router.get("/medicines")
async def list_medicines(
    search: str | None = Query(default=None),
    context: AuthContext = Depends(require_store_access),
    catalogue=Depends(get_catalogue_service),
) -> list[dict]:
    ensure_read(context)
    medicines = await catalogue.search_medicines(
        context.store_id, search or "", limit=100
    )
    return [
        {
            "medicine_id": medicine.medicine_id,
            "name": medicine.name,
            "unit": medicine.unit,
            "base_unit": medicine.base_unit,
        }
        for medicine in medicines
    ]


@router.post("/customers", response_model=CustomerOut, status_code=201)
async def create_customer(
    payload: CustomerCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.create_customer(repo, udhaar, context, payload, idempotency_key)


@router.get("/customers", response_model=CustomerListOut)
async def list_customers(
    search: str | None = Query(default=None),
    filter: str = Query(default="all"),
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict:
    return await service.list_customers(repo, udhaar, context, search, filter)


@router.get("/customers/{customer_id}", response_model=CustomerOut)
async def get_customer(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict:
    return await service.get_customer(repo, udhaar, context, customer_id)


@router.patch("/customers/{customer_id}", response_model=CustomerOut)
async def update_customer(
    customer_id: str,
    payload: CustomerUpdate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict:
    return await service.update_customer(repo, udhaar, context, customer_id, payload)


@router.post("/customers/{customer_id}/archive", response_model=CustomerOut)
async def archive_customer(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict:
    return await service.archive_customer(repo, udhaar, context, customer_id)


@router.post("/customers/{customer_id}/restore", response_model=CustomerOut)
async def restore_customer(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    udhaar=Depends(get_udhaar_service),
) -> dict:
    return await service.restore_customer(repo, udhaar, context, customer_id)


@router.post("/customers/{customer_id}/refills", response_model=RefillOut, status_code=201)
async def create_refill(
    customer_id: str,
    payload: RefillCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    catalogue=Depends(get_catalogue_service),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.create_refill(repo, catalogue, context, customer_id, payload, idempotency_key)


@router.get("/customers/{customer_id}/refills", response_model=list[RefillOut])
async def list_customer_refills(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> list[dict]:
    return await service.list_customer_refills(repo, context, customer_id)


@router.post(
    "/customers/{customer_id}/reminder-logs/manual-sent",
    response_model=ManualReminderLogOut,
)
async def record_manual_customer_reminder(
    customer_id: str,
    payload: ManualReminderLogCreate,
    reminder_time: str = Query(
        default="10:00", pattern="^([01][0-9]|2[0-3]):[0-5][0-9]$"
    ),
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.record_manual_customer_reminder(
        repo,
        context,
        customer_id,
        payload.refill_ids,
        idempotency_key,
        payload.language,
        reminder_time,
    )


@router.get("/refills/due", response_model=list[RefillDueItem])
async def list_due_refills(
    bucket: str = Query(default="due"),
    customer_id: str | None = Query(default=None),
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> list[dict]:
    return await service.list_due_refills(repo, context, bucket, customer_id)


@router.get("/refills/{refill_id}", response_model=RefillOut)
async def get_refill(
    refill_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> dict:
    return await service.get_refill(repo, context, refill_id)


@router.post("/refills/{refill_id}/delivered", response_model=RefillOut)
async def mark_delivered(
    refill_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.mark_delivered(repo, context, refill_id, idempotency_key)


@router.post("/refills/{refill_id}/stop", response_model=RefillOut)
async def stop_refill(
    refill_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.stop_refill(repo, context, refill_id, idempotency_key)


@router.get("/refills/{refill_id}/reminders", response_model=list[ReminderEventOut])
async def list_reminders(
    refill_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> list[dict]:
    return await service.list_reminders(repo, context, refill_id)


@router.post("/refills/{refill_id}/reminders/send-now", response_model=ActionAck)
async def send_reminder_now(
    refill_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    notifications=Depends(get_notification_service),
    profile: StoreProfile = Depends(get_store_profile),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.send_reminder_now(
        repo, notifications, profile, context, refill_id, idempotency_key
    )


@router.post("/refills/{refill_id}/reminders/manual-sent", response_model=ActionAck)
async def record_manual_reminder(
    refill_id: str,
    language: str = Query(default="te", pattern="^(en|hi|ta|te|ml|kn)$"),
    reminder_time: str = Query(default="10:00", pattern="^([01][0-9]|2[0-3]):[0-5][0-9]$"),
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
) -> dict:
    return await service.record_manual_reminder(repo, context, refill_id, idempotency_key,
        language, reminder_time)


@router.post("/refills/{refill_id}/reminders/call", response_model=ActionAck)
async def log_call(
    refill_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> dict:
    return await service.log_call(repo, context, refill_id)


@router.post("/customers/{customer_id}/prescriptions", response_model=PrescriptionOut, status_code=202)
async def create_prescription(
    customer_id: str,
    payload: PrescriptionCreate,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> dict:
    return await service.create_prescription(repo, context, customer_id, payload.notes)


@router.get("/customers/{customer_id}/prescriptions", response_model=list[PrescriptionOut])
async def list_prescriptions(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> list[dict]:
    return await service.list_prescriptions(repo, context, customer_id)


@router.delete("/customers/{customer_id}/prescriptions/{prescription_id}", status_code=204)
async def delete_prescription(
    customer_id: str,
    prescription_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> Response:
    await service.delete_prescription(repo, context, customer_id, prescription_id)
    return Response(status_code=204)


@router.post("/customers/{customer_id}/prescriptions/photo", response_model=PrescriptionOut)
async def upload_prescription_photo(
    customer_id: str,
    file: UploadFile = File(...),
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> dict:
    ensure_write(context)
    customer = await repo.get_customer(context.store_id, customer_id)
    if customer is None:
        raise ApiError(404, "Customer not found", "CUSTOMER_NOT_FOUND")
    data = await file.read(prescription_storage.MAX_PRESCRIPTION_BYTES + 1)
    try:
        photo_ref = await prescription_storage.save_photo(
            context.store_id, customer_id, file.filename, data
        )
    except ValueError as error:
        raise ApiError(422, str(error), "INVALID_PRESCRIPTION_IMAGE") from error
    try:
        return await service.save_prescription_photo(repo, context, customer_id, photo_ref)
    except Exception:
        await prescription_storage.delete_photo(context.store_id, customer_id, photo_ref)
        raise


@router.get("/customers/{customer_id}/prescriptions/photo")
async def view_prescription_photo(
    customer_id: str,
    context: AuthContext = Depends(require_store_access),
    repo: Repository = Depends(get_repository),
) -> Response:
    photo_ref = await service.get_prescription_photo(repo, context, customer_id)
    try:
        data, media_type = await prescription_storage.read_photo(
            context.store_id, customer_id, photo_ref
        )
    except FileNotFoundError as error:
        raise ApiError(404, "Prescription image not found", "PRESCRIPTION_IMAGE_NOT_FOUND") from error
    except ValueError as error:
        raise ApiError(500, "Prescription image reference is invalid", "PRESCRIPTION_STORAGE_ERROR") from error
    return Response(content=data, media_type=media_type, headers={"Cache-Control": "no-store"})
