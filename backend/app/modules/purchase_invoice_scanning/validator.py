"""Invoice validation logic for Module 4 (Purchase Invoice Scanning & Inward).

Validates required fields, line items, expiry dates, and mathematical integrity.
"""

from datetime import date
from typing import Any, Optional

from app.modules.purchase_invoice_scanning.schemas import (
    PurchaseInvoiceValidationResult,
    ValidationErrorItem,
)


def validate_invoice_draft(invoice: dict[str, Any]) -> PurchaseInvoiceValidationResult:
    """Validate header and line items of a purchase invoice draft.
    
    Returns a comprehensive validation result listing all blocking errors and warnings.
    """
    errors: list[ValidationErrorItem] = []
    warnings: list[ValidationErrorItem] = []

    # 1. Header Validation
    supplier = (
        invoice.get("supplier_name")
        or invoice.get("supplier_id")
        or ""
    ).strip()
    if not supplier:
        errors.append(
            ValidationErrorItem(
                field="supplier_name",
                message="Supplier name is required.",
                is_blocking=True,
            )
        )

    inv_num = (invoice.get("invoice_number") or "").strip()
    if not inv_num:
        errors.append(
            ValidationErrorItem(
                field="invoice_number",
                message="Invoice number is required.",
                is_blocking=True,
            )
        )

    inv_date = invoice.get("invoice_date")
    parsed_inv_date: Optional[date] = None
    if not inv_date:
        errors.append(
            ValidationErrorItem(
                field="invoice_date",
                message="Invoice date is required.",
                is_blocking=True,
            )
        )
    else:
        if isinstance(inv_date, date):
            parsed_inv_date = inv_date
        elif isinstance(inv_date, str):
            cleaned_date = inv_date.strip()
            import re
            m = re.match(r"^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$", cleaned_date)
            if m:
                try:
                    parsed_inv_date = date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
                except ValueError:
                    pass
            if not parsed_inv_date:
                try:
                    parsed_inv_date = date.fromisoformat(cleaned_date[:10])
                except ValueError:
                    errors.append(
                        ValidationErrorItem(
                            field="invoice_date",
                            message="Invoice date must be in YYYY-MM-DD or DD/MM/YYYY format.",
                            is_blocking=True,
                        )
                    )

        if parsed_inv_date:
            today = date.today()
            if (parsed_inv_date - today).days > 30:
                errors.append(
                    ValidationErrorItem(
                        field="invoice_date",
                        message=f"Invoice date ({parsed_inv_date}) cannot be more than 30 days in the future.",
                        is_blocking=True,
                    )
                )
            elif (today - parsed_inv_date).days > 365 * 5:
                warnings.append(
                    ValidationErrorItem(
                        field="invoice_date",
                        message=f"Invoice date ({parsed_inv_date}) is older than 5 years.",
                        is_blocking=False,
                    )
                )

    # 2. Line Items Validation
    items = invoice.get("items") or []
    if not items:
        errors.append(
            ValidationErrorItem(
                field="items",
                message="Invoice must contain at least one medicine item.",
                is_blocking=True,
            )
        )

    matched_lines = 0
    unmatched_lines = 0

    for idx, item in enumerate(items):
        line_num = idx + 1
        line_id = str(item.get("line_id") or item.get("id") or f"line_{line_num}")

        med_name = (
            item.get("raw_medicine_name")
            or item.get("product_name")
            or item.get("product_id")
            or ""
        ).strip()
        if not med_name:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].medicine_name",
                    message=f"Line {line_num}: Medicine name cannot be empty.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        batch = (item.get("batch_number") or "").strip()
        if not batch:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].batch_number",
                    message=f"Line {line_num}: Batch number is required.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        exp_raw = item.get("expiry_date")
        if not exp_raw:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].expiry_date",
                    message=f"Line {line_num}: Expiry date is required.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )
        else:
            exp_date: Optional[date] = None
            if isinstance(exp_raw, date):
                exp_date = exp_raw
            elif isinstance(exp_raw, str):
                cleaned_exp = exp_raw.strip()
                import re
                m1 = re.match(r"^(\d{4})[-/.](\d{1,2})(?:[-/.](\d{1,2}))?$", cleaned_exp)
                m2 = re.match(r"^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$", cleaned_exp)
                m3 = re.match(r"^(\d{1,2})[-/.](\d{2,4})$", cleaned_exp)
                if m1:
                    y = int(m1.group(1))
                    mth = int(m1.group(2))
                    d = int(m1.group(3)) if m1.group(3) else 1
                    try:
                        exp_date = date(y, mth, d)
                    except ValueError:
                        pass
                elif m2:
                    d = int(m2.group(1))
                    mth = int(m2.group(2))
                    y = int(m2.group(3))
                    try:
                        exp_date = date(y, mth, d)
                    except ValueError:
                        pass
                elif m3:
                    mth = int(m3.group(1))
                    y_raw = int(m3.group(2))
                    y = (2000 + y_raw) if y_raw < 100 else y_raw
                    try:
                        exp_date = date(y, mth, 1)
                    except ValueError:
                        pass

                if not exp_date:
                    errors.append(
                        ValidationErrorItem(
                            field=f"items[{idx}].expiry_date",
                            message=f"Line {line_num}: Expiry date must be MM/YY, YYYY-MM or YYYY-MM-DD.",
                            line_id=line_id,
                            is_blocking=True,
                        )
                    )

            if exp_date:
                today = date.today()
                if exp_date < today:
                    errors.append(
                        ValidationErrorItem(
                            field=f"items[{idx}].expiry_date",
                            message=f"Line {line_num}: Medicine '{med_name}' is already expired ({exp_date}).",
                            line_id=line_id,
                            is_blocking=True,
                        )
                    )
                elif (exp_date - today).days <= 30:
                    warnings.append(
                        ValidationErrorItem(
                            field=f"items[{idx}].expiry_date",
                            message=f"Line {line_num}: Medicine '{med_name}' expires soon (within 30 days: {exp_date}).",
                            line_id=line_id,
                            is_blocking=False,
                        )
                    )

        # Quantity
        qty = float(item.get("received_quantity") or item.get("quantity") or 0)
        if qty <= 0:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].quantity",
                    message=f"Line {line_num}: Quantity must be greater than zero.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )
        elif qty >= 10**9:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].quantity",
                    message=f"Line {line_num}: Quantity ({qty}) exceeds maximum allowed limit (999,999,999).",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        # Free quantity
        free_qty = float(item.get("free_quantity") or 0)
        if free_qty < 0:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].free_quantity",
                    message=f"Line {line_num}: Free quantity cannot be negative.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )
        elif free_qty >= 10**9:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].free_quantity",
                    message=f"Line {line_num}: Free quantity ({free_qty}) exceeds maximum allowed limit (999,999,999).",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        # Rate
        rate = float(item.get("purchase_rate") or item.get("unit_cost_price") or 0)
        if rate < 0:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].purchase_rate",
                    message=f"Line {line_num}: Purchase rate cannot be negative.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )
        elif rate >= 10**8:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].purchase_rate",
                    message=f"Line {line_num}: Purchase rate ({rate}) exceeds maximum allowed limit (99,999,999.99).",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        # MRP
        mrp_val = float(item.get("mrp") or 0)
        if mrp_val < 0:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].mrp",
                    message=f"Line {line_num}: MRP cannot be negative.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )
        elif mrp_val >= 10**8:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].mrp",
                    message=f"Line {line_num}: MRP ({mrp_val}) exceeds maximum allowed limit (99,999,999.99).",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        # MRP vs Purchase Rate warning
        if mrp_val > 0 and rate > 0 and mrp_val < rate:
            warnings.append(
                ValidationErrorItem(
                    field=f"items[{idx}].mrp",
                    message=f"Line {line_num}: MRP ({mrp_val}) is less than purchase rate ({rate}). Please review.",
                    line_id=line_id,
                    is_blocking=False,
                )
            )

        # Line total check
        line_tot = float(item.get("line_total") or 0)
        if line_tot >= 10**10:
            errors.append(
                ValidationErrorItem(
                    field=f"items[{idx}].line_total",
                    message=f"Line {line_num}: Line total ({line_tot}) exceeds maximum allowed limit.",
                    line_id=line_id,
                    is_blocking=True,
                )
            )

        if item.get("is_matched") or item.get("product_id"):
            matched_lines += 1
        else:
            unmatched_lines += 1

    # 3. Totals Mathematical Check
    subtotal = float(invoice.get("subtotal") or 0)
    tax_amount = float(invoice.get("tax_amount") or invoice.get("total_tax") or 0)
    grand_total = float(invoice.get("grand_total") or invoice.get("total_amount") or 0)
    round_off = float(invoice.get("round_off") or 0)

    if subtotal >= 10**10:
        errors.append(ValidationErrorItem(field="subtotal", message="Subtotal exceeds maximum allowed limit.", is_blocking=True))
    if tax_amount >= 10**10:
        errors.append(ValidationErrorItem(field="tax_amount", message="Tax amount exceeds maximum allowed limit.", is_blocking=True))
    if grand_total >= 10**10:
        errors.append(ValidationErrorItem(field="grand_total", message="Grand total exceeds maximum allowed limit.", is_blocking=True))

    computed_grand = round(subtotal + tax_amount + round_off, 2)
    if grand_total > 0 and abs(computed_grand - grand_total) > 1.0:
        warnings.append(
            ValidationErrorItem(
                field="grand_total",
                message=f"Calculated total ({computed_grand}) differs from printed grand total ({grand_total}).",
                is_blocking=False,
            )
        )

    is_valid = len(errors) == 0
    can_confirm = is_valid and len(items) > 0

    return PurchaseInvoiceValidationResult(
        is_valid=is_valid,
        can_confirm=can_confirm,
        errors=errors,
        warnings=warnings,
        total_lines=len(items),
        matched_lines=matched_lines,
        unmatched_lines=unmatched_lines,
    )
