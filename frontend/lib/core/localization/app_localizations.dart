import 'package:flutter/material.dart';

import '../../l10n/catalog.dart';
import 'language_controller.dart';

/// Centralized localization dictionary for English and Telugu.
/// Conforms to PART 5 glossary and specifications.
class AppStrings {
  final Locale locale;
  AppStrings(this.locale);

  static AppStrings of(BuildContext context) {
    return AppStrings(LanguageController().locale);
  }

  bool get isTe => locale.languageCode == 'te';

  /// Telugu and English are written here; other languages use the catalog.
  String _t(String te, String en) => switch (locale.languageCode) {
    'te' => te,
    'en' => en,
    _ => tx(en, locale.languageCode),
  };

  // NAVIGATION & SHELL
  String get appTitle => _t('మెడికల్ స్టోర్', 'Pharmacy Store');
  String get navHome => _t('హోమ్', 'Home');
  String get navMyShop => _t('నా దుకాణం', 'My Shop');
  String get navMedicines => _t('మందులు', 'Medicines');
  String get navPurchasing => _t('కొనుగోళ్లు', 'Purchasing');
  String get navSales => _t('అమ్మకాలు', 'Sales');
  String get navTransactions => _t('లావాదేవీలు', 'Transactions');
  String get navScan => _t('కెమెరా', 'Scan');
  String get navMore => _t('మరిన్ని', 'More');
  String get navSettings => _t('సెట్టింగ్‌లు', 'Settings');
  String get settingsAndPreferences => _t('సెట్టింగ్‌లు & ప్రాధాన్యతలు', 'Settings & Preferences');
  String get language => _t('భాష', 'Language');

  // SCAN WORKFLOW
  String get whatWouldYouLikeToScan => _t('మీరు ఏమి స్కాన్ చేయాలనుకుంటున్నారు?', 'What would you like to scan?');
  String get chooseDocumentType => _t('కెమెరాను తెరవడానికి ముందు పత్రం రకాన్ని ఎంచుకోండి.', 'Choose the document type before opening the camera.');
  String get purchaseInvoice =>
      _t('కొనుగోలు ఇన్వాయిస్', 'Purchase Invoice');
  String get addReceivedStockFromSupplier => _t('అందుకున్న స్టాక్‌ను చేర్చడానికి సప్లయర్ ఇన్వాయిస్‌ను స్కాన్ చేయండి.', 'Scan a supplier invoice to add received stock.');
  String get salesReport => _t('అమ్మకాల నివేదిక', 'Sales Report');
  String get recordSoldMedicines => _t('అమ్మిన మందులను నమోదు చేయడానికి అమ్మకాల నివేదికను స్కాన్ చేయండి.', 'Scan a sales report to record sold medicines.');
  String get manualTransaction =>
      _t('మాన్యువల్ లావాదేవీ', 'Manual Transaction');
  String get manualTransactionSubtitle => _t('మందులను వెతికి పరిమాణాలను మాన్యువల్‌గా నమోదు చేయండి.', 'Search medicines and enter quantities manually.');
  String get stockIn => _t('స్టాక్ ఇన్', 'Stock In');
  String get stockOut => _t('స్టాక్ అవుట్', 'Stock Out');
  String get inwardBills => _t('ఇన్వర్డ్ బిల్లులు', 'Inward Bills');
  String get scanInvoiceOrSalesReport => _t('కొనుగోలు ఇన్వాయిస్ లేదా అమ్మకాల నివేదికను స్కాన్ చేయండి.', 'Scan a purchase invoice or sales report.');

  // COMMONS
  String get search => _t('వెతకండి…', 'Search…');
  String get filter => _t('ఫిల్టర్', 'Filter');
  String get all => _t('అన్నీ', 'All');
  String get active => _t('యాక్టివ్', 'Active');
  String get inactive => _t('ఇన్‌యాక్టివ్', 'Inactive');
  String get save => _t('సేవ్ చేయండి', 'Save');
  String get cancel => _t('వెనక్కి', 'Cancel');
  String get confirm => _t('నిర్ధారించండి', 'Confirm');
  String get retry => _t('మళ్లీ ప్రయత్నించండి', 'Retry');
  String get loading => _t('లోడ్ అవుతోంది…', 'Loading…');
  String get empty => _t('డేటా ఏమీ లేదు', 'No records found');
  String get notes => _t('గమనికలు', 'Notes');
  String get date => _t('తేదీ', 'Date');
  String get status => _t('స్థితి', 'Status');
  String get total => _t('మొత్తం', 'Total');
  String get quantity => _t('పరిమాణం', 'Quantity');
  String get rate => _t('రేటు', 'Rate');
  String get unit => _t('యూనిట్', 'Unit');

