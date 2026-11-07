"""Business logic, validation rules, unit conversions, and service for Module 3: Medicine Catalogue."""

from datetime import datetime, timezone
from decimal import Decimal, ROUND_HALF_UP
from difflib import SequenceMatcher
import uuid
from typing import Any, List, Optional

from app.common.exceptions import (
    ConflictException,
    NotFoundException,
    PharmacyException,
    ValidationException,
)
from app.modules.catalogue_search_units.repository import CatalogueRepository


class CatalogueError(ValidationException):
    """Business rule violation for medicine catalogue."""
    def __init__(self, message: str):
        super().__init__(message=message, code="CATALOGUE_VALIDATION_ERROR")


class ConversionError(ValidationException):
    """Business rule violation for pack and unit conversions."""
    def __init__(self, message: str):
        super().__init__(message=message, code="CONVERSION_ERROR")


ALLOWED_FORMS = {"tablet", "strip", "bottle", "injection", "tube", "other"}
ALLOWED_CATEGORIES = {"medicine", "derma", "clinic", "personal_care", "sanitary", "food"}
REQUIRED_FIELDS = ["catalogue_scope", "brand_name", "form", "category", "base_unit", "unit_conversions"]
EDITABLE_FIELDS = {
    "brand_name", "generic_name", "manufacturer", "strength_value",
    "strength_unit", "form", "category", "base_unit", "unit_conversions"
}


# ==============================================================================
# UNIT CONVERSION ENGINE (Pure Functions)
# ==============================================================================

def validate_conversions(conversions: list) -> None:
    if not conversions:
        raise ConversionError("At least one unit conversion is required.")
    seen = set()
    for conversion in conversions:
        if isinstance(conversion, dict):
            unit = str(conversion.get("pack_unit", "")).strip().lower()
            factor = conversion.get("factor")
        else:
            unit = str(getattr(conversion, "pack_unit", "")).strip().lower()
            factor = getattr(conversion, "factor", None)

        if not unit:
            raise ConversionError("Each conversion needs a pack unit, such as strip or bottle.")
        if factor is None or isinstance(factor, bool) or not isinstance(factor, int) or factor < 1:
            raise ConversionError(f"The conversion factor for '{unit}' must be a whole number of at least 1.")
        if unit in seen:
            raise ConversionError(f"The pack unit '{unit}' is defined twice.")
        seen.add(unit)


def conversion_factor(conversions: list, pack_unit: str) -> int:
    wanted = pack_unit.strip().lower()
    for conversion in conversions:
        if isinstance(conversion, dict):
            p = str(conversion.get("pack_unit", "")).strip().lower()
            f = conversion.get("factor")
        else:
            p = str(getattr(conversion, "pack_unit", "")).strip().lower()
            f = getattr(conversion, "factor", None)
        if p == wanted:
            return int(f)
    raise ConversionError(f"No conversion is defined for pack unit '{pack_unit}'.")


def packs_to_units(packs: int, factor: int) -> int:
    if packs < 0 or factor < 1:
        raise ConversionError("Packs cannot be negative, and the factor must be at least 1.")
    return packs * factor


def units_to_packs(units: int, factor: int) -> tuple[int, int]:
    if units < 0 or factor < 1:
        raise ConversionError("Units cannot be negative, and the factor must be at least 1.")
    return units // factor, units % factor


def loose_unit_price(pack_price: float, factor: int) -> Decimal:
    if factor < 1:
        raise ConversionError("The factor must be at least 1.")
    price = Decimal(str(pack_price)) / Decimal(factor)
    return price.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


# ==============================================================================
# SEARCH RANKING & TYPO TOLERANCE
# ==============================================================================

def _clean(text: Any) -> str:
    return " ".join(str(text or "").lower().split())


