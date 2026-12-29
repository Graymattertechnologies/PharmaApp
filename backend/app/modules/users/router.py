from typing import Any

from fastapi import APIRouter, Depends

from app.common.deps import get_current_user, get_db
from app.core.errors import ApiError
from app.db.serialize import serialize
from app.modules.auth.schemas import UpdateMeIn
from app.modules.sessions import service as sessions
from app.modules.users import service

router = APIRouter(prefix="/users", tags=["Users"])


@router.patch("/me")
async def update_me(
    payload: UpdateMeIn,
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    patch: dict[str, Any] = {}
    if payload.fullName:
        patch["fullName"] = payload.fullName.strip()
    if payload.language:
        patch["language"] = payload.language
    if payload.profileImage is not None:
        # An empty value clears the saved photo.
        patch["profileImage"] = payload.profileImage or ""
    if payload.notificationPrefs is not None:
        patch["notificationPrefs"] = payload.notificationPrefs.model_dump()
    if not patch:
        return serialize({"user": service.sanitize_user(await service.find_by_id(db, str(user["sub"])))})
    updated = await service.update_profile_fields(db, str(user["sub"]), patch)
    return serialize({"user": service.sanitize_user(updated)})


@router.get("/me/sessions")
async def list_sessions(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    items = await sessions.list_active_for_user(db, str(user["sub"]))
    result = []
    for session in items:
        session_id = str(session["id"])
        result.append(
            {
                "id": session_id,
                # None for sign-ins from before the device was recorded.
                "deviceLabel": session.get("device_label"),
                "signedInAt": session.get("created_at"),
                "lastUsedAt": session.get("last_used_at") or session.get("created_at"),
                "current": str(user.get("sid")) == session_id,
            }
        )
    # The device in use first, then the most recently used.
    result.sort(key=lambda item: str(item["lastUsedAt"] or ""), reverse=True)
    result.sort(key=lambda item: not item["current"])
    return serialize({"items": result})


@router.post("/me/sessions/sign-out-others")
async def sign_out_other_sessions(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> dict[str, str]:
    session_id = user.get("sid")
    if not session_id:
        # Without the current session there is nothing to keep signed in.
        raise ApiError(400, "SESSION_UNKNOWN", "Sign in again, then try once more")
    await sessions.revoke_all_for_user_excluding(db, str(user["sub"]), str(session_id))
    return {"message": "Signed out of all other devices"}