  // AUTH & SHOP SETUP
  String get login => _t('లాగిన్', 'Login');
  String get logout => _t('లాగ్అవుట్', 'Logout');
  String get usernameOrPhone =>
      _t('యూజర్‌నేమ్ లేదా ఫోన్', 'Username or Phone');
  String get password => _t('పాస్‌వర్డ్', 'Password');
  String get shopSetupTitle => _t('షాప్ సెటప్', 'Shop Setup');
  String get shopName => _t('షాప్ పేరు', 'Shop Name');
  String get ownerName => _t('యజమాని పేరు', 'Owner Name');
  String get phone => _t('ఫోన్ నంబర్', 'Phone Number');
  String get address => _t('చిరునామా', 'Address');
  String get gstNumber => _t('జీఎస్టీ నంబర్', 'GST Number');
  String get drugLicence =>
      _t('డ్రగ్ లైసెన్స్ నంబర్', 'Drug Licence Number');
  String get nearExpiryWindow =>
      _t('గడువు ముగింపు విండో (రోజులు)', 'Near-expiry Window (days)');

  // DASHBOARD
  String get needsAttention => _t('శ్రద్ధ అవసరమైనవి', 'Needs Attention');
  String get lowStockCount => _t('తక్కువ నిల్వ', 'Low Stock');
  String get nearExpiryCount => _t('గడువు సమీపిస్తోంది', 'Near Expiry');
  String get openOrdersCount => _t('ఓపెన్ ఆర్డర్లు', 'Open Orders');
  String get pendingReviewsCount =>
      _t('పెండింగ్ సమీక్షలు', 'Pending Reviews');
  String get quickActions => _t('త్వరిత చర్యలు', 'Quick Actions');
  String get newPoAction => _t('కొత్త PO', 'New PO');
  String get scanInvoiceAction => _t('ఇన్వాయిస్ స్కాన్', 'Scan Invoice');
  String get scanSalesAction => _t('సేల్స్ స్కాన్', 'Scan Sales');
  String get addMedicineAction => _t('మందు జోడించండి', 'Add Medicine');

  // MODULE 4: SUPPLIERS
  String get suppliers => _t('సరఫరాదారులు', 'Suppliers');
  String get addSupplier => _t('+ సరఫరాదారుని జోడించండి', '+ Add Supplier');
  String get editSupplier => _t('సరఫరాదారు సవరణ', 'Edit Supplier');
  String get supplierDetails => _t('సరఫరాదారు వివరాలు', 'Supplier Details');
  String get contactPerson => _t('సంప్రదింపు వ్యక్తి', 'Contact Person');
  String get email => _t('ఇమెయిల్', 'Email');
  String get paymentTerms => _t('చెల్లింపు నిబంధనలు', 'Payment Terms');
  String get totalOrderValue =>
      _t('మొత్తం ఆర్డర్ విలువ', 'Total Order Value');
  String get openOrders => _t('ఓపెన్ ఆర్డర్లు', 'Open Orders');
  String get outstandingUnits =>
      _t('మిగిలిన యూనిట్లు', 'Outstanding Units');
  String get callSupplier => _t('కాల్ చేయండి', 'Call');
  String get deactivate => _t('నిష్క్రియం చేయండి', 'Deactivate');
  String get reactivate => _t('పునరుద్ధరించండి', 'Reactivate');
  String get noSuppliersYet =>
      _t('సరఫరాదారులు ఎవరూ లేరు', 'No suppliers yet');

  // MODULE 4: PURCHASE ORDERS
  String get purchaseOrders => _t('కొనుగోలు ఆర్డర్లు', 'Purchase Orders');
  String get newPurchaseOrder =>
      _t('+ కొత్త కొనుగోలు ఆర్డర్', '+ New Purchase Order');
  String get orderNumber => _t('ఆర్డర్ నంబర్', 'Order Number');
  String get awaitingDelivery =>
      _t('డెలివరీ కోసం వేచి ఉంది', 'Awaiting delivery');
  String get selectSupplier =>
      _t('సరఫరాదారుని ఎంచుకోండి', 'Select Supplier');
  String get addLineItem => _t('+ మందు జోడించండి', '+ Add Medicine');
  String get saveAsDraft => _t('డ్రాఫ్ట్‌గా సేవ్ చేయండి', 'Save as Draft');
  String get sendOrder => _t('ఆర్డర్ పంపండి', 'Send Order');
  String get cancelOrder => _t('ఆర్డర్ రద్దు చేయండి', 'Cancel Order');
  String get orderedQty => _t('ఆర్డర్ చేసినది', 'Ordered');
  String get receivedQty => _t('అందింది', 'Received');
  String get remainingQty => _t('మిగిలినది', 'Remaining');
  String get estimatedTotalLabel => _t('అంచనా మొత్తం (సర్వర్ లెక్కిస్తుంది)', 'Estimated total (calculated by server)');
  String get lineTotal => _t('లైన్ మొత్తం', 'Line Total');
  String get recordGoodsReceipt =>
      _t('సరుకు రసీదు నమోదు', 'Record Goods Receipt');
  String get receiptHistory => _t('రసీదుల చరిత్ర', 'Receipt History');

