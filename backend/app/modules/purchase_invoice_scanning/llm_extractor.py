"""OpenAI LLM extraction engine for converting raw OCR text into structured invoice JSON.

Follows strict extraction guidelines:
- Does NOT invent or hallucinate missing values.
- Returns pure validated JSON matching domain invoice schemas.
"""

import base64
import json
import logging
import re
from typing import Any, Callable, Optional

import httpx

from app.core.config import get_settings

logger = logging.getLogger(__name__)


class OpenAIKeyNotConfiguredError(RuntimeError):
    """Raised when OPENAI_API_KEY is not configured in settings/environment."""
    pass


class OpenAIAuthError(RuntimeError):
    """Raised when OpenAI API key is invalid or rejected."""
    pass


class OpenAIQuotaOrRateLimitError(RuntimeError):
    """Raised when OpenAI rate limit or quota is exhausted (HTTP 429)."""
    pass


class NVIDIAKeyNotConfiguredError(RuntimeError):
    """Raised when NVIDIA_API_KEY is not configured in settings/environment."""
    pass


class NVIDIAAuthError(RuntimeError):
    """Raised when NVIDIA API key is invalid or rejected."""
    pass


class NVIDIAQuotaOrRateLimitError(RuntimeError):
    """Raised when NVIDIA rate limit or quota is exhausted (HTTP 429)."""
    pass


class NVIDIAParsingError(ValueError):
    """Raised when NVIDIA vision service returns invalid or unparseable JSON."""
    pass


class InvoiceParsingError(ValueError):
    """Raised when LLM returns invalid or unparseable JSON."""
    pass


# Pluggable parser hook for unit tests
_custom_parser: Optional[Callable[[str], dict[str, Any]]] = None


def set_llm_parser(parser: Optional[Callable[[str], dict[str, Any]]]) -> None:
    """Set custom parser function (used for unit tests)."""
    global _custom_parser
    _custom_parser = parser


def reset_llm_parser() -> None:
    """Reset custom parser function."""
    global _custom_parser
    _custom_parser = None


EXTRACTION_SYSTEM_PROMPT = """You are an expert pharmacy purchase invoice data extractor.
Your task is to parse raw OCR text or scanned purchase invoice images into structured JSON matching domain schemas.

Return ONLY a valid JSON object matching this structure:
{
    "supplier_name": string or null,
    "supplier_gstin": string or null,
    "invoice_number": string or null,
    "invoice_date": "YYYY-MM-DD" or null,
    "purchase_order_number": string or null,
    "subtotal": float or null,
    "total_tax": float or null,
    "round_off": float or null,
    "total_amount": float or null,
    "items": [
        {
            "product_name": string,
            "product_id": string or null,
            "hsn_code": string or null,
            "batch_number": string or null,
            "expiry_date": "YYYY-MM-DD" or "YYYY-MM" or null,
            "received_quantity": float or null,
            "free_quantity": float or null,
            "base_unit": string or null,
            "mrp": float or null,
            "purchase_rate": float or null,
            "tax_percentage": float or null,
            "line_total": float or null
        }
    ]
}

CRITICAL RULES:
1. Extract EVERY single product row found in the invoice table. Support multiple product rows. Do not stop after the first item.
2. DO NOT invent, guess, or hallucinate missing invoice values. If a value is absent from the text or document, return null.
3. For expiry date, normalize to YYYY-MM or YYYY-MM-DD if recognizable (e.g. "05/27" -> "2027-05"). If missing, return null.
4. Quantities, rates, taxes, and amounts must be numbers or null (not strings).
5. Do NOT output markdown code blocks (```json) or conversational text. Output pure JSON only.
6. CRITICAL: Do NOT store the medical shop, retail store, pharmacy hall, clinic/hospital, or supplier/distributor name as the product_name or medicine name. The product_name must strictly be a genuine medicine or pharmaceutical drug item (e.g. Paracetamol, Amoxicillin, Cetirizine).
7. INVOICE-LEVEL EXTRACTION:
   - Extract the actual supplier invoice number into "invoice_number".
   - DO NOT confuse the supplier invoice number with the purchase order (PO) number, GSTIN, batch number, DL number, or telephone number.
   - Extract the invoice date into "invoice_date" (YYYY-MM-DD).
   - Extract the final grand total / net payable amount into "total_amount".
8. MEDICINE-LEVEL EXTRACTION (EXACTLY 7 BUSINESS FIELDS):
   For every medicine item, extract: product_name, received_quantity, expiry_date, batch_number, purchase_rate, mrp, line_total.
   - MRP RULE: Extract "mrp" ONLY if an explicit MRP column or printed MRP value exists on the document. If the invoice has no MRP column, you MUST return "mrp": null. NEVER substitute Discount, Tax %, or Purchase Rate into "mrp". Do NOT invent MRP values.
   - PURCHASE RATE RULE: Columns labeled "List Price", "PTR", "PTS", "Unit Price", "Basic Rate", or "Rate" map to "purchase_rate".
   - HSN RULE: Do NOT append HSN/SAC codes (e.g., 3004, 6307) to the medicine name. Store them in "hsn_code" if available.
"""


