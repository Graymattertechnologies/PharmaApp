from typing import Any
from uuid import UUID

from fastapi import APIRouter, Depends, Query

from app.common.deps import get_current_user, get_db
from app.db.serialize import serialize
from app.modules.notifications import service

router = APIRouter(prefix="/notifications", tags=["Notifications"])


@router.get("")
async def list_notifications(
    limit: int = Query(default=50, ge=1, le=100),
    before: UUID | None = None,
    storeId: UUID | None = None,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    return serialize(
        await service.list_notifications(
            db,
            str(user["sub"]),
            limit=limit,
            before=str(before) if before else None,
            store_id=str(storeId) if storeId else None,
        )
    )


@router.get("/unread-count")
async def unread_count(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    """Everything the badges need, so the app asks once instead of three times."""
    user_id = str(user["sub"])
    return serialize(
        {
            "count": await service.unread_count(db, user_id),
            "latest": await service.latest_unread(db, user_id),
            "actionCount": len(await service.action_required(db, user)),
        }
    )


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
    storeId: UUID | None = None,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> dict[str, int]:
    return await service.mark_all_read(db, str(user["sub"]), str(storeId) if storeId else None)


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