  // MODULE 4: GOODS RECEIPT FLOW
  String get goodsReceiptTitle => _t('సరుకు రసీదు', 'Goods Receipt');
  String get stepCount => _t('1. లెక్కింపు', '1. Count');
  String get stepReview => _t('2. సమీక్ష', '2. Review');
  String get stepResult => _t('3. ఫలితం', '3. Result');
  String get receivedNow => _t('ఇప్పుడు అందింది', 'Received Now');
  String get damagedShort => _t('దెబ్బతిన్నవి / కొరత', 'Damaged / Short');
  String get damageReason => _t('కారణం (ఐచ్ఛికం)', 'Reason (optional)');
  String get acceptedQuantity =>
      _t('స్వీకరించిన పరిమాణం', 'Accepted Quantity');
  String get stockIncreaseNotice => _t('మీరు నిర్ధారించిన తర్వాత మాత్రమే నిల్వ పెరుగుతుంది.', 'Stock will increase only after you confirm.');
  String get confirmReceiptAction =>
      _t('రసీదు నిర్ధారించండి', 'Confirm Receipt');
  String get receiptSuccess =>
      _t('రసీదు విజయవంతంగా నమోదైంది', 'Goods Receipt Recorded');
  String get inventoryPosting =>
      _t('ఇన్వెంటరీ పోస్టింగ్', 'Inventory Posting');

  // STATUS LABELS
  String get statusDraft => _t('డ్రాఫ్ట్', 'Draft');
  String get statusSent => _t('పంపబడింది', 'Sent');
  String get statusPartiallyReceived =>
      _t('పాక్షికంగా అందింది', 'Partially Received');
  String get statusReceived => _t('అందింది', 'Received');
  String get statusCancelled => _t('రద్దయింది', 'Cancelled');
  String get statusPosted => _t('పోస్ట్ అయింది', 'Posted');
  String get statusPending => _t('పెండింగ్', 'Pending');
  String get statusFailed => _t('విఫలమైంది', 'Failed');

  // MEDICINES & STOCK
  String get medicineCatalogue => _t('మందుల కేటలాగ్', 'Medicine Catalogue');
  String get currentStock => _t('ప్రస్తుత నిల్వ', 'Current Stock');
  String get unitConversion => _t('యూనిట్ మార్పిడి', 'Unit Conversion');
  String get strip => _t('స్ట్రిప్', 'Strip');
  String get tablet => _t('టాబ్లెట్', 'Tablet');

  // STOCK ADJUSTMENT & RECONCILIATION
  String get physicalCount => _t('భౌతిక లెక్కింపు', 'Physical Count');
  String get recordedStock => _t('రికార్డు నిల్వ', 'Recorded Stock');
  String get discrepancy => _t('తేడా', 'Discrepancy');
  String get resultingStock => _t('తుది నిల్వ', 'Resulting Stock');
  String get reasonForDiscrepancy =>
      _t('తేడాకు కారణం', 'Reason for Discrepancy');
  String get adjustStock => _t('స్టాక్ సరిచేయండి', 'Adjust Stock');
  String get expiryAlerts => _t('గడువు హెచ్చరికలు', 'Expiry Alerts');

  // CUSTOMERS & UDHAAR
  String get outstandingBalance =>
      _t('బకాయి మొత్తం', 'Outstanding Balance');
  String get recordPayment => _t('చెల్లింపు నమోదు', 'Record Payment');
  String get paymentMethod => _t('చెల్లింపు విధానం', 'Payment Method');
  String get amountReceived => _t('స్వీకరించిన మొత్తం', 'Amount Received');