def compute_search_score(document: dict, query: str) -> float:
    wanted = _clean(query)
    if not wanted:
        return 0.0

    doc_id = str(document.get("id") or document.get("_id") or "").lower()
    if wanted == doc_id or wanted in doc_id:
        return 1.0

    best = 0.0
    for field in ("brand_name", "generic_name", "manufacturer"):
        val = _clean(document.get(field))
        if not val:
            continue
        if val == wanted:
            s = 1.0
        elif val.startswith(wanted):
            s = 0.9
        elif wanted in val:
            s = 0.8
        else:
            s = SequenceMatcher(None, wanted, val).ratio() * 0.7
        best = max(best, s)
    return best


def rank_medicines(documents: list, query: str, min_score: float = 0.45) -> list:
    scored = [(compute_search_score(d, query), d) for d in documents]
    kept = [(s, d) for s, d in scored if s >= min_score]
    kept.sort(key=lambda pair: (-pair[0], _clean(pair[1].get("brand_name"))))
    return [d for _, d in kept]


# ==============================================================================
# VALIDATION & DUPLICATE CHECKS
# ==============================================================================

def check_new_medicine(data: dict) -> None:
    for field in REQUIRED_FIELDS:
        if not data.get(field):
            raise CatalogueError(f"Missing required field: {field}")
    if not data["brand_name"].strip():
        raise CatalogueError("Brand name cannot be empty.")
    if data.get("strength_value") is not None and not data.get("strength_unit"):
        raise CatalogueError("Give the strength unit (for example mg) together with the strength value.")
    if data.get("form") not in ALLOWED_FORMS:
        raise CatalogueError(f"Form '{data.get('form')}' is invalid. Allowed: {sorted(ALLOWED_FORMS)}")
    if data.get("category") not in ALLOWED_CATEGORIES:
        raise CatalogueError(f"Category '{data.get('category')}' is invalid. Allowed: {sorted(ALLOWED_CATEGORIES)}")
    validate_conversions(data["unit_conversions"])


def check_changes(changes: dict) -> None:
    unknown = set(changes) - EDITABLE_FIELDS
    if unknown:
        raise CatalogueError(f"These fields cannot be edited: {', '.join(sorted(unknown))}")
    if not changes:
        raise CatalogueError("Nothing to change.")
    if "brand_name" in changes and not str(changes["brand_name"] or "").strip():
        raise CatalogueError("Brand name cannot be empty.")
    if changes.get("strength_value") is not None and "strength_unit" not in changes:
        raise CatalogueError("Give the strength unit together with the strength value.")
    if "form" in changes and changes["form"] not in ALLOWED_FORMS:
        raise CatalogueError(f"Form '{changes['form']}' is invalid. Allowed: {sorted(ALLOWED_FORMS)}")
    if "category" in changes and changes["category"] not in ALLOWED_CATEGORIES:
        raise CatalogueError(f"Category '{changes['category']}' is invalid. Allowed: {sorted(ALLOWED_CATEGORIES)}")
    if "unit_conversions" in changes:
        validate_conversions(changes["unit_conversions"])


def manufacturer_warnings(candidate: dict, existing: list) -> list:
    name = _clean(candidate.get("brand_name"))
    maker = _clean(candidate.get("manufacturer"))
    if not name or not maker:
        return []
    warnings = []
    for doc in existing:
        if doc.get("status", "active") != "active":
            continue
        if _clean(doc.get("brand_name")) == name and _clean(doc.get("manufacturer")) == maker:
            strength = doc.get("strength_value")
            detail = f" {strength:g}{doc.get('strength_unit') or ''}" if strength is not None else ""
            warnings.append(
                f"'{doc.get('brand_name')}{detail}' from {doc.get('manufacturer')} already exists in catalogue. "
                "Check that this is a different strength or form."
            )
    return warnings


# ==============================================================================
# CATALOGUE SERVICE
# ==============================================================================

