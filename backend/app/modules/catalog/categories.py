"""Shelf groups shared by the master catalogue and the inventory templates.

The names here are the ones written by ``scripts/build_master_catalog.py``.
Display copy and the prescription hint live in code; the products themselves
always come from ``data/master_catalog.csv``.
"""

from __future__ import annotations

import re

CATEGORY_DESCRIPTIONS: dict[str, str] = {
    "Pain & fever": "Paracetamol, ibuprofen, pain balms and fever strips",
    "Cold, cough & allergy": "Antihistamines, cough syrups, steam and throat care",
    "Digestive & acidity": "Antacids, ORS, probiotics and laxatives",
    "Antibiotics & antimicrobials": "Prescription antibiotic courses and antifungals",
    "Diabetes care": "Metformin, insulin, test strips and sugar-free supplements",
    "Heart & blood pressure": "BP tablets, aspirin and cardiac maintenance",
    "Cholesterol & cardiac care": "Statins, omega support and cardiac tonics",
    "Vitamins & supplements": "Daily multivitamins, calcium and iron",
    "Women's health": "Menstrual care, pregnancy support and hormone therapy",
    "Baby care": "Diapers, baby food, washes and feeding accessories",
    "Mother & maternity": "Maternity pads, nursing and post-delivery care",
    "Adult & incontinence care": "Adult diapers, underpads and skin barriers",
    "Skin & dermatology": "Creams, antifungal ointments and medicated soaps",
    "Sun & acne care": "Sunscreens, acne gels and scar care",
    "Hair care": "Anti-dandruff shampoo, hair oils and serums",
    "Oral & personal hygiene": "Toothpaste, mouthwash, soap and sanitiser",
    "First aid & dressings": "Bandages, antiseptics, cotton and tapes",
    "Surgical consumables": "Gloves, syringes, cannulas and sterile packs",
    "Medical devices & diagnostics": "Thermometers, BP monitors and oximeters",
    "Ayurvedic & herbal": "Chyawanprash, herbal oils and traditional tonics",
    "Nutrition & protein": "Protein powders, health drinks and meal support",
    "Orthopaedic & mobility": "Braces, walkers, crutches and supports",
    "Eye & ear care": "Lubricating drops, lens solution and ear drops",
    "Respiratory & asthma": "Inhalers, rotacaps, nebuliser masks and spacers",
    "Sexual wellness": "Contraceptives, lubricants and intimacy care",
    "Home healthcare": "Nebulisers, hot packs, ice bags and home kits",
    "Neuro & mental health": "Epilepsy, depression, anxiety and sleep medicines",
    "Urology & nephrology": "Prostate, kidney and bladder medicines",
    "Oncology": "Cancer chemotherapy and supportive medicines",
    "Hormones & endocrine": "Thyroid, steroid and hormone therapy",
    "Blood & haematology": "Iron, clotting and blood-related medicines",
    "Immunity & vaccines": "Vaccines and immunosuppressant medicines",
    "Anaesthesia": "Local and general anaesthetic agents",
    "Dental care": "Dental gels, mouth washes and toothache medicines",
    "Injections & infusions": "Injectables, vials and IV fluids",
    "Syrups & liquids": "Oral liquids, suspensions and tonics",
    "General tablets & capsules": "Medicines whose therapeutic group is not stated",
    "Other medicines": "Powders, solutions and unclassified medicine forms",
    "Pet health": "Basic pet care stocked by some pharmacies",
    "Shop operations & packaging": "Bags, labels, rolls and counter supplies",
}

PRESCRIPTION_CATEGORIES = {
    "Antibiotics & antimicrobials",
    "Diabetes care",
    "Heart & blood pressure",
    "Cholesterol & cardiac care",
    "Respiratory & asthma",
    "Women's health",
    "Eye & ear care",
    "Sexual wellness",
    "Pain & fever",
    "Neuro & mental health",
    "Urology & nephrology",
    "Oncology",
    "Hormones & endocrine",
    "Blood & haematology",
    "Immunity & vaccines",
    "Anaesthesia",
    "Injections & infusions",
    "Dental care",
}


def slug_for(category: str) -> str:
    """Stable template id for a shelf group, e.g. ``pain-fever``."""
    slug = re.sub(r"[^a-z0-9]+", "-", category.lower()).strip("-")
    return slug or "other"


def order() -> dict[str, int]:
    return {name: index for index, name in enumerate(CATEGORY_DESCRIPTIONS)}


def is_prescription(category: str) -> bool:
    return category in PRESCRIPTION_CATEGORIES
