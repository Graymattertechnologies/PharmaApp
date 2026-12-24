"""Distributor bill photographed sideways (Padmalaya Agencies, Marg layout).

The text below is what the OCR engine returns for the real photo. Pen ticks
before quantities come through as "r", "<", "C"; "5%" comes through as "58".
"""

from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser

OCR_TEXT = """PADMALAYA AGENCIES SACHO SATRAM MEDICAL JALGAON TAX INVOICE
NEAR R.R. SCHOOL, BESIDE ORCHID HOSPITA JALGAON JALGAON, JALGAON PC:2668
PH:0257 2235916,02572235917,18,19,20 PH:8308979886,9325221499 Inv No :S/50336
Emall : admin@padmalayaagencies.com PAN: ACCPM6488J GST: PAN: Inv Dt : 31/10/2026 (SAT)
GST:27AAAPS3333C1Z3 DL:20 JAL 228221*21 JAL 228223, SMAN:10-NILESH [SUN] Due Dt : 10/11/2026 CR
HSN LOC MFG EXP. M.R.P. PACK PRODUCT DESCRIPTION BATCH QTY FREE RATE GST NET AMT
30049099 CAE MACQ05/28 113.4310S MACVERT 24 (5+1) G3676001 1 86.42 58 88.03
30049091 D JENP/07/27 96.60 60ML PIRITEXYL LS JUNIOR EXPEC PLJ012601 75 73.60 58 374.80
30049082 E HHEA09/27 152.60 HOS BRIVATAB 50MG HH2510575 <2 116.27 59 236.84
30049035 EEF BLUE06/28 <33.00 TOTAB ETERNA MD TAB (1+1) ZGR2629 r1 C1 25.14 58 25.61
30049079 B100 AJAP06/29 91.29 20TAB MET XL 25 TAB 20S GT09096 11 69.55 54 70.84
30049079 A137 IPC3 01/29 132.20 JOTAB CTD M-6.25/25 TAB EXO0526004AK 11 100.72 56 102.58
phatvine AMOUNT SCH AMT DISC AMT TAXABLE GCESS CGST CGST AMT SGST SGST AMT TOTAL AMT
HDFC 17858970000507 IFSC HDFC0001785 882.37 0.00 26.47 855.90 0.00 2.58 21.40 2.59 898.70
is no flow Additonal consideration directy or indirectly from the buyer DN Ref: 242 AD/LS Amt 0.00
ORIGINAL FOR RECIPIENT Cn PBy Pckd By Authorised Signatory CN/DN AMt:56.00 TO PAY 955.00
"""


def test_sideways_distributor_bill_reads_every_row():
    parsed = fallback_rule_based_parser(OCR_TEXT)
    assert parsed["supplier_name"] == "PADMALAYA AGENCIES"
    assert parsed["invoice_number"] == "S/50336"
    assert parsed["invoice_date"] == "2026-10-31"
    assert parsed["total_amount"] == 898.70
    assert parsed["subtotal"] == 855.90
    assert parsed["total_tax"] == 42.80

    rows = {item["batch_number"]: item for item in parsed["items"]}
    assert list(rows) == ["G3676001", "PLJ012601", "HH2510575", "ZGR2629", "GT09096", "EXO0526004AK"]

    piritexyl = rows["PLJ012601"]
    assert piritexyl["product_name"] == "PIRITEXYL LS JUNIOR EXPEC"
    assert piritexyl["received_quantity"] == 5  # "75" was a tick mark + 5; fixed from the amount
    assert piritexyl["expiry_date"] == "2027-07"
    assert piritexyl["mrp"] == 96.60
    assert piritexyl["purchase_rate"] == 73.60
    assert piritexyl["tax_percentage"] == 5
    assert piritexyl["discount_percent"] == 3.0

    eterna = rows["ZGR2629"]
    assert (eterna["received_quantity"], eterna["free_quantity"]) == (1, 1)
    assert rows["G3676001"]["mrp"] == 113.43  # pack "10S" stuck to the MRP
    assert rows["HH2510575"]["product_name"] == "BRIVATAB 50MG"


