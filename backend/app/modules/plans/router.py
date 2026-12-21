"""Plans: owners see theirs; the Super Admin edits plans and assigns them."""

from datetime import date
from typing import Annotated, Any

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field, StringConstraints

from app.common.deps import get_current_user, get_db, require_roles
from app.db.serialize import serialize
from app.modules.audit import service as audit
from app.modules.notifications import service as notifications
from app.modules.plans import service

router = APIRouter(prefix="/plans", tags=["Plans"])
admin_router = APIRouter(prefix="/admin", tags=["Plans"])
admin_only = require_roles("SUPER_ADMIN")

_Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=2, max_length=40)]
_Feature = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]


class PlanIn(BaseModel):
    name: _Name
    priceInr: int = Field(ge=0, le=1_000_000)
    durationDays: int = Field(ge=1, le=3650)
    features: list[_Feature] = Field(default_factory=list, max_length=12)
    maxMedicines: int | None = Field(default=None, ge=1, le=1_000_000)
    active: bool = True


class ShopPlanIn(BaseModel):
    plan: str = Field(min_length=1, max_length=32)
    # Last day of the plan; left out, it runs for the plan's own length.
    lastDay: date | None = None


@router.get("")
async def my_plan(
    user: dict[str, Any] = Depends(get_current_user),
    db: Any = Depends(get_db),
) -> Any:
    """The plans on offer, and the one the caller's shop is on."""
    current = await service.shop_plan(db, user.get("storeId"))
    return serialize(
        {
            "plans": await service.list_plans(db, active_only=True),
            "currentPlan": current["plan"]["id"] if current else None,
            "current": current,
        }
    )


async def _audit(db: Any, admin: dict[str, Any], action: str, target: str, store_id: str | None = None) -> None:
    await audit.record(
        db,
        actor_user_id=str(admin["sub"]),
        actor_role=str(admin.get("role") or "UNKNOWN"),
        store_id=store_id,
        action=action,
        target_type="shop" if store_id else "plan",
        target_id=target,
    )


@admin_router.get("/plans")
async def list_plans(_admin: dict[str, Any] = Depends(admin_only), db: Any = Depends(get_db)) -> Any:
    return serialize({"plans": await service.list_plans(db, active_only=False)})


@admin_router.post("/plans", status_code=201)
async def create_plan(
    payload: PlanIn, admin: dict[str, Any] = Depends(admin_only), db: Any = Depends(get_db)
) -> Any:
    plan = await service.create_plan(db, payload.model_dump())
    await _audit(db, admin, "admin.plans.create", plan["id"])
    return serialize({"plan": plan})


@admin_router.put("/plans/{plan_id}")
async def update_plan(
    plan_id: str, payload: PlanIn, admin: dict[str, Any] = Depends(admin_only), db: Any = Depends(get_db)
) -> Any:
    plan = await service.update_plan(db, plan_id, payload.model_dump())
    await _audit(db, admin, "admin.plans.update", plan_id)
    return serialize({"plan": plan})


@admin_router.delete("/plans/{plan_id}")
async def delete_plan(
    plan_id: str, admin: dict[str, Any] = Depends(admin_only), db: Any = Depends(get_db)
) -> Any:
    await service.delete_plan(db, plan_id)
    await _audit(db, admin, "admin.plans.delete", plan_id)
    return {"deleted": True}


@admin_router.put("/shops/{store_id}/plan")
async def change_shop_plan(
    store_id: str, payload: ShopPlanIn, admin: dict[str, Any] = Depends(admin_only), db: Any = Depends(get_db)
) -> Any:
    owner_id, plan, expires = await service.change_shop_plan(db, store_id, payload.plan, payload.lastDay)
    until = expires.astimezone(service.INDIA)
    await notifications.notify(
        db,
        user_id=owner_id,
        store_id=store_id,
        title="Your plan was updated",
        message=f"You are on the {plan['name']} plan until {until.day} {until:%b %Y}.",
        type_="PLAN",
    )
    await _audit(db, admin, "admin.shops.plan", store_id, store_id)
    return serialize({"plan": await service.shop_plan(db, store_id)})
