# Frontend: Module 2 — Medicine Catalogue, Search & Units

## Overview
This module implements the UI, state management, search indexing, and unit conversion engine for **Module 2: Medicine Catalogue, Search & Units (Member 2)**.

## Architecture & File Structure
```text
frontend/lib/modules/catalogue_search_units/
├── models/
│   └── medicine_model.dart             # Medicine, MedicineBatchSummary, MedicineCategories, MedicineForms
├── services/
│   └── catalogue_service.dart          # Reactive state, backend API sync, ranked search, duplicate detection & unit conversion pure functions
├── widgets/
│   ├── pack_unit_converter_card.dart   # Interactive bidirectional pack-to-base and loose-unit price converter
│   ├── add_edit_medicine_dialog.dart   # Modal form for adding/editing medicines with duplicate warning & validation
│   ├── medicine_detail_sheet.dart      # Full medicine specification sheet, stock breakdown & deactivation controls
│   └── medicine_picker_sheet.dart      # Reusable bottom sheet for picking medicines in billing, PO, & sales flows
├── module.dart                         # CatalogueModuleScreen entrypoint (integrated with ModuleDrawer, AppTheme & TabBar)
└── README.md
```

## Invariants & Design Principles Enforced
1. **Stable Product Identity**: Generates authoritative `MED-XXXXXX` product IDs (e.g., `MED-000101`). Editing a medicine preserves its ID unconditionally.
2. **Normalized Duplicate Detection**: Strictly validates exact normalized `(name.trim().toLowerCase(), strength.trim().toLowerCase(), form.trim().toLowerCase())` on active medicines. Different strengths (e.g., Paracetamol 500mg vs 650mg) or dosage forms are permitted.
3. **Pack-to-Base Unit Conversion Engine**:
   - $\text{Base Units Received} = \text{Pack Quantity} \times \text{units\_per\_pack}$
   - $\text{Packs} = \text{Base Units} \div \text{factor}$, $\text{Loose Units} = \text{Base Units} \pmod{\text{factor}}$
   - $\text{Loose Unit Price} = \text{Pack Price} \div \text{factor}$
4. **Soft Deactivation vs Hard Deletion**: Medicines are deactivated rather than deleted to maintain historical integrity for invoices, purchase orders, and sales reports.
5. **Multi-Attribute Ranked Search**: Instant search across product ID, brand name, generic name, category, strength, and manufacturer.
6. **Graceful Offline Fallback**: Features an in-memory seed dataset reflecting standard Indian pharmacy inventory and automatically syncs with the FastAPI `/api/v1/products` backend when reachable.

