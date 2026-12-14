"""Distributor bill photographed sideways (Padmalaya Agencies, Marg layout).

The text below is what the OCR engine returns for the real photo. Pen ticks
before quantities come through as "r", "<", "C"; "5%" comes through as "58".
"""

from app.modules.purchase_invoice_scanning.llm_extractor import fallback_rule_based_parser

OCR_TEXT = """PADMALAYA AGENCIES SACHO SATRAM MEDICAL JALGAON TAX INVOICE
NEAR R.R. SCHOOL, BESIDE ORCHID HOSPITA JALGAON JALGAON, JALGAON PC:2668
PH:0257 2235916,02572235917,18,19,20 PH:8308979886,9325221499 Inv No :S/50336
Emall : admin@padmalayaagencies.com PAN: ACCPM6488J GST: PAN: Inv Dt : 31/10/2026 (SAT)
GST:27ACCPM6488J1Z2 DL:20 JAL 228221*21 JAL 228223, SMAN:10-NILESH [SUN] Due Dt : 10/11/2026 CR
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