class CatalogueService:
    def __init__(self, db: Any = None):
        self.db = db
        self.repo = CatalogueRepository(db=db)

    async def create_medicine(self, data: dict) -> dict:
        check_new_medicine(data)

        # Uniqueness check: One active medicine per name, strength, and form
        existing_all = await self.list_medicines(status="all", scope=data.get("catalogue_scope"))
        for item in existing_all:
            if item.get("status") == "active":
                same_name = _clean(item.get("brand_name")) == _clean(data.get("brand_name"))
                same_strength_val = item.get("strength_value") == data.get("strength_value")
                same_strength_unit = _clean(item.get("strength_unit")) == _clean(data.get("strength_unit"))
                same_form = _clean(item.get("form")) == _clean(data.get("form"))
                if same_name and same_strength_val and same_strength_unit and same_form:
                    raise ConflictException(
                        "This active medicine already exists in the catalogue.",
                        code="DUPLICATE_MEDICINE",
                    )

        warnings = manufacturer_warnings(data, existing_all)

        med_id = f"MED-{uuid.uuid4().hex[:6].upper()}"
        now_str = datetime.now(timezone.utc).isoformat()
        doc = {
            **data,
            "id": med_id,
            "productId": med_id,
            "status": "active",
            "is_deleted": False,
            "created_at": now_str,
            "updated_at": now_str,
        }

        await self.repo.insert_medicine(doc)
        return {"id": med_id, "brand_name": doc["brand_name"], "warnings": warnings}

    async def get_medicine(self, product_id: str) -> Optional[dict]:
        return await self.repo.get_medicine_by_id(product_id)

    async def list_medicines(
        self,
        status: str = "active",
        scope: Optional[str] = None,
        category: Optional[str] = None,
        form: Optional[str] = None,
        limit: int = 100,
    ) -> List[dict]:
        return await self.repo.list_medicines(status=status, scope=scope, category=category, form=form, limit=limit)

    async def search_medicines(
        self,
        query: Optional[str] = None,
        status: str = "active",
        scope: Optional[str] = None,
        category: Optional[str] = None,
        form: Optional[str] = None,
        limit: int = 50,
    ) -> List[dict]:
        all_candidates = await self.list_medicines(status=status, scope=scope, category=category, form=form, limit=200)
        if not query or not query.strip():
            return all_candidates[:limit]
        return rank_medicines(all_candidates, query)[:limit]

    async def update_medicine(self, product_id: str, changes: dict) -> dict:
        check_changes(changes)
        med = await self.get_medicine(product_id)
        if not med:
            raise NotFoundException("Medicine not found.", code="MEDICINE_NOT_FOUND")

        # Ensure edit does not create a duplicate active medicine
        new_name = changes.get("brand_name", med.get("brand_name"))
        new_strength_val = changes.get("strength_value", med.get("strength_value"))
        new_strength_unit = changes.get("strength_unit", med.get("strength_unit"))
        new_form = changes.get("form", med.get("form"))

        existing_all = await self.list_medicines(status="all", scope=med.get("catalogue_scope"))
        for item in existing_all:
            if item.get("id") != product_id and item.get("status") == "active":
                same_name = _clean(item.get("brand_name")) == _clean(new_name)
                same_strength_val = item.get("strength_value") == new_strength_val
                same_strength_unit = _clean(item.get("strength_unit")) == _clean(new_strength_unit)
                same_form = _clean(item.get("form")) == _clean(new_form)
                if same_name and same_strength_val and same_strength_unit and same_form:
                    raise ConflictException(
                        "Another active medicine with this name, strength, and form already exists.",
                        code="DUPLICATE_MEDICINE",
                    )

        updated = await self.repo.update_medicine(product_id, changes)
        if not updated:
            raise NotFoundException("Medicine not found.", code="MEDICINE_NOT_FOUND")
        return updated

    async def deactivate_medicine(self, product_id: str) -> dict:
        med = await self.get_medicine(product_id)
        if not med:
            raise NotFoundException("Medicine not found.", code="MEDICINE_NOT_FOUND")

        updated = await self.repo.update_medicine(product_id, {"status": "inactive"})
        if not updated:
            raise NotFoundException("Medicine not found.", code="MEDICINE_NOT_FOUND")
        return updated
