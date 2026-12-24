"""Bills whose figures do not add up go to Gemini; the rest never leave."""

import asyncio
import io
import json

import httpx
import pytest
from PIL import Image

from app.modules.purchase_invoice_scanning import gemini_reader, ocr_providers
from app.modules.purchase_invoice_scanning.bill_checks import find_doubts, find_unseen_values
from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser
from tests.test_columnar_invoice_rows import AMEYA_OCR_TEXT, ANAND_OCR_TEXT, OCR_TEXT

# The text is read correctly here, but the rules pick the tax code as the
# quantity and the manufacturing date as the expiry.
SAMPLE_TEXT = """MediCare
Invoice No: 27 Date: 13/12/2024
No. Name of Product / Service Batch No MFG Date Expiry Date HSN/ SAC Qty MRP Rate Disc. Taxable Value
1 Paracetamol 500 mg A1 Dec 2024 Dec 2026 30045031 10 TBS 50.00 40.00 10.00 360.00
2 Cough Syrup (200ml) 30045031 Jul 2023 Dec 2025 30045031 20 BTL 90.00 80.00 10.00 1,440.00
Total 30 2,016.00
"""

GOOD_REPLY = {
    "supplier_name": "MediCare", "invoice_number": "27", "invoice_date": "2024-12-13", "total_amount": "2,016.00",
    "items": [
        {"product_name": "Paracetamol 500 mg", "batch_number": "A1", "expiry_date": "2026-12", "hsn_code": 30045031,
         "received_quantity": 10, "mrp": 50, "purchase_rate": 40, "discount_percent": 10, "tax_percentage": 12,
         "line_total": 360},
        {"product_name": "Cough Syrup (200ml)", "batch_number": "30045031", "expiry_date": "2025-12",
         "received_quantity": "20", "mrp": 90, "purchase_rate": 80, "discount_percent": 10, "tax_percentage": 12,
         "line_total": "1,440.00"},
    ],
}


@pytest.mark.parametrize("text", [OCR_TEXT, AMEYA_OCR_TEXT, ANAND_OCR_TEXT])
def test_correct_bills_have_no_doubts(text):
    assert find_doubts(fallback_rule_based_parser(text), text) == []


def test_values_in_the_wrong_boxes_are_noticed():
    fields = {(d["line"], d["field"]) for d in find_doubts(fallback_rule_based_parser(SAMPLE_TEXT), SAMPLE_TEXT)}
    assert {(0, "received_quantity"), (1, "received_quantity"), (1, "expiry_date")} <= fields


def test_missing_rows_and_wrong_sums_are_noticed():
    parsed = fallback_rule_based_parser(ANAND_OCR_TEXT)
    parsed["items"] = parsed["items"][:3]
    assert {d["field"] for d in find_doubts(parsed, ANAND_OCR_TEXT)} == {"items", "total_amount"}
    parsed = fallback_rule_based_parser(ANAND_OCR_TEXT)
    parsed["items"][1]["received_quantity"] = 3
    assert (1, "line_total") in {(d["line"], d["field"]) for d in find_doubts(parsed, ANAND_OCR_TEXT)}


def test_ai_values_missing_from_the_photo_text_are_pointed_out():
    data = fallback_rule_based_parser(ANAND_OCR_TEXT)
    assert find_unseen_values(data, ANAND_OCR_TEXT) == []
    data["items"][0]["batch_number"] = "INVENTED9"
    data["items"][4]["mrp"] = 199.99
    assert [(n["line"], n["field"]) for n in find_unseen_values(data, ANAND_OCR_TEXT)] == [
        (0, "batch_number"), (4, "mrp"),
    ]


@pytest.fixture
def scan(tmp_path, monkeypatch):
    """Run the pipeline on a photo with the given text and a fake Gemini."""
    photo = tmp_path / "bill.jpg"
    out = io.BytesIO()
    Image.new("RGB", (3000, 1000), "white").save(out, format="JPEG")
    photo.write_bytes(out.getvalue())
    sent: list[httpx.Request] = []

    def run(text, answers, key="test-key"):
        replies = list(answers)

        def handler(request):
            sent.append(request)
            status, reply = replies.pop(0)
            body = {"candidates": [{"content": {"parts": [{"text": json.dumps(reply)}]}}]}
            return httpx.Response(status, json=body)

        async def read(_path):
            return text

        real_client = httpx.AsyncClient
        monkeypatch.setattr(
            gemini_reader.httpx, "AsyncClient",
            lambda **kw: real_client(transport=httpx.MockTransport(handler), **kw),
        )
        monkeypatch.setattr(ocr_providers, "extract_text_from_file", read)
        monkeypatch.setattr(ocr_providers, "local_ocr_available", lambda: True)
        for module in (gemini_reader, ocr_providers):
            monkeypatch.setattr(module, "gemini_key", lambda: key)
        return asyncio.run(ocr_providers.run_ocr_pipeline(photo, override_order=["tesseract", "gemini"])), sent

    return run