AMEYA_OCR_TEXT = """Lomer Copy GST INVOICE AMEYA DISTRIBUTORS
GSTIN:URD State:27 M 54,FIRST FLOOR,NEW B.J.MARK
CHO SATRAM MEDICAL & GEM. ST. (1651) Phone:0257-2241071/7588052544
GAON GSTIN No.27AGBPN0463D1ZS PAN No.AGBPN0463D
Ph:9325221499 20/21JAG/2929 D.L.No. 20B-JAL-174665,21B-JAL-174666
State Code/Name:27 Maha. F.L.No.2151714500187 22/03/2027
TNVOICE NO.: L264 DATE:06/11/2026 DUE DATE: 13/11/2026 CRMO
PRODUCT PARTICULARS GST% HSN Code MFR MRR BATCH NO EXP PACK QTY+DiscQt RATE SchDisc CashDis AMOUNT
# = DPCO PRODUCTS. SALE AS PER MRP ON BILL
Memo No. 1235 / Date: 03/11/2026 5% 30049079 USV 152.55 15002836 07/28 20GM 1 116.23 2.32 113.91
ANOVATE OIN. 5% 30049062 USV 65.50 28028806 01/28 15 2 52.40 2.10 102.70
ECOSPRIN AV 75 CAP. 5% 30049039 ESK 178.00 SL2624 11/28 30GM 2 135.62 5.42 265.82
SUFRATE LA CREAM GROSS AMT 492.27 SUB-TOTAL 0.00 9.84 482.43
B-m1;#=-DPCO GST 24.14 Disc.2.00% Rs. 9.84 R.Off Rs.0.43 INVOICE AMT Rs. 507.00
GST On CGST% Amount SGST% Amount
482.43 2.50% 12.07 2.50% 12.07
Rupees Five Hundred Seven Only For AMEYA DISTRIBUTORS
"""


def test_name_first_bill_pairs_names_printed_a_line_low():
    """Dot-matrix bill: each name prints a fraction below its figures."""
    parsed = fallback_rule_based_parser(AMEYA_OCR_TEXT)
    assert parsed["supplier_name"] == "AMEYA DISTRIBUTORS"
    assert parsed["invoice_number"] == "L264"
    assert parsed["invoice_date"] == "2026-11-06"  # not the licence date 22/03/2027
    assert (parsed["subtotal"], parsed["total_tax"], parsed["round_off"], parsed["total_amount"]) == (
        482.43, 24.14, 0.43, 507.00,
    )
    names = [item["product_name"] for item in parsed["items"]]
    assert names == ["ANOVATE OIN", "ECOSPRIN AV 75 CAP", "SUFRATE LA CREAM"]
    anovate, ecosprin, sufrate = parsed["items"]
    assert (anovate["batch_number"], anovate["expiry_date"], anovate["mrp"]) == ("15002836", "2028-07", 152.55)
    assert (anovate["received_quantity"], anovate["purchase_rate"], anovate["line_total"]) == (1, 116.23, 113.91)
    assert (ecosprin["received_quantity"], ecosprin["purchase_rate"], ecosprin["line_total"]) == (2, 52.40, 102.70)
    assert (sufrate["batch_number"], sufrate["received_quantity"], sufrate["line_total"]) == ("SL2624", 2, 265.82)
    assert all(item["discount_percent"] == 2.0 and item["tax_percentage"] == 5 for item in parsed["items"])


