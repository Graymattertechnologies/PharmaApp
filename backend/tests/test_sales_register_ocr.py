"""Sales register OCR: same table readers as supplier bills, matched to shop stock."""
from app.modules.ai_document_scanning.service import (
    _best_stock_match,
    _parse_register_lines,
    parse_sales_register,
)

PRINTED_REGISTER = """SACHO SATRAM MEDICAL, JALGAON
DAILY SALES REGISTER Date: 08/12/2026
Bill Product Name Batch Exp Qty Rate Amount
101 Dolo 650mg Tab D0270846 08/27 10 2.10 21.00
101 Pan-D 40mg Cap PD2611 04/28 15 11.50 172.50
102 Benadryl Cough Syrup 150ml BN24A9 10/27 1 125.00 125.00
103 Dolo 650mg Tab D0270846 08/27 5 2.10 10.50
103 Montair LC 10mg MLC0912 01/28 10 18.20 182.00
104 Volini Gel 30g VG5521 06/28 1 145.00 145.00
105 Telma 40mg TL7731 09/28 14 9.80 137.20
Total Sales 793.20
"""


def test_printed_register_reads_every_medicine_and_merges_repeats():
    lines = parse_sales_register(PRINTED_REGISTER)
    by_name = {l["medicine_name"]: l for l in lines}
    assert len(lines) == 6
    dolo = by_name["Dolo 650mg"]
    assert dolo["quantity"] == 15  # bills 101 and 103 together
    assert dolo["amount"] == 31.5
    assert dolo["batch_number"] == "D0270846"
    assert by_name["Pan-D 40mg"]["quantity"] == 15
    assert by_name["Telma"]["quantity"] == 14
    # Bill numbers are not part of the medicine name.
    assert not any(name[0].isdigit() for name in by_name)


def test_plain_list_without_table_header_is_left_to_line_reader():
    text = "Dolo 650 - 10 tab\nPan D 40 2 strip\nBenadryl syp 2 bottle\nTelma 40\n"
    assert parse_sales_register(text) == []
    lines = _parse_register_lines(text)
    quantities = {l["medicine_name"].split()[0].lower(): l["quantity"] for l in lines}
    assert quantities["dolo"] == 10
    assert quantities["pan"] == 2
    assert quantities["benadryl"] == 2
    # "Telma 40" has no unit: 40 is the strength, not a quantity, so it is
    # left for the shopkeeper instead of guessed.
    assert "telma" not in quantities


STOCK = [
    {"product_id": "P1", "name": "Dolo 650mg"},
    {"product_id": "P2", "name": "Dolo 1000mg"},
    {"product_id": "P3", "name": "Dolonex DT"},
    {"product_id": "P4", "name": "Pan-D 40mg"},
    {"product_id": "P5", "name": "Telma 40mg"},
    {"product_id": "P6", "name": "Telma H 40mg"},
]


def test_stock_match_needs_same_brand_and_strength():
    match = _best_stock_match("Dolo 650 Tab", STOCK)
    assert match is not None and match[0]["product_id"] == "P1"
    assert _best_stock_match("Dolo 500", STOCK) is None  # no 500 in stock
    assert _best_stock_match("Dolonex", STOCK)[0]["product_id"] == "P3"
    assert _best_stock_match("Pan D 40", STOCK)[0]["product_id"] == "P4"
    assert _best_stock_match("Crocin 650", STOCK) is None


def test_stock_match_prefers_closest_name():
    assert _best_stock_match("Telma 40", STOCK)[0]["product_id"] == "P5"
    assert _best_stock_match("Telma H 40", STOCK)[0]["product_id"] == "P6"