async def parse_invoice_with_openai(
    raw_text: Optional[str] = None,
    image_bytes: Optional[bytes] = None,
    mime_type: str = "image/jpeg",
) -> dict[str, Any]:
    """Send OCR text or document image to OpenAI Chat Completions to parse into structured JSON."""
    if _custom_parser is not None:
        return _custom_parser(raw_text or "")

    settings = get_settings()
    api_key = (settings.openai_api_key or "").strip()
    if not api_key:
        raise OpenAIKeyNotConfiguredError(
            "OpenAI API key is not configured. Please set OPENAI_API_KEY in backend/.env "
            "or enter invoice details using the Manual Invoice Entry form."
        )

    if image_bytes is not None:
        b64_img = base64.b64encode(image_bytes).decode("ascii")
        user_content = [
            {
                "type": "text",
                "text": "Extract all pharmacy purchase invoice fields into pure structured JSON matching the specified schema. Output JSON only.",
            },
            {
                "type": "image_url",
                "image_url": {"url": f"data:{mime_type};base64,{b64_img}"},
            },
        ]
    elif raw_text:
        user_content = f"Invoice OCR text to extract:\n\n{raw_text}"
    else:
        raise ValueError("Neither raw_text nor image_bytes provided to parse_invoice_with_openai")

    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json",
    }
    payload = {
        "model": settings.openai_model,
        "temperature": 0.0,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": EXTRACTION_SYSTEM_PROMPT},
            {"role": "user", "content": user_content},
        ],
    }

    url = f"{settings.openai_base_url.rstrip('/')}/chat/completions"
    try:
        async with httpx.AsyncClient(timeout=60.0) as client:
            resp = await client.post(url, json=payload, headers=headers)
            if resp.status_code == 401 or resp.status_code == 403:
                raise OpenAIAuthError(f"OpenAI API authentication failed (HTTP {resp.status_code}): {resp.text}")
            if resp.status_code == 429:
                raise OpenAIQuotaOrRateLimitError(f"OpenAI API rate limit or quota exceeded (HTTP 429): {resp.text}")
            if resp.status_code != 200:
                raise InvoiceParsingError(f"OpenAI service returned error {resp.status_code}: {resp.text}")

            result = resp.json()
            content = result["choices"][0]["message"]["content"]
            cleaned_content = content.strip()
            if cleaned_content.startswith("```"):
                cleaned_content = re.sub(r"^```(?:json)?\s*", "", cleaned_content)
                cleaned_content = re.sub(r"\s*```$", "", cleaned_content)
            parsed = json.loads(cleaned_content)
            if not isinstance(parsed, dict):
                raise InvoiceParsingError("OpenAI did not return a JSON object")
            return parsed
    except json.JSONDecodeError as exc:
        raise InvoiceParsingError(f"Failed to decode OpenAI JSON response: {exc}") from exc
    except httpx.TimeoutException as exc:
        raise InvoiceParsingError("OpenAI request timed out while processing invoice text.") from exc
    except Exception as exc:
        if isinstance(exc, (OpenAIKeyNotConfiguredError, OpenAIAuthError, OpenAIQuotaOrRateLimitError, InvoiceParsingError)):
            raise
        raise InvoiceParsingError(f"OpenAI extraction failed: {exc}") from exc


async def parse_invoice_text_with_openai(raw_text: str) -> dict[str, Any]:
    """Backward-compatible wrapper for text-only OpenAI invoice extraction."""
    return await parse_invoice_with_openai(raw_text=raw_text)


async def parse_invoice_with_nvidia(
    raw_text: Optional[str] = None,
    image_bytes: Optional[bytes] = None,
    mime_type: str = "image/jpeg",
) -> dict[str, Any]:
    """Extract structured invoice JSON using NVIDIA NIM / Cloud vision service."""
    if _custom_parser is not None:
        return _custom_parser(raw_text or "")

    settings = get_settings()
    api_key = (settings.nvidia_api_key or "").strip()
    if not api_key:
        raise NVIDIAKeyNotConfiguredError("NVIDIA_API_KEY is not configured in settings/environment.")

    if image_bytes is not None:
        b64_img = base64.b64encode(image_bytes).decode("ascii")
        user_message_content = [
            {
                "type": "text",
                "text": "Extract all pharmacy purchase invoice fields into pure structured JSON matching the specified schema. Output JSON only.",
            },
            {
                "type": "image_url",
                "image_url": {"url": f"data:{mime_type};base64,{b64_img}"},
            },
        ]
    elif raw_text:
        user_message_content = f"Invoice text to extract:\n\n{raw_text}"
    else:
        raise ValueError("Neither image_bytes nor raw_text provided to parse_invoice_with_nvidia")

    try:
        from openai import AsyncOpenAI
        client = AsyncOpenAI(base_url=settings.nvidia_base_url, api_key=api_key, timeout=60.0)
        resp = await client.chat.completions.create(
            model=settings.nvidia_model,
            temperature=0.0,
            max_tokens=2048,
            messages=[
                {"role": "system", "content": EXTRACTION_SYSTEM_PROMPT},
                {"role": "user", "content": user_message_content},
            ],
        )

        choices = resp.choices or []
        if not choices:
            raise NVIDIAParsingError("NVIDIA API returned empty choices list")

        content = choices[0].message.content or ""
        cleaned_content = content.strip()
        if cleaned_content.startswith("```"):
            cleaned_content = re.sub(r"^```(?:json)?\s*", "", cleaned_content)
            cleaned_content = re.sub(r"\s*```$", "", cleaned_content)

        parsed = json.loads(cleaned_content)
        if not isinstance(parsed, dict):
            raise NVIDIAParsingError("NVIDIA model did not return a valid JSON object")
        return parsed
    except json.JSONDecodeError as exc:
        raise NVIDIAParsingError(f"Failed to decode NVIDIA JSON response: {exc}") from exc
    except Exception as exc:
        err_str = str(exc)
        if "401" in err_str or "403" in err_str:
            raise NVIDIAAuthError(f"NVIDIA API authentication failed: {err_str}") from exc
        if "429" in err_str or "rate limit" in err_str.lower() or "quota" in err_str.lower():
            raise NVIDIAQuotaOrRateLimitError(f"NVIDIA API rate limit or quota exceeded: {err_str}") from exc
        if "timeout" in err_str.lower() or "timed out" in err_str.lower():
            raise NVIDIAParsingError("NVIDIA request timed out while processing invoice document.") from exc
        if isinstance(exc, (NVIDIAKeyNotConfiguredError, NVIDIAAuthError, NVIDIAQuotaOrRateLimitError, NVIDIAParsingError)):
            raise
        raise NVIDIAParsingError(f"NVIDIA extraction failed: {exc}") from exc


class _NotPrinted(float):
    """A usual value standing in for one the bill does not print."""


NOT_PRINTED_GST = _NotPrinted(12.0)


