from __future__ import annotations

from dataclasses import dataclass
from typing import Protocol


@dataclass(frozen=True)
class AuthContext:
    user_id: str
    store_id: str
    role: str


@dataclass(frozen=True)
class StoreProfile:
    store_id: str
    name: str
    default_language: str = "te"


class StoreAccessProvider(Protocol):
    async def authorize(self, store_id: str, user_id: str | None, token: str | None) -> AuthContext: ...

    async def get_store_profile(self, store_id: str) -> StoreProfile | None: ...


@dataclass(frozen=True)
class MedicineInfo:
    medicine_id: str
    name: str
    unit: str
    base_unit: str


class CatalogueService(Protocol):
    async def get_medicine(self, store_id: str, medicine_id: str) -> MedicineInfo | None: ...

    async def search_medicines(self, store_id: str, query: str, limit: int = 20) -> list[MedicineInfo]: ...


@dataclass(frozen=True)
class MovementResult:
    movement_id: str


class InventoryService(Protocol):
    async def post_movement(
        self,
        *,
        store_id: str,
        product_id: str,
        quantity: float,
        unit: str,
        movement_type: str,
        source: dict,
        actor_id: str,
        idempotency_key: str,
    ) -> MovementResult: ...


@dataclass(frozen=True)
class LedgerEntry:
    entry_id: str
    amount: float
    balance: float


class UdhaarService(Protocol):
    async def create_opening_balance(
        self,
        *,
        store_id: str,
        customer_id: str,
        amount: float,
        actor_id: str,
        idempotency_key: str,
    ) -> LedgerEntry: ...

    async def get_outstanding_balance(self, store_id: str, customer_id: str) -> float: ...


@dataclass(frozen=True)
class DeliveryResult:
    message_id: str
    status: str


class NotificationService(Protocol):
    async def deliver(
        self,
        *,
        store_id: str,
        template_id: str,
        recipient_mobile: str,
        language: str,
        payload: dict,
        idempotency_key: str,
    ) -> DeliveryResult: ...
