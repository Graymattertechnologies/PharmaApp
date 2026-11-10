"""Seed medicine catalogue.

Module 2 (Medicine Catalogue, Search & Units) is still a scaffold, but Module 8
(Customers, Refills & Prescriptions) resolves a refill's `medicine_id` through the
`CatalogueService` interface. Until the real catalogue ships, the app serves a
fixed seed list so refills can be created in the standalone app.

This adapter satisfies `app.modules.customers_refills_prescriptions.interfaces.CatalogueService`.
Replace it with the MongoDB-backed implementation when Module 2 is built.
"""

from __future__ import annotations

from app.modules.customers_refills_prescriptions.interfaces import MedicineInfo

# Must stay in sync with the medicine dropdown in
# frontend/lib/screens/setup_refill_screen.dart.
SEED_MEDICINES: tuple[MedicineInfo, ...] = (
    MedicineInfo("m-telma", "Telma 40", "strip", "tablet"),
    MedicineInfo("m-metformin", "Metformin 500", "strip", "tablet"),
    MedicineInfo("m-glycomet", "Glycomet GP 2", "strip", "tablet"),
    MedicineInfo("m-amlodipine", "Amlodipine 5", "strip", "tablet"),
    MedicineInfo("m-thyronorm", "Thyronorm 50", "strip", "tablet"),
    MedicineInfo("m-ecosprin", "Ecosprin 75", "strip", "tablet"),
    MedicineInfo("m-atorva", "Atorva 10", "strip", "tablet"),
    MedicineInfo("m-rosuvas", "Rosuvas 10", "strip", "tablet"),
    MedicineInfo("m-dolo", "Dolo 650", "strip", "tablet"),
    MedicineInfo("m-pantop", "Pantop 40", "strip", "tablet"),
)


class SeedCatalogueService:
    """Read-only catalogue backed by a fixed, in-memory seed list."""

    def __init__(self, medicines: tuple[MedicineInfo, ...] = SEED_MEDICINES) -> None:
        self._medicines: dict[str, MedicineInfo] = {m.medicine_id: m for m in medicines}

    async def get_medicine(self, store_id: str, medicine_id: str) -> MedicineInfo | None:
        return self._medicines.get(medicine_id)

    async def search_medicines(self, store_id: str, query: str, limit: int = 20) -> list[MedicineInfo]:
        needle = query.strip().lower()
        matches = [m for m in self._medicines.values() if needle in m.name.lower()]
        return matches[:limit]