def test_a_correct_bill_is_never_sent(scan):
    result, sent = scan(ANAND_OCR_TEXT, [])
    assert sent == []
    assert result["_provider_used"] == "tesseract"
    assert len(result["items"]) == 5 and result["_review_notes"] == []


def test_a_doubtful_bill_is_read_by_gemini(scan):
    result, sent = scan(SAMPLE_TEXT, [(200, GOOD_REPLY)])
    assert len(sent) == 1
    prompt = json.loads(sent[0].content)["systemInstruction"]["parts"][0]["text"]
    assert '"discount_percent": float or null' in prompt
    assert "test-key" not in str(sent[0].url)  # the key travels in a header
    assert result["_provider_used"] == "gemini"
    assert [(i["received_quantity"], i["expiry_date"], i["line_total"]) for i in result["items"]] == [
        (10, "2026-12", 360), (20, "2025-12", 1440),
    ]
    assert result["_review_notes"] == []


def test_backup_model_is_used_when_the_first_is_busy(scan):
    result, sent = scan(SAMPLE_TEXT, [(503, {}), (200, GOOD_REPLY)])
    assert len(sent) == 2 and result["_provider_used"] == "gemini"


def test_a_hanging_model_leaves_time_for_the_backup(scan, monkeypatch):
    monkeypatch.setattr(gemini_reader, "_MODEL_SECONDS", 5.0)
    waited = []

    async def fake_wait(request, seconds):
        waited.append(seconds)
        if len(waited) == 1:
            request.close()
            raise asyncio.TimeoutError
        return await request

    monkeypatch.setattr(gemini_reader.asyncio, "wait_for", fake_wait)
    monkeypatch.setattr(gemini_reader, "_TOTAL_SECONDS", 30.0)
    result, _ = scan(SAMPLE_TEXT, [(200, GOOD_REPLY)])
    assert waited == [5.0, 5.0] and result["_provider_used"] == "gemini"


def test_without_a_key_nothing_is_sent_and_doubts_are_shown(scan):
    result, sent = scan(SAMPLE_TEXT, [], key="")
    assert sent == []
    assert result["_provider_used"] == "tesseract"
    assert any(n["field"] == "received_quantity" for n in result["_review_notes"])


@pytest.mark.parametrize("answers", [[(403, {})] * 3, [(200, "sorry"), (200, ["x"]), (500, {})], [(200, {"items": []})]])
def test_a_failed_gemini_reading_keeps_the_local_one(scan, answers):
    result, _ = scan(SAMPLE_TEXT, answers)
    assert result["_provider_used"] == "tesseract"
    assert len(result["items"]) == 2 and result["_review_notes"]


def test_odd_values_from_gemini_are_left_blank():
    data = gemini_reader.tidy_reply({"invoice_date": "soon", "items": [
        "junk", {"product_name": ""},
        {"product_name": "A", "expiry_date": "00/00", "mrp": "n/a", "received_quantity": -4, "batch_number": "null"},
    ]})
    assert data["invoice_date"] is None and len(data["items"]) == 1
    item = data["items"][0]
    assert (item["expiry_date"], item["mrp"], item["received_quantity"], item["batch_number"]) == (None, None, 0, None)


def test_gst_printed_only_at_the_bottom_is_applied_to_the_rows():
    row = {"product_name": "A", "received_quantity": 10, "purchase_rate": 40, "discount_percent": 10, "line_total": 360}
    data = gemini_reader.tidy_reply({"total_tax": 43.2, "total_amount": 403.2, "items": [row]})
    assert data["items"][0]["tax_percentage"] == 12 and find_doubts(data) == []
    data = gemini_reader.tidy_reply({"total_tax": 30, "items": [row]})  # no GST rate fits
    assert data["items"][0]["tax_percentage"] == 0