def fallback_rule_based_parser(raw_text: str, saved_columns: Optional[list[str]] = None) -> dict[str, Any]:
    """Fallback rule-based parser for pharmacy invoices.
    Extracts high-confidence fields and multiple item rows so the user can review and edit in the UI.
    Does not invent or hallucinate missing data."""
    import re

    from app.modules.purchase_invoice_scanning.structured_rows import (
        COMPANY_COLUMN,
        clean_batch,
        name_without_company,
        parse_name_first_rows,
        parse_structured_rows,
        supplier_from_first_line,
    )

    data: dict[str, Any] = {
        "supplier_name": None,
        "supplier_gstin": None,
        "invoice_number": None,
        "invoice_date": None,
        "purchase_order_number": None,
        "subtotal": None,
        "total_tax": None,
        "round_off": None,
        "total_amount": None,
        "items": [],
    }

    lines = [line.strip() for line in raw_text.splitlines() if line.strip()]

    # Extract GSTIN (15 alphanumeric characters: e.g. 37AABCS1234F1Z2 or with spaces: 37 AABCS 1234 F1Z2)
    gstin_match = re.search(r"\b\d{2}[A-Z]{5}\d{4}[A-Z]{1}[A-Z0-9]{1}[Zz0-9][A-Z0-9]{1}\b", raw_text)
    if gstin_match:
        data["supplier_gstin"] = gstin_match.group(0).upper()
    else:
        lbl_gstin = re.search(r"(?i)\bgstin\s*[:#.+—=_~ -]*\s*([0-9A-Z \t]{15,35})\b", raw_text)
        if lbl_gstin:
            cand_gstin = re.sub(r"\s+", "", lbl_gstin.group(1)).upper()
            if len(cand_gstin) == 15 and cand_gstin[:2].isdigit():
                data["supplier_gstin"] = cand_gstin

    # Extract PO / Order Number first to ensure no confusion
    po_match = re.search(
        r"(?i)(?:p\.?o\.?\s*(?:no\.?|num\.?|number)?|order\s*(?:no\.?|num\.?|number)?)\s*[:#.+—=_~ -]+\s*([A-Za-z0-9\-_/]{2,30})",
        raw_text,
    )
    if po_match:
        data["purchase_order_number"] = po_match.group(1).strip(" .-_")

    def _is_valid_inv_num(cand: str) -> bool:
        c_low = cand.lower().strip(" .-_")
        stop_words = {
            "no", "num", "number", "inv", "bill", "date", "dated", "tax", "gstin",
            "order", "po", "batch", "of", "supply", "for", "to", "by", "cash",
            "memo", "challan", "original", "duplicate", "triplicate", "retail",
            "estimate", "quotation", "recipient", "supplier"
        }
        if c_low in stop_words:
            return False
        if len(cand) < 2 or len(cand) > 35:
            return False
        # Do not confuse with GSTIN
        if data.get("supplier_gstin") and cand.upper() == data["supplier_gstin"]:
            return False
        if re.match(r"^\d{2}[A-Z]{5}\d{4}[A-Z]{1}[A-Z0-9]{1}[Zz0-9][A-Z0-9]{1}$", cand):
            return False
        # Do not confuse with PO Number
        if data.get("purchase_order_number") and cand.upper() == data["purchase_order_number"].upper():
            return False
        return True

    # 1. Primary match: explicit "Invoice No", "Bill Number", "Inv #" with delimiters
    inv_matches = re.finditer(
        r"(?i)(?:[it1l]nvoice|bill|inv)\s*(?:\.?\s*(?:no\.?|num\.?|number|#))\s*[:#+—=_~ -]*\s*([A-Za-z0-9\-_/]{2,35})",
        raw_text,
    )
    for m in inv_matches:
        cand = m.group(1).strip(" .-_")
        if _is_valid_inv_num(cand):
            data["invoice_number"] = cand
            break

    # 2. Secondary fallback: "Invoice:" or "Inv #" with colon or hash
    if not data["invoice_number"]:
        inv_matches_sec = re.finditer(
            r"(?i)\b(?:invoice|inv)\s*[:#]\s*([A-Za-z0-9\-_/]{2,35})",
            raw_text,
        )
        for m in inv_matches_sec:
            cand = m.group(1).strip(" .-_")
            if _is_valid_inv_num(cand):
                data["invoice_number"] = cand
                break

    if not data["invoice_number"]:
        # Check if line contains "Invoice No" and the value is on the adjacent line
        for idx, line in enumerate(lines):
            l_low = line.lower()
            if any(k in l_low for k in ["invoice no", "inv no", "bill no", "invoice #", "inv #"]):
                if idx + 1 < len(lines):
                    next_toks = lines[idx + 1].strip().split()
                    if next_toks and re.match(r"^[A-Za-z0-9\-_/]{2,35}$", next_toks[0]):
                        cand = next_toks[0].strip(" .-_")
                        if _is_valid_inv_num(cand):
                            data["invoice_number"] = cand
                            break

    if not data["invoice_number"]:
        # Shop bills print just "No. MD-6620 Date 2026-10-14".
        plain_no = re.search(r"(?im)^\s*no\.?\s*[:#]?\s*([A-Za-z0-9\-/]*\d[A-Za-z0-9\-/]*)\s+date\b", raw_text)
        if plain_no and _is_valid_inv_num(plain_no.group(1)):
            data["invoice_number"] = plain_no.group(1)

    # Extract Date: support YYYY-MM-DD, DD/MM/YYYY, DD-MM-YYYY, DD-MMM-YYYY
    month_map = {
        "jan": "01", "feb": "02", "mar": "03", "apr": "04",
        "may": "05", "jun": "06", "jul": "07", "aug": "08",
        "sep": "09", "oct": "10", "nov": "11", "dec": "12"
    }
    for labelled in re.finditer(
        r"(?i)\b(invoice\s*date|inv\.?\s*dt\.?|inv\.?\s*date|bill\s*date|date)\s*[:.\-]?\s*(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})\b",
        raw_text,
    ):
        before = raw_text[max(0, labelled.start() - 12) : labelled.start()].lower()
        if "due" in before or "memo" in before or "order" in before or "dl" in before:
            continue
        _, d_val, m_val, y_val = labelled.groups()
        if 1 <= int(m_val) <= 12 and 1 <= int(d_val) <= 31:
            data["invoice_date"] = f"{y_val}-{int(m_val):02d}-{int(d_val):02d}"
            break
    d_mmm_y = None if data["invoice_date"] else re.search(r"\b(\d{1,2})[-/\s]([A-Za-z]{3})[-/\s](\d{2,4})\b", raw_text)
    if d_mmm_y:
        d_val, m_str, y_val = d_mmm_y.groups()
        m_num = month_map.get(m_str.lower()[:3])
        if m_num:
            y_full = f"20{y_val}" if len(y_val) == 2 else y_val
            data["invoice_date"] = f"{y_full}-{m_num}-{int(d_val):02d}"

    if not data["invoice_date"]:
        date_match = re.search(r"\b(\d{4}[-/]\d{2}[-/]\d{2})\b", raw_text)
        if date_match:
            data["invoice_date"] = date_match.group(1).replace("/", "-")
        else:
            dmy_match = re.search(r"\b(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})\b", raw_text)
            if dmy_match:
                d, m, y = dmy_match.groups()
                data["invoice_date"] = f"{y}-{int(m):02d}-{int(d):02d}"

    # Extract Grand Total / Net Amount (support OCR reading rupee symbol as %, *, etc.)
    tot_match = re.search(r"(?i)(?:grand\s*total|net\s*amount|total\s*amount|total\s*amt|invoice\s*amt|invoice\s*amount)[\s:₹Rs.%=*#–-]*([\d,]+\.?\d*)", raw_text)
    if tot_match:
        try:
            val = float(tot_match.group(1).replace(",", ""))
            if val < 1e9:
                data["total_amount"] = val
        except ValueError:
            pass

    if not data["total_amount"]:
        # A line holding nothing but "Total 245.00".
        plain_total = re.search(r"(?im)^\s*total\s*[:=]?\s*(?:₹|rs\.?)?\s*([\d,]+\.\d{2})\s*$", raw_text)
        if plain_total:
            data["total_amount"] = float(plain_total.group(1).replace(",", ""))

    # Extract Subtotal
    sub_match = re.search(r"(?i)(?:sub\s*total)[\s:₹Rs.%=*#–-]*([\d,]+\.?\d*)", raw_text)
    if sub_match:
        try:
            val = float(sub_match.group(1).replace(",", ""))
            if val < 1e9:
                data["subtotal"] = val
        except ValueError:
            pass

    # Extract Tax
    tax_match = re.search(r"(?i)(?:total\s*tax|tax\s*amount|total\s*gst)(?:\s*\([^)]*\))?[\s:₹Rs.%=*#–-]*([\d,]+\.?\d*)", raw_text)
    if tax_match:
        try:
            val = float(tax_match.group(1).replace(",", ""))
            if val < 1e9:
                data["total_tax"] = val
        except ValueError:
            pass

    # Identify Supplier Name from header lines
    doc_titles = {
        "tax invoice", "retail invoice", "purchase invoice", "cash memo",
        "bill of supply", "original for recipient", "duplicate for supplier",
        "delivery challan", "estimate", "quotation"
    }
    keywords = [
        "pharma", "pharmaceuticals", "distributor", "distributors", "medical", "drug", "drugs",
        "enterprises", "agency", "agencies", "laboratories", "labs", "ltd", "pvt", "traders",
        "healthcare", "therapeutics", "remedies", "biotech", "surgicals", "medico",
        "chemists", "druggists", "lifesciences"
    ]
    cand_lines: list[str] = []
    for line in lines[:12]:
        l_low = line.lower().strip()
        if len([c for c in line if c.isalpha()]) < 3:
            continue
        if any(dt in l_low for dt in doc_titles):
            continue
        if any(w in l_low for w in ["plot", "road", "street", "nagar", "estate", "phone", "email", "gstin", "invoice no", "due date", "bill to", "ship to"]):
            continue
        cand_lines.append(line)

    for i, line in enumerate(cand_lines):
        l_low = line.lower()
        if any(kw in l_low for kw in keywords):
            if ("wholesale" in l_low or "all kinds" in l_low) and i > 0:
                data["supplier_name"] = cand_lines[i - 1]
            else:
                data["supplier_name"] = line
            break
    if not data["supplier_name"] and cand_lines:
        data["supplier_name"] = cand_lines[0]

    # Define table column header synonyms in precedence order
    header_synonym_order = [
        ("qty_ordered", ["qty ordered", "ordered qty", "ordered"]),
        ("free_quantity", ["free qty", "free quantity", "free", "f.qty", "f qty", "bonus", "scheme qty"]),
        ("quantity", ["qty supplied", "supplied qty", "billed qty", "quantity", "qty.", "qty", "units"]),
        ("mrp", ["m.r.p.", "maximum retail price", "max retail price", "mrp", "m.r.p", "mrp (rs)", "mrp (₹)", "mrp(₹)"]),
        ("purchase_rate", [
            "purchase rate", "unit price", "list price", "basic price", "basic rate", 
            "unit rate", "cost price", "rate", "ptr", "pts", "cost", "basic", "price"
        ]),
        ("discount", ["disc %", "discount %", "disc.", "discount", "disc", "dise,", "dise", "disc,", "sch %", "scheme %", "scheme", "sch.", "sch"]),
        ("tax", ["tax %", "‘tax %", "‘tax", "gst %", "tax rate", "gst rate", "tax(%)", "gst(%)", "tax (%)", "gst (%)", "tax", "gst", "cgst", "sgst", "igst"]),
        ("line_total", [
            "amount (₹)", "amount(₹)", "amount rs.", "amount (%)", "amount(%)", "net amount", "line total", 
            "net amt", "total amount", "total value", "amount", "value", "total"
        ]),
        ("sr_no", ["sr.", "sr no", "sr", "s.no.", "s.no", "sl no", "sl.no", "s.n.", "item no"]),
        ("hsn", ["hsn/sac", "hsn / sac", "hsn code", "hsn/sac code", "hsn", "sac"]),
        ("batch", [
            "batch no.", "batch no", "batch number", "batch", "batchna.", "batchna", "batch na.", "batch na",
            "lot no.", "lot no", "lot number", "lot", "b.no", "b.no."
        ]),
        ("expiry", ["expiry date", "exp. date", "exp date", "expiry", "exp.date", "exp", "exp."]),
        ("medicine_name", [
            "item description", "item deseription", "item descripton", "deseription", "descripton",
            "product name", "medicine name", "particulars", "medicine", "product", "description", "item name", "items"
        ]),
        ("pack", ["pack size", "packing", "pack", "unit"]),
    ]

    def _safe_float(val: Any, default: Optional[float] = None) -> Optional[float]:
        if val is None:
            return default
        s = re.sub(r"[^\d.]", "", str(val)).strip(".")
        if not s or s == ".":
            return default
        try:
            return float(s)
        except ValueError:
            return default

    # 1. Identify Table Header Row and Column Order
    header_info: Optional[dict[str, Any]] = None
    best_match_count = 0

    for idx, line in enumerate(lines[:35]):
        low = line.lower()
        if any(term in low for term in ["subtotal", "sub total", "grand total", "total amount", "terms & conditions"]):
            continue

        line_clean_for_hdr = line.replace("‘", "'").replace("’", "'").replace("|", " ")
        matches = []
        for cat, syns in header_synonym_order:
            for syn in syns:
                pattern = r"(?:\b|^)" + re.escape(syn) + r"(?:\b|\.|$)"
                m = re.search(pattern, line_clean_for_hdr, re.IGNORECASE)
                if m:
                    matches.append((m.start(), cat, syn))
                    break

        matches.sort(key=lambda x: x[0])
        filtered = []
        last_end = -1
        for start, cat, syn in matches:
            end = start + len(syn)
            if start >= last_end:
                filtered.append((start, cat, syn))
                last_end = end

        unique_cats = set(x[1] for x in filtered)
        if len(unique_cats) >= 3 and len(unique_cats) > best_match_count:
            pipe_cells = [c.strip() for c in line.split("|") if c.strip()]
            best_match_count = len(unique_cats)
            header_info = {
                "is_piped": len(pipe_cells) >= 6,
                "columns": [x[1] for x in filtered],
                "header_line": line,
                "line_idx": idx,
            }

    if header_info is None and saved_columns:
        # The heading could not be read, but this supplier's order is known.
        header_info = {"is_piped": False, "columns": list(saved_columns), "header_line": "", "line_idx": -1}

    cols: list[str] = []
    has_mrp_column = False
    has_hsn_column = False
    has_ordered_and_supplied = False
    post_exp_cols: list[str] = []
    # "Product | Batch | Exp": whatever stands just before the expiry is the batch.
    batch_before_expiry = False
    # Simple shop bills print an amount per medicine but no quantity or rate.
    amount_only = False
    has_company_column = False

    if header_info and "columns" in header_info:
        cols = header_info["columns"]
        has_mrp_column = "mrp" in cols
        amount_only = "line_total" in cols and not {"quantity", "qty_ordered", "purchase_rate", "mrp"} & set(cols)
        has_company_column = bool(COMPANY_COLUMN.search(header_info["header_line"]))
        has_hsn_column = "hsn" in cols
        has_ordered_and_supplied = "qty_ordered" in cols and "quantity" in cols
        if "expiry" in cols:
            exp_idx = cols.index("expiry")
            batch_before_expiry = cols[max(0, exp_idx - 2) : exp_idx] == ["medicine_name", "batch"]
            post_exp_cols = [c for c in cols[exp_idx + 1:] if c in {
                "qty_ordered", "quantity", "free_quantity", "mrp", "purchase_rate", "discount", "tax", "line_total"
            }]

    ignore_words = {
        "phone", "contact", "email", "plot", "estate", "nagar", "road",
        "place of supply", "time of supply", "due date", "gstin", "invoice no",
        "bill no", "inv no", "bill date", "invoice date", "bill to", "ship to",
        "supplier details", "terms & conditions", "payment within", "goods once sold",
        "interest @", "disputes", "authorised", "pin code", "pincode", "dl no",
        "d.l. no", "bank details", "ifsc code"
    }

    store_stop_phrases = [
        "medical store", "medical hall", "medical agencies", "medical agency",
        "pharmacy", "druggist", "chemist", "distributor", "distributors",
        "enterprises", "traders", "wholesaler", "wholesalers", "hospital",
        "healthcare ltd", "pharma distributors", "tax invoice", "bill of supply",
        "cash memo", "retail invoice"
    ]

    max_qty_limit = 999_999_999.999
    items: list[dict[str, Any]] = []
    is_overall_ambiguous = False

    start_idx = (header_info["line_idx"] + 1) if header_info else 0

    for line in lines[start_idx:]:
        lower = line.lower().strip()
        if not lower or any(iw in lower for iw in ignore_words):
            continue
        if any(term in lower for term in ["subtotal", "sub total", "grand total", "total amount", "total tax", "total items", "total qty", "rupees", "terms &"]):
            continue

        # -------------------------------------------------------------------
        # Branch A: Pipe-delimited row aligned with pipe-delimited header
        # -------------------------------------------------------------------
        if "|" in line and header_info and header_info.get("is_piped") and "medicine_name" in header_info.get("columns", []):
            cells = [c.strip() for c in line.split("|") if c.strip()]
            cols = header_info["columns"]
            if len(cells) >= max(4, len(cols) - 2):
                item_dict = {}
                for c_name, val in zip(cols, cells):
                    if c_name:
                        item_dict[c_name] = val

                med_name = item_dict.get("medicine_name") or ""
                med_name = re.sub(r"^\s*\d+\s*[\.\)]?\s*", "", med_name).strip()
                med_name = re.sub(r"(\d+)\s*m[!1](?!\w)", r"\1ml", med_name)

                supp_name_clean = (data.get("supplier_name") or "").lower().strip()
                if med_name and supp_name_clean and (supp_name_clean in med_name.lower() or med_name.lower() in supp_name_clean):
                    continue
                if med_name and any(sp in med_name.lower() for sp in store_stop_phrases):
                    continue

                batch_val = item_dict.get("batch")
                hsn_val = item_dict.get("hsn")
                exp_val = item_dict.get("expiry")

                norm_exp = None
                if exp_val:
                    m = re.search(r"(\d{1,2})[-/](\d{2,4})", exp_val)
                    if m:
                        m_str, y_str = m.groups()
                        y_full = f"20{y_str}" if len(y_str) == 2 else y_str
                        norm_exp = f"{y_full}-{int(m_str):02d}"

                qty = _safe_float(item_dict.get("quantity"), 1.0) or 1.0
                rate = _safe_float(item_dict.get("purchase_rate"), 0.0) or 0.0
                mrp = _safe_float(item_dict.get("mrp"), None) if has_mrp_column else None
                tot = _safe_float(item_dict.get("line_total"), round(qty * rate, 2)) or round(qty * rate, 2)
                disc = _safe_float(item_dict.get("discount"), 0.0) or 0.0
                tax = _safe_float(item_dict.get("tax"), 0.0) or 0.0

                if len(med_name) >= 3 and (rate > 0 or tot > 0):
                    items.append({
                        "product_name": med_name,
                        "raw_medicine_name": med_name,
                        "hsn_code": hsn_val,
                        "batch_number": batch_val,
                        "expiry_date": norm_exp,
                        "received_quantity": qty,
                        "free_quantity": _safe_float(item_dict.get("free_quantity"), 0.0) or 0.0,
                        "base_unit": "strip" if "strip" in lower else ("box" if "box" in lower else "units"),
                        "mrp": mrp,
                        "purchase_rate": rate,
                        "discount_percent": disc,
                        "tax_percentage": tax,
                        "line_total": tot,
                    })
                    continue

        # -------------------------------------------------------------------
        # Branch B: Standard OCR line parsing (token-based + layout-based)
        # -------------------------------------------------------------------
        e_ym_match = re.search(r"\b(20\d{2})[-/](0?[1-9]|1[0-2])(?!\s*[-/]\s*\d{1,2})\b", line)
        e_my_match = re.search(r"\b(0?[1-9]|1[0-2])[-/](20\d{2}|\d{2})\b", line)
        if e_ym_match:
            exp_start, exp_end = e_ym_match.span()
            y_str, m_str = e_ym_match.groups()
            expiry = f"{y_str}-{int(m_str):02d}"
        elif e_my_match:
            exp_start, exp_end = e_my_match.span()
            m_str, y_str = e_my_match.groups()
            if len(y_str) == 2:
                y_str = f"20{y_str}"
            expiry = f"{y_str}-{int(m_str):02d}"
        else:
            m_name_match = re.search(r"\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*[\s\-\/\.]*(20\d{2}|\d{2})\b", line, re.IGNORECASE)
            if m_name_match:
                months_map = {"jan": "01", "feb": "02", "mar": "03", "apr": "04", "may": "05", "jun": "06",
                              "jul": "07", "aug": "08", "sep": "09", "oct": "10", "nov": "11", "dec": "12"}
                exp_start, exp_end = m_name_match.span()
                m_name, y_str = m_name_match.groups()
                m_num = months_map.get(m_name[:3].lower(), "12")
                if len(y_str) == 2:
                    y_str = f"20{y_str}"
                expiry = f"{y_str}-{m_num}"
            else:
                med_keywords = ["tab", "cap", "syp", "inj", "gel", "cream", "drop", "ointment", "susp", "strip", "box", "mg", "ml", "gm", "powder", "mask", "syrup"]
                has_med = any(re.search(rf"\b{kw}\b", line, re.IGNORECASE) for kw in med_keywords)
                if not has_med:
                    continue
                exp_start = len(line)
                exp_end = len(line)
                expiry = None

        pre_exp = line[:exp_start].strip(" |:=-_")
        post_exp = line[exp_end:].strip()

        # Clean serial number and leading OCR noise like ‘3 |, 1 |, 2. |
        if "|" in pre_exp:
            pipe_parts = [p.strip() for p in pre_exp.split("|") if p.strip()]
            if len(pipe_parts) >= 2 and len(pipe_parts[0]) <= 5 and any(c.isdigit() for c in pipe_parts[0]):
                pre_clean = " ".join(pipe_parts[1:])
            else:
                pre_clean = " ".join(pipe_parts)
        else:
            pre_clean = re.sub(r"^\s*['\"`‘“’]?\s*\d+\s*[\.\)]?\s*", "", pre_exp)

        pre_clean = pre_clean.strip(" |:=-_‘“’'\"`~")
        pre_clean = re.sub(r"(\d+)\s*m[!1]?(?!\w)", r"\1ml", pre_clean)
        tokens = [t.strip(" |:=-_‘“’'\"`~") for t in pre_clean.split() if t.strip(" |:=-_‘“’'\"`~")]

        batch = None
        hsn = None

        if len(tokens) >= 3:
            last = tokens[-1]
            prev = tokens[-2]
            # Case 1: prev is HSN (4-8 digits) and last is batch (alphanumeric or 3+ chars)
            if re.match(r"^\d{4,8}$", prev) and ((any(c.isalpha() for c in last) and any(c.isdigit() for c in last)) or len(last) >= 3):
                hsn = prev
                batch = last.upper()
                name_clean = " ".join(tokens[:-2])
            # Case 2: last is alphanumeric batch
            elif (any(c.isalpha() for c in last) and any(c.isdigit() for c in last)) or len(last) >= 4:
                batch = last.upper()
                if re.match(r"^\d{4,8}$", prev) or (has_hsn_column and prev.isdigit()):
                    hsn = prev
                    name_clean = " ".join(tokens[:-2])
                else:
                    name_clean = " ".join(tokens[:-1])
            # Case 3: last is HSN (4-8 digits) and prev is batch
            elif re.match(r"^\d{4,8}$", last):
                hsn = last
                if (any(c.isalpha() for c in prev) and any(c.isdigit() for c in prev)) or len(prev) >= 4:
                    batch = prev.upper()
                    name_clean = " ".join(tokens[:-2])
                else:
                    name_clean = " ".join(tokens[:-1])
            else:
                name_clean = pre_clean
        elif len(tokens) == 2:
            if any(c.isdigit() for c in tokens[-1]):
                batch = tokens[-1].upper()
                name_clean = tokens[0]
            else:
                name_clean = pre_clean
        else:
            name_clean = pre_clean

        if batch is None and batch_before_expiry and expiry and len(tokens) >= 2:
            # Short batch numbers such as 553 or 020 look like part of the name.
            if re.fullmatch(r"\d{1,3}", tokens[-1]):
                batch = tokens[-1]
                name_clean = " ".join(tokens[:-1])

        if len(name_clean) < 3:
            continue

        supp_name_clean = (data.get("supplier_name") or "").lower().strip()
        if supp_name_clean and (supp_name_clean in name_clean.lower() or name_clean.lower() in supp_name_clean):
            continue
        if any(sp in name_clean.lower() for sp in store_stop_phrases):
            continue

        # Extract numeric values from post_exp
        # First handle thousands separators (comma followed by exactly 3 digits, e.g. 1,000)
        cleaned_post = re.sub(r"(\d),(\d{3})(?!\d)", r"\1\2", post_exp)
        # Then handle comma used as decimal separator (comma followed by 1 or 2 digits, e.g. 12,00 -> 12.00)
        cleaned_post = re.sub(r",(?=\d{1,2}\b)", ".", cleaned_post)
        # Remove any remaining lone commas between digits
        cleaned_post = re.sub(r"(\d),(\d)", r"\1\2", cleaned_post)
        cleaned_post = cleaned_post.strip(" |:=-_")
        # Replace leading OCR artifacts for 1 (e.g. 'w 80.00' or 'l 80.00' or '| 20.00')
        cleaned_post = re.sub(r"^[wlIi|\]\[]\s+(?=\d)", "1 ", cleaned_post)

        num_matches = re.finditer(r"\b(\d+)(?:\.(\d+))?\b|\b(\d+)\.(?!\d)", cleaned_post)
        num_strs = [m.group(0).rstrip(".") for m in num_matches if m.group(0).rstrip(".")]
        raw_nums = [_safe_float(n) for n in num_strs if _safe_float(n) is not None]
        if not raw_nums or any(n >= max_qty_limit for n in raw_nums):
            continue
        nums = raw_nums

        qty = 1.0
        free_qty = 0.0
        mrp = None
        rate = 0.0
        tax = NOT_PRINTED_GST
        line_total = 0.0
        disc = 0.0
        quantity_not_printed = False
        amount_not_printed = False

        # Match numbers with header columns if count aligns
        if post_exp_cols and len(nums) == len(post_exp_cols):
            mapping = dict(zip(post_exp_cols, nums))
            qty = mapping.get("quantity", 1.0)
            quantity_not_printed = "quantity" not in mapping
            free_qty = mapping.get("free_quantity", 0.0)
            rate = mapping.get("purchase_rate", 0.0)
            mrp = mapping.get("mrp") if has_mrp_column else None
            tax = mapping.get("tax", NOT_PRINTED_GST)
            disc = mapping.get("discount", 0.0)
            line_total = mapping.get("line_total", 0.0)
        elif len(nums) >= 7:
            # Typical B2B / wholesale invoice with 7+ numeric fields after expiry:
            # [qty_ordered, qty_supplied, free_qty, mrp_cand, rate_cand, tax_cand, ..., line_total]
            qty_ord, qty_sup, free_qty, mrp_c, rate_c, tax_c = nums[:6]
            line_total = nums[-1]
            qty = qty_sup if qty_sup > 0 else (qty_ord if qty_ord > 0 else 1.0)
            mrp = mrp_c if has_mrp_column or (mrp_c > rate_c > 0) else None
            rate = rate_c
            tax = tax_c
        elif len(nums) == 6:
            n0, n1, n2, n3, n4, n5 = nums[:6]
            if has_mrp_column:
                qty, free_qty, mrp, rate, tax, line_total = nums[:6]
            else:
                # Mathematical reconciliation:
                # Candidate A: [qty, free_qty, mrp, rate, tax, line_total]
                calc_a = (n0 * n3) * (1 + n4 / 100.0)
                calc_a_flat = (n0 * n3) + n4
                if abs(calc_a - n5) < 1.0 or abs(calc_a_flat - n5) < 1.0 or (n2 > n3 and abs(n0 * n3 - n5) < 1.0):
                    qty, free_qty, mrp, rate, tax, line_total = n0, n1, n2, n3, n4, n5
                else:
                    # Candidate B: [qty, rate, disc, tax, ?, line_total]
                    qty, rate, disc, tax, line_total = n0, n1, n2, n3, n5
                    mrp = None
        elif len(nums) == 5:
            n0, n1, n2, n3, n4 = nums
            if has_mrp_column:
                qty, free_qty, mrp, rate, line_total = nums
                tax = NOT_PRINTED_GST
            else:
                # Invoices WITHOUT an MRP column (e.g. Qty, List Price, Discount, Tax %, Amount)
                # Test candidate A: [qty, rate, disc, tax, line_total]
                calc_disc_tax = (n0 * n1 - n2) * (1 + n3 / 100.0)
                calc_tax_only = (n0 * n1) * (1 + n3 / 100.0)
                calc_flat = (n0 * n1) - n2 + n3
                calc_pure = n0 * n1
                if abs(calc_disc_tax - n4) < 1.0 or abs(calc_tax_only - n4) < 1.0 or abs(calc_flat - n4) < 1.0 or abs(calc_pure - n4) < 1.0:
                    qty = n0
                    rate = n1
                    disc = n2
                    tax = n3
                    line_total = n4
                    mrp = None
                else:
                    # Check candidate B: [qty, free_qty, mrp, rate, line_total] ONLY IF n2 > n3 and (n0*n3 ≈ n4)
                    if n2 > n3 and abs(n0 * n3 - n4) < 1.0:
                        qty = n0
                        free_qty = n1
                        mrp = n2
                        rate = n3
                        line_total = n4
                        tax = NOT_PRINTED_GST
                    else:
                        qty = n0
                        rate = n1
                        disc = n2
                        tax = n3
                        line_total = n4
                        mrp = None
                        is_overall_ambiguous = True
        elif len(nums) == 4:
            n0, n1, n2, n3 = nums
            if has_mrp_column:
                qty, mrp, rate, line_total = nums
                free_qty = 0.0
                tax = NOT_PRINTED_GST
            else:
                calc_a = (n0 * n1) * (1 + n2 / 100.0)
                calc_a_flat = (n0 * n1) + n2
                calc_a_pure = n0 * n1

                calc_b_flat_disc = (n0 - n1) * (1 + n2 / 100.0)
                calc_b_pct_disc = (n0 * (1 - n1 / 100.0)) * (1 + n2 / 100.0)
                calc_b_no_disc = n0 * (1 + n2 / 100.0)

                if abs(calc_b_flat_disc - n3) < 1.0 or abs(calc_b_pct_disc - n3) < 1.0 or abs(calc_b_no_disc - n3) < 1.0:
                    qty = 1.0
                    rate = n0
                    disc = n1
                    tax = n2
                    line_total = n3
                    mrp = None
                elif abs(calc_a - n3) < 1.0 or abs(calc_a_flat - n3) < 1.0 or abs(calc_a_pure - n3) < 1.0:
                    qty = n0
                    rate = n1
                    tax = n2
                    line_total = n3
                    mrp = None
                else:
                    qty = n0
                    rate = n1
                    tax = n2
                    line_total = n3
                    mrp = None
        elif len(nums) == 3:
            qty, rate, line_total = nums
            free_qty = 0.0
            mrp = None
            tax = NOT_PRINTED_GST
        elif len(nums) == 2:
            qty, rate = nums
            free_qty = 0.0
            mrp = None
            tax = NOT_PRINTED_GST
            line_total = round(qty * rate * 1.12, 2)
            amount_not_printed = True
        elif len(nums) == 1 and amount_only:
            # The one figure is the price of the line, not a quantity.
            qty = 1.0
            rate = line_total = nums[0]
            quantity_not_printed = True
        elif len(nums) == 1:
            qty = nums[0]
            free_qty = 0.0
            rate = 0.0
            mrp = None
            tax = NOT_PRINTED_GST
            line_total = 0.0
        else:
            continue

        # Decimal normalization for OCR dropped decimal points
        if line_total > 0 and qty > 0:
            calc_rate = round(line_total / qty, 2)
            if rate > 50 and (0.5 * calc_rate <= (rate / 100.0) <= 1.5 * calc_rate or abs((rate / 100) - calc_rate) < 1.0):
                rate = round(rate / 100.0, 2)
            elif rate > 50 and (0.5 * calc_rate <= (rate / 10.0) <= 1.5 * calc_rate or abs((rate / 10) - calc_rate) < 1.0):
                rate = round(rate / 10.0, 2)
            elif rate == 0 and calc_rate > 0:
                rate = calc_rate

            if mrp and mrp > 50 and mrp > rate * 5:
                if mrp / 100.0 >= rate * 0.9:
                    mrp = round(mrp / 100.0, 2)
                elif mrp / 10.0 >= rate * 0.9:
                    mrp = round(mrp / 10.0, 2)
                elif mrp / 10 > rate:
                    mrp = round(mrp / 10, 2)

        mrp_as_read = mrp
        # Do not allow MRP to be less than purchase rate if both are present
        if mrp is not None and rate > 0 and mrp > 0 and mrp < rate:
            # If MRP was incorrectly swapped with discount or tax, leave it null
            mrp = None

        # Normalize tax percentage if OCR dropped decimal point (e.g. 1200 -> 12.0)
        if tax > 100:
            if tax / 100.0 <= 28.0:
                tax = round(tax / 100.0, 2)
            elif tax / 10.0 <= 28.0:
                tax = round(tax / 10.0, 2)
            else:
                tax = NOT_PRINTED_GST

        items.append({
            "product_name": name_clean,
            "raw_medicine_name": name_clean,
            "hsn_code": hsn,
            "batch_number": batch,
            "expiry_date": expiry,
            "received_quantity": qty,
            "free_quantity": free_qty,
            "base_unit": "strip" if "strip" in lower else ("box" if "box" in lower else "units"),
            "mrp": mrp,
            "purchase_rate": rate,
            "discount_percent": disc,
            "tax_percentage": tax,
            "line_total": line_total,
        })
        if quantity_not_printed:
            items[-1]["_quantity_not_printed"] = True
        # What the bill itself does not say, so the check never treats a
        # stand-in as a printed value.
        items[-1]["_gst_not_printed"] = isinstance(tax, _NotPrinted)
        items[-1]["_amount_not_printed"] = amount_not_printed
        items[-1]["_rate_not_printed"] = bool(header_info) and "purchase_rate" not in cols and "line_total" in cols
        items[-1]["_mrp_read"] = mrp_as_read

    # Columnar distributor bills (HSN, expiry, MRP, product, batch, qty, rate,
    # GST, amount on one line) are read by a dedicated row reader that checks
    # each row with arithmetic. Prefer it whenever it finds at least as many rows.
    structured_items = (
        parse_structured_rows(lines[start_idx:], header_info.get("columns") or [])
        if header_info
        else []
    )
    amounts_include_tax = True
    if not structured_items:
        # Bills that print the product name first (GST% HSN MFR MRP BATCH ...).
        structured_items, amounts_include_tax = parse_name_first_rows(lines)
    # The row readers check each row's arithmetic; lines the general parser
    # picked up without any price ("Memo No. ... Date ...") are not medicines.
    priced_items = [it for it in items if (it.get("line_total") or 0) > 0 or (it.get("purchase_rate") or 0) > 0]
    if structured_items and len(structured_items) >= len(priced_items):
        items = structured_items
        is_overall_ambiguous = False
        net_sum = round(sum(it["line_total"] for it in items), 2)
        total = data.get("total_amount")
        if amounts_include_tax:
            taxable = round(
                sum(
                    it["received_quantity"] * it["purchase_rate"] * (1 - (it.get("discount_percent") or 0) / 100)
                    for it in items
                ),
                2,
            )
            if not total or abs(total - net_sum) > max(1.0, net_sum * 0.01):
                # The rows add up to the bill; a stray "Total" figure elsewhere
                # on the page (a column header, a credit note) does not.
                data["total_amount"] = net_sum
            data["subtotal"] = taxable
            data["total_tax"] = round((data["total_amount"] or net_sum) - taxable, 2)
        else:
            # Row amounts are before GST; the bill adds GST and a round-off at
            # the bottom ("GST 24.14 ... R.Off Rs.0.43 INVOICE AMT Rs. 507.00").
            data["subtotal"] = net_sum
            expected_tax = round(sum(it["line_total"] * (it.get("tax_percentage") or 0) / 100 for it in items), 2)
            printed_tax = re.search(r"(?i)\b(?:total\s+)?gst\s*(?:amt|amount)?\s*[:=]?\s*(?:rs\.?\s*)?(\d+\.\d{2})", raw_text)
            tax = float(printed_tax.group(1)) if printed_tax else expected_tax
            if abs(tax - expected_tax) > max(1.0, expected_tax * 0.05):
                tax = expected_tax
            data["total_tax"] = round(tax, 2)
            printed_round = re.search(r"(?i)\b(?:r\.?\s*off|round(?:ing|\s*off))\s*[:=]?\s*(?:rs\.?\s*)?(-?\d+\.\d{2})", raw_text)
            if not total or abs(total - (net_sum + tax)) > 1.0:
                total = round(net_sum + tax, 2)
                if printed_round:
                    total = round(total + float(printed_round.group(1)), 2)
            data["total_amount"] = total
            data["round_off"] = round(total - net_sum - tax, 2) + 0.0

    first_line_supplier = supplier_from_first_line(lines[0]) if lines else None
    current_supplier = (data.get("supplier_name") or "").lower()
    if first_line_supplier and (
        not current_supplier or "@" in current_supplier or "emai" in current_supplier
        or "emal" in current_supplier or len(current_supplier) > 60
        or (first_line_supplier.lower() in current_supplier and first_line_supplier.lower() != current_supplier)
    ):
        data["supplier_name"] = first_line_supplier

    for item in items:
        item["batch_number"] = clean_batch(item.get("batch_number"))
        # The row readers already drop the company column of the bills they know.
        company_in_name = has_company_column and item not in structured_items
        name = name_without_company(item["product_name"], company_in_name)
        item["product_name"] = item["raw_medicine_name"] = name
    data["items"] = items
    data["_header_detected"] = bool(header_info) and bool(header_info["header_line"])
    data["_columns"] = list(header_info["columns"]) if header_info else []
    data["_header_line"] = header_info["header_line"] if header_info else ""
    data["_is_ambiguous"] = is_overall_ambiguous

    # Consistent totals calculation if not extracted directly from document text
    if not data["subtotal"] and items:
        data["subtotal"] = round(sum(it["line_total"] for it in items), 2)
    if not data["total_tax"] and items:
        data["total_tax"] = round(sum(it["line_total"] * (it.get("tax_percentage", 12.0) / 100.0) for it in items), 2)
    if not data["total_amount"] and items:
        data["total_amount"] = round((data["subtotal"] or 0.0) + (data["total_tax"] or 0.0), 2)

    return data

