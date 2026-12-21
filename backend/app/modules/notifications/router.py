from typing import Any

from fastapi import APIRouter, Depends

from app.common.deps import get_current_user, get_db
from app.db.serialize import serialize
from app.modules.notifications import service

router = APIRouter(prefix="/notifications", tags=["Notifications"])


@router.get("")
async def list_notifications(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    return serialize({"items": await service.list_notifications(db, str(user["sub"]))})


@router.get("/unread-count")
async def unread_count(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> dict[str, int]:
    return {"count": await service.unread_count(db, str(user["sub"]))}


@router.get("/action-required")
async def action_required(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    """Steps the signed-in user still has to complete."""
    items = await service.action_required(db, user)
    return serialize({"items": items, "count": len(items)})


@router.post("/read-all")
async def mark_all_read(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> dict[str, int]:
    return await service.mark_all_read(db, str(user["sub"]))


@router.post("/{notification_id}/read")
async def mark_read(
    notification_id: str,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> dict[str, str]:
    await service.mark_read(db, str(user["sub"]), notification_id)
    return {"message": "Notification marked as read"}


@router.delete("/{notification_id}")
async def delete_notification(
    notification_id: str,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> dict[str, str]:
    await service.delete_notification(db, str(user["sub"]), notification_id)
    return {"message": "Notification removed"}