ANAND_OCR_TEXT = """GST INVOICE
SAMPLE PHARMA
PHONE:040-00000000 DL No 21,21B: TG/XXX/2026-000001 GST No: 36AAAPS1111A1ZK
To : EXAMPLE MEDICAL STORES Inv No : CR08650
1,,MAIN ROAD DL No : 100/tr/ap/96/rw dt 13/08/2003 Inv Date : 21/12/2026
SNo Product Name Pack Qty. Free. Hsn Code Batch No Exp M.R.P Mfg Rate Dis% Gst% Amount
1 PANTHOR SYP 100ML 5.5 1.5 30049093 PNT26037 02/28 113.00 JUGG 86.10 4.0 5.0 473.55
2 PANKAJKASTURI SMALIA 200g 2.0 0.0 30049011 A063226 03/29 220.00 KUNN 178.78 0.0 5.0 357.56
3 PANKAJKASTURI SYP 200ml 1.0 0.0 30049011 A015726 02/27 220.00 KUNN 180.19 0.0 5.0 180.19
4 ZINDA TILISMATH 5ml 6.0 0.0 30049012 915 00/00 90.00 KUNN 67.95 0.0 5.0 407.70
5 ZERODOL SP TAB 10s 2.0 0.0 30049069 FND0726060 01/29 150.85 SUB 114.94 4.0 5.0 229.88
0% Value : 0.00 CGST Amt SGST Amt Total Bills 5.0 Sub Total : 1648.88
5% Value : 1620.74 40.00 40.00 Tot Outstanding : 8653.00 Adjust (-/+) : 0.00 Less Disc : 28.14
12% Value : 0.00 0.00 0.00 Total Products : 5 Cr Amount : 0.00 GST Amt : 81.04
18% Value : 0.00 0.00 0.00 Total Quantity : 18.0 Dr Amount : 0.00 Rounding : 0.22
"""


def test_bill_with_free_goods_percent_discount_and_no_expiry():
    """Amount is qty x rate; discount and GST are applied at the bottom."""
    parsed = fallback_rule_based_parser(ANAND_OCR_TEXT)
    assert (parsed["subtotal"], parsed["total_tax"], parsed["round_off"], parsed["total_amount"]) == (
        1620.74, 81.04, 0.22, 1702.00,
    )
    rows = [
        (i["product_name"], i["batch_number"], i["expiry_date"], i["received_quantity"], i["free_quantity"],
         i["mrp"], i["purchase_rate"], i["discount_percent"], i["tax_percentage"], i["line_total"])
        for i in parsed["items"]
    ]
    assert rows == [
        ("PANTHOR SYP", "PNT26037", "2028-02", 5.5, 1.5, 113.00, 86.10, 4, 5, 454.61),
        ("PANKAJKASTURI SMALIA", "A063226", "2029-03", 2, 0, 220.00, 178.78, 0, 5, 357.56),
        ("PANKAJKASTURI SYP", "A015726", "2027-02", 1, 0, 220.00, 180.19, 0, 5, 180.19),
        ("ZINDA TILISMATH", "915", None, 6, 0, 90.00, 67.95, 0, 5, 407.70),
        ("ZERODOL SP TAB", "FND0726060", "2029-01", 2, 0, 150.85, 114.94, 4, 5, 220.68),
    ]


def _box(left, top, right, bottom):
    return [[left, top], [right, top], [right, bottom], [left, bottom]]


def test_close_printed_rows_stay_separate():
    """Rows 17px apart (a small photo) must not be merged into one line."""
    from app.common.ocr import _boxes_to_lines

    texts, boxes = ["23"], [_box(75, 262, 95, 299)]
    for top, words in ((246, "1 PANTHOR 5.5 PNT26037 473.55"), (263, "SMALIA 2.0 A063226 357.56"),
                       (280, "KASTURI 1.0 A015726 180.19")):
        cells = words.split()
        for left, word in zip((78, 101, 424, 623, 1149)[-len(cells):], cells):
            texts.append(word)
            boxes.append(_box(left, top, left + 60 if left > 80 else 94, top + 20))
    assert _boxes_to_lines(texts, boxes).splitlines() == [
        "1 PANTHOR 5.5 PNT26037 473.55", "2 SMALIA 2.0 A063226 357.56", "3 KASTURI 1.0 A015726 180.19",
    ]


def test_slightly_uneven_row_is_kept_together():
    from app.common.ocr import _boxes_to_lines

    texts = ["Dolo", "650", "1-0-1"]
    boxes = [_box(10, 100, 80, 120), _box(100, 112, 150, 132), _box(200, 116, 260, 136)]
    assert _boxes_to_lines(texts, boxes) == "Dolo 650 1-0-1"