  // MORE TAB
  String get stockLedger => _t('స్టాక్ లెడ్జర్', 'Stock Ledger');
  String get reconciliation =>
      _t('స్టాక్ సరిపోల్చడం', 'Stock Reconciliation');
  String get customers => _t('కస్టమర్లు', 'Customers');
  String get udhaarCredit =>
      _t('ఉద్దెర & చెల్లింపులు', 'Udhaar & Payments');
  String get reports => _t('నివేదికలు', 'Reports');
  String get notifications => _t('నోటిఫికేషన్లు', 'Notifications');
  String get languageSettings => _t('భాష (Language)', 'Language Settings');
  String get settings => _t('సెట్టింగ్‌లు', 'Settings');

  // PROCUREMENT & ORDER TRACKING
  String get reviewOrder => _t('ఆర్డర్ సమీక్షించండి', 'Review Order');
  String get orderTrackingTimeline =>
      _t('ఆర్డర్ ట్రాకింగ్ టైమ్‌లైన్', 'Order Tracking Timeline');
  String get expectedDeliveryDate =>
      _t('ఆశించిన డెలివరీ తేదీ', 'Expected Delivery Date');
  String get purchaseHistory => _t('కొనుగోలు చరిత్ర', 'Purchase History');
  String get draftCreatedMilestone =>
      _t('డ్రాఫ్ట్ సృష్టించబడింది', 'Draft Created');
  String get orderReviewedMilestone =>
      _t('ఆర్డర్ సమీక్షించబడింది', 'Order Reviewed');
  String get orderConfirmedMilestone =>
      _t('ఆర్డర్ నిర్ధారించబడింది', 'Order Confirmed');
  String get orderPlacedMilestone =>
      _t('సరఫరాదారుకు పంపబడింది', 'Order Placed with Supplier');
  String get deliveryInProgressMilestone =>
      _t('డెలివరీ మార్గంలో ఉంది', 'Delivery in Progress');
  String get partialDeliveryMilestone =>
      _t('పాక్షిక డెలివరీ అందింది', 'Partially Received');
  String get deliveryCompletedMilestone =>
      _t('డెలివరీ పూర్తయింది', 'Delivery Completed');
  String get orderClosedMilestone => _t('ఆర్డర్ ముగిసింది', 'Order Closed');
  String get viewTimeline =>
      _t('టైమ్‌లైన్ చూడండి', 'View Tracking Timeline');
  String get sortBy => _t('క్రమబద్ధీకరించండి', 'Sort by');
  String get clearFilters => _t('ఫిల్టర్లు తొలగించు', 'Clear Filters');
  String get receiptSummary => _t('రసీదు సారాంశం', 'Receipt Summary');
  String get receiptRecordedSuccess => _t('వస్తువుల రసీదు విజయవంతంగా నమోదు చేయబడింది', 'Goods Receipt Recorded Successfully');

  // MEMBER 2: MEDICINE CATALOGUE & PACK UNITS
  String get medicineDetails => _t('మందు వివరాలు', 'Medicine Details');
  String get genericNameLabel => _t('జెనెరిక్ పేరు', 'Generic Name');
  String get brandNameLabel => _t('బ్రాండ్ పేరు', 'Brand Name');
  String get categoryLabel => _t('వర్గం', 'Category');
  String get manufacturerLabel => _t('తయారీదారు', 'Manufacturer');
  String get packUnitLabel => _t('ప్యాక్ యూనిట్', 'Pack Unit');
  String get saleUnitLabel => _t('అమ్మకపు యూనిట్', 'Sale Unit');
  String get unitsPerPackLabel =>
      _t('ప్యాక్‌కు యూనిట్లు', 'Units per Pack');
  String get conversionFactorLabel =>
      _t('మార్పిడి కారకం', 'Conversion Factor');
  String get conversionRuleLabel => _t('మార్పిడి నియమం', 'Conversion Rule');
  String get deactivateMedicine =>
      _t('మందును నిష్క్రియం చేయండి', 'Deactivate Medicine');
  String get reactivateMedicine =>
      _t('మందును పునరుద్ధరించండి', 'Reactivate Medicine');
  String get confirmDeactivation =>
      _t('నిష్క్రియం చేయడాన్ని నిర్ధారించండి', 'Confirm Deactivation');
  String get duplicateWarning =>
      _t('డూప్లికేట్ రికార్డ్ హెచ్చరిక', 'Possible Duplicate Medicine');
  String get lowStockThresholdLabel =>
      _t('తక్కువ నిల్వ పరిమితి', 'Low Stock Threshold');
  String get dosageFormLabel => _t('మోతాదు రూపం', 'Dosage Form');
  String get productIdLabel => _t('ప్రొడక్ట్ ID', 'Product ID');
  String get interactiveConverter =>
      _t('ఇంటరాక్టివ్ యూనిట్ కన్వర్టర్', 'Interactive Unit Converter');

  // MEMBER 7: OUTWARD SALES REPORT SCANNING & VERIFICATION
  String get salesReportScanning =>
      _t('అమ్మకాల నివేదిక స్కానింగ్', 'Sales Report Scanning');
  String get scanOrUploadReport =>
      _t('నివేదిక స్కాన్ లేదా అప్‌లోడ్ చేయండి', 'Scan or Upload Report');
  String get reportReferenceLabel =>
      _t('నివేదిక రిఫరెన్స్', 'Report Reference');
  String get reportDateLabel => _t('నివేదిక తేదీ', 'Report Date');
  String get framingInstructions =>
      _t('ఫ్రేమింగ్ & నాణ్యత సూచనలు', 'Framing & Quality Guidelines');
  String get captureCamera => _t('కెమెరాతో తీయండి', 'Capture with Camera');
  String get uploadImageFile =>
      _t('చిత్రాన్ని అప్‌లోడ్ చేయండి', 'Upload Image');
  String get uploadPdfFile =>
      _t('PDFని అప్‌లోడ్ చేయండి', 'Upload PDF Document');
  String get replaceRetake =>
      _t('మళ్లీ తీయండి / మార్చండి', 'Retake / Replace');
  String get removeFile => _t('ఫైల్ తీసివేయండి', 'Remove File');
  String get reviewExtractedLines =>
      _t('సేకరించిన లైన్లను సమీక్షించండి', 'Review Extracted Lines');
  String get resolveUnmatched =>
      _t('సరిపోలని మందులను పరిష్కరించండి', 'Resolve Unmatched Items');
  String get confidenceHigh => _t('అధిక విశ్వాసం', 'High Confidence');
  String get confidenceMedium =>
      _t('మధ్యస్థ విశ్వాసం', 'Medium Confidence');
  String get confidenceLow => _t('తక్కువ విశ్వాసం', 'Low Confidence');
  String get confirmAndPost =>
      _t('నిర్ధారించి పోస్ట్ చేయండి', 'Confirm and Post');
  String get confirmDeductionsTitle =>
      _t('స్టాక్ తగ్గింపులను నిర్ధారించాలా?', 'Confirm Stock Deductions?');
  String get confirmDeductionsMessage => _t('ఇది ఇన్వెంటరీ లెడ్జర్ నుండి స్టాక్ తగ్గింపులను నమోదు చేస్తుంది. ఈ చర్య శాశ్వతమైనది.', 'This will permanently record stock deductions in the inventory ledger under your authorization.');
  String get deductionsPostedSuccess => _t('స్టాక్ తగ్గింపులు విజయవంతంగా పోస్ట్ చేయబడ్డాయి', 'Stock Deductions Posted Successfully');
  String get salesReportHistory =>
      _t('అమ్మకాల నివేదికల చరిత్ర', 'Sales Report History');
  String get salesReportDetail =>
      _t('అమ్మకాల నివేదిక వివరాలు', 'Sales Report Detail');
  String get proposedStockDeductions =>
      _t('ప్రతిపాదిత స్టాక్ తగ్గింపులు', 'Proposed Stock Deductions');
  String get fefoBatchAllocation =>
      _t('FEFO బ్యాచ్ కేటాయింపు', 'FEFO Batch Allocation');
  String get unresolvedLinesAlert =>
      _t('పరిష్కరించని లైన్లు మిగిలి ఉన్నాయి', 'Unresolved lines remain');
  String get duplicateReportWarning =>
      _t('డూప్లికేట్ నివేదిక హెచ్చరిక', 'Possible Duplicate Report');
  String get simulatedFrontendResult =>
      _t('సిమ్యులేటెడ్ ఫ్రంటెండ్ ఫలితం', 'Simulated Frontend Result');
  String get postingInProgress =>
      _t('పోస్టింగ్ జరుగుతోంది...', 'Posting in progress...');
  String get allMatchedLabel => _t('అన్నీ సరిపోలాయి', 'All Lines Matched');
  String get attentionNeededLabel =>
      _t('పరిష్కారం అవసరం', 'Requires Attention');
  String get orders => _t('ఆర్డర్లు', 'Orders');
  String get createDraftPO =>
      _t('డ్రాఫ్ట్ ఆర్డర్ సృష్టించండి', 'Create Draft PO');
  String get salesReports => _t('అమ్మకాల నివేదికలు', 'Sales Reports');
}