# Names and phone numbers left out; the medicine rows are as printed.
SHORT_BATCH_OCR_TEXT = """S.P.MEDICALS
DL No:TN/Z00/20/00001 GSTIN No:33AAAPS4444D1Z2
Bill No :27324
Date :26/01/2025
Sno Product Batch Exp. Qty Amount
1 GLYCOMET GP 2 1487 08/26 30 357.00
2 ZITA D 20/10 553 01/26 15 245.00
3 FOURTS B 020 02/26 15 102.00
4 GP 0.5 233 08/26 30 199.50
5 TETANUS TOXOID INJ == [T T] 724 02/27 1 13.08
6 DISPOVAN 2ML NEW 6SA1 09/29 1 7.77
CGST:51.44 SGST:51.44 TOTAL 924.35
GST Amount 102.88
Round Off -0.35
NET AMOUNT 924.00
"""


def test_short_numeric_batches_are_not_left_in_the_name():
    from app.modules.purchase_invoice_scanning.bill_checks import find_doubts

    parsed = fallback_rule_based_parser(SHORT_BATCH_OCR_TEXT)
    assert [(i["product_name"], i["batch_number"], i["received_quantity"], i["line_total"]) for i in parsed["items"]] == [
        ("GLYCOMET GP 2", "1487", 30, 357.00),
        ("ZITA D 20/10", "553", 15, 245.00),
        ("FOURTS B", "020", 15, 102.00),
        ("GP 0.5", "233", 30, 199.50),
        ("TETANUS TOXOID INJ [T T]", "724", 1, 13.08),
        ("DISPOVAN 2ML NEW", "6SA1", 1, 7.77),
    ]
    # Amounts already include GST, so nothing is doubtful here.
    assert find_doubts(parsed, SHORT_BATCH_OCR_TEXT) == []


COMPANY_COLUMN_OCR_TEXT = """SAMPLE MEDICAL AND GENERAL
STORES
No. MD-6620 Date 2026-10-14
No. Particulars Company Name Batch No./Ex. Date Amount
1 Paracetamol 650 (15 tab) Generic PC2241/08-28 32.00
2 Amoxicillin 500 (10 cap) Generic AX1190/ 03-28 118.00
3 Cough Syrup 100 ml Generic CS7781/11-27 95.00
Total 245.00
"""


def test_company_batch_separator_and_amount_go_to_the_right_place():
    parsed = fallback_rule_based_parser(COMPANY_COLUMN_OCR_TEXT)
    assert (parsed["invoice_number"], parsed["total_amount"]) == ("MD-6620", 245.00)
    assert [
        (i["product_name"], i["batch_number"], i["expiry_date"], i["received_quantity"], i["purchase_rate"], i["line_total"])
        for i in parsed["items"]
    ] == [
        ("Paracetamol 650 (15 tab)", "PC2241", "2028-08", 1, 32, 32),
        ("Amoxicillin 500 (10 cap)", "AX1190", "2028-03", 1, 118, 118),
        ("Cough Syrup 100 ml", "CS7781", "2027-11", 1, 95, 95),
    ]


def test_company_is_removed_only_when_the_bill_has_that_column():
    from app.modules.purchase_invoice_scanning.structured_rows import clean_batch, name_without_company

    assert name_without_company("Dolo 650 Micro Labs", True) == "Dolo 650"
    assert name_without_company("Glycomet 500 SR USV", True) == "Glycomet 500 SR"
    assert name_without_company("Cough Syrup Cipla", True) == "Cough Syrup"
    assert name_without_company("ZINDA TILISMATH", True) == "ZINDA TILISMATH"
    assert name_without_company("DISPOVAN 2ML NEW", False) == "DISPOVAN 2ML NEW"
    assert [clean_batch(b) for b in ("CS7781/", "AX1190,", "-A/12.", "/", None)] == ["CS7781", "AX1190", "A/12", None, None]
