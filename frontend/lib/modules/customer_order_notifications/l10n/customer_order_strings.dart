import '../data/special_order_models.dart';
import '../../../l10n/catalog.dart';

/// Telugu / English labels for this module, same pattern as
/// `lib/l10n/app_strings.dart` (`t(te, en)`). Kept in the module so the shared
/// strings file does not change. Build it from `AppScope.of(context).strings.language`.
///
/// NOTE: Telugu wording should be reviewed by a native speaker before release.
class CustomerOrderStrings {
  CustomerOrderStrings(this.language);

  final String language;

  bool get isTelugu => language == 'te';

  String t(String te, String en) => switch (language) {
    'te' => te,
    'en' => en,
    _ => tx(en, language),
  };

  // ---- screens ---------------------------------------------------------
  String get moduleTitle => t('కస్టమర్ ఆర్డర్లు', 'Customer orders');
  String get newOrder => t('కొత్త ఆర్డర్', 'New order');
  String get orderDetails => t('ఆర్డర్ వివరాలు', 'Order details');
  String get noOrdersTitle => t('ఇంకా ఆర్డర్లు లేవు', 'No customer orders yet');
  String get noOrdersBody => t(
    'స్టాక్‌లో లేని మందులను కస్టమర్ అడిగినప్పుడు ఇక్కడ ఆర్డర్ జోడించండి.',
    'When a customer asks for medicines that are out of stock, add an order here.',
  );
  String get noOrdersForFilter => t('ఈ ఫిల్టర్‌కు ఆర్డర్లు లేవు', 'No orders match this filter');
  String get loadError => t('ఆర్డర్లు లోడ్ కాలేదు', 'Could not load orders');
  String get retry => t('మళ్లీ ప్రయత్నించండి', 'Retry');
  String get all => t('అన్నీ', 'All');

  // ---- create form -----------------------------------------------------
  String get customer => t('కస్టమర్', 'Customer');
  String get chooseCustomer => t('కస్టమర్‌ను ఎంచుకోండి', 'Choose customer');
  String get searchCustomer => t('పేరు లేదా ఫోన్ వెతకండి', 'Search name or phone');
  String get customerName => t('కస్టమర్ పేరు', 'Customer name');
  String get existingCustomer => t('సేవ్ చేసిన కస్టమర్', 'Saved customer');
  String get newCustomerHint =>
      t('కొత్త కస్టమర్ – ఆర్డర్‌తో పాటు సేవ్ అవుతారు', 'New customer – saved with this order');
  String get mobileOptional => t('మొబైల్ నంబర్ (ఐచ్ఛికం)', 'Mobile number (optional)');
  String get invalidMobile => t('సరైన 10 అంకెల మొబైల్ ఇవ్వండి', 'Enter a valid 10-digit mobile');
  String get whatsappConsentLabel =>
      t('వాట్సాప్ మెసేజ్‌లకు కస్టమర్ అంగీకరించారు', 'Customer agreed to WhatsApp messages');
  String get noWhatsappConsent => t('వాట్సాప్ అనుమతి లేదు', 'No WhatsApp consent');
  String get medicines => t('మందులు', 'Medicines');
  String get medicineName => t('మందు పేరు', 'Medicine name');
  String get quantity => t('పరిమాణం', 'Quantity');
  String get unit => t('యూనిట్', 'Unit');
  String get addMedicine => t('మందు జోడించండి', 'Add medicine');
  String get removeMedicine => t('తీసివేయండి', 'Remove');
  String get poRef => t('సరఫరాదారు PO నంబర్ (ఐచ్ఛికం)', 'Supplier PO number (optional)');
  String get note => t('కస్టమర్‌కు గమనిక (ఐచ్ఛికం)', 'Note for customer (optional)');
  String get saveOrder => t('ఆర్డర్ సేవ్ చేయండి', 'Save order');
  String get requiredField => t('అవసరం', 'Required');
  String get invalidQuantity => t('1 నుండి 10000 మధ్య ఇవ్వండి', 'Enter 1 to 10000');
  String get addAtLeastOneMedicine => t('కనీసం ఒక మందు జోడించండి', 'Add at least one medicine');
  String get orderSaved => t('ఆర్డర్ సేవ్ అయింది', 'Order saved');
  String get fromCatalogue => t('క్యాటలాగ్ నుండి', 'From catalogue');

  // ---- detail ----------------------------------------------------------
  String get notifyCustomer => t('కస్టమర్‌కు తెలియజేయండి', 'Notify customer');
  String get messageHistory => t('పంపిన మెసేజ్‌లు', 'Messages sent');
  String get noMessagesYet => t('ఇంకా మెసేజ్‌లు పంపలేదు', 'No messages sent yet');
  String get markCollected => t('కస్టమర్ తీసుకెళ్లారు', 'Mark collected');
  String get cancelOrder => t('ఆర్డర్ రద్దు', 'Cancel order');
  String get cancelOrderConfirm => t('ఈ ఆర్డర్‌ను రద్దు చేయాలా?', 'Cancel this order?');
  String get keepOrder => t('వద్దు', 'Keep order');
  String get closedOrderBanner => t(
    'ఈ ఆర్డర్ ముగిసింది. మార్పులు లేదా మెసేజ్‌లు సాధ్యం కాదు.',
    'This order is closed. It can no longer be changed or messaged.',
  );
  String get updateMedicine => t('మందు అప్‌డేట్', 'Update medicine');
  String get editStatus => t('స్థితి మార్చండి', 'Edit status');
  String get statusOrderedHint => t('సరఫరాదారు నుండి రావలసి ఉంది.', 'Waiting for it to arrive from the supplier.');
  String get statusDelayedHint =>
      t('కస్టమర్‌కు ఇంకా ఎంత సమయం పడుతుందో తెలపండి.', 'Tell the customer how much longer it will take.');
  String get statusCancelledHint => t(
    'కస్టమర్‌కు ఈ మందు అక్కర్లేదు. మెసేజ్‌లలో చేర్చము. పొరపాటైతే మళ్లీ మార్చవచ్చు.',
    'The customer no longer wants this medicine. It is left out of messages. You can change it back if this was a mistake.',
  );
  String get cancelledNotNeeded => t('రద్దు · కస్టమర్‌కు అక్కర్లేదు', 'Cancelled · customer no longer needs it');
  String get statusArrivedHint => t('మందు షాప్‌కు వచ్చింది.', 'The medicine is at the pharmacy.');
  String get delayedBy => t('ఎన్ని రోజులు ఆలస్యం', 'Delayed by (days)');
  String get delayedByHint => t(
    'ప్రస్తుత అంచనా తేదీకి కలుపుతాము. ఖాళీగా ఉంచితే తేదీ మారదు.',
    'Added to the current expected date. Leave empty to keep the date.',
  );
  String currentlyExpected(String date) => t('ప్రస్తుత అంచనా: $date', 'Currently expected: $date');
  String get noExpectedDateYet => t('ఇంకా అంచనా తేదీ లేదు.', 'No expected date yet.');
  String newExpectedDate(String date) => t('కొత్త అంచనా తేదీ: $date', 'New expected date: $date');
  String invalidDays(int min) => t('$min నుండి 365 మధ్య ఇవ్వండి', 'Enter $min to 365');
  String get verifiedByPharmacist => t('ఫార్మసిస్ట్ తనిఖీ చేశారు', 'Verified by pharmacist');
  String get verifiedByPharmacistHint => t(
    'బ్యాచ్, ఎక్స్‌పైరీ, పరిమాణం చూసిన తర్వాత టిక్ చేయండి. అప్పుడు "తీసుకెళ్లడానికి సిద్ధం" మెసేజ్ పంపవచ్చు.',
    'Tick after checking batch, expiry and quantity. Then "Ready to collect" can be sent.',
  );
  String get verifiedReadyToCollect => t('తనిఖీ చేశాము · తీసుకెళ్లడానికి సిద్ధం', 'Verified · ready to collect');
  String get arrivedBeingChecked => t('వచ్చింది · తనిఖీ చేయాలి', 'Arrived · waiting for pharmacist check');
  String get delayedNoNewDate => t('ఆలస్యం · కొత్త తేదీ ఇంకా లేదు', 'Delayed · no new date yet');
  String get givenToCustomer => t('కస్టమర్‌కు ఇచ్చేశాము', 'Given to the customer');
  String get handOverReady => t('సిద్ధమైన మందులు ఇవ్వండి', 'Hand over ready medicines');
  String get handOverTitle => t('సిద్ధమైన మందులు మాత్రమే ఇవ్వాలా?', 'Hand over only the ready medicines?');
  String get handOverNow => t('ఇప్పుడు ఇస్తున్నవి', 'Giving now');
  String get stillToCome => t('ఇంకా రావాల్సినవి – ఆర్డర్ తెరిచే ఉంటుంది', 'Still to come – the order stays open');
  String handOverCount(int n) => t('$n మందు(లు) ఇవ్వండి', n == 1 ? 'Hand over 1 medicine' : 'Hand over $n medicines');
  String partlyCollected(int given, int total) => t(
    '$total లో $given మందులు ఇచ్చేశాము. మిగతావి వచ్చాక ఇవ్వండి.',
    '$given of $total medicines given. The rest will be handed over when they arrive.',
  );
  String delayedNowExpected(String eta) => t('ఆలస్యం · $eta', 'Delayed · $eta');
  String reasonLabel(String reason) => t('కారణం: $reason', 'Reason: $reason');
  String get etaDays => t('ఎన్ని రోజుల్లో వస్తుంది', 'Arrives in (days)');
  String get etaHint => t('ఖాళీగా ఉంచితే తేదీ ఖరారు కాలేదు', 'Leave empty if not confirmed');
  String get delayNote => t('ఆలస్యానికి కారణం (ఐచ్ఛికం)', 'Reason for delay (optional)');
  String get save => t('సేవ్', 'Save');
  String get cancel => t('రద్దు', 'Cancel');
  String get etaNotSet => t('ETA ఇంకా లేదు', 'No ETA yet');
  String etaInDays(int days) =>
      days == 0 ? t('ఈ రోజు', 'Today') : t('$days రోజుల్లో', days == 1 ? 'In 1 day' : 'In $days days');
  String expectedOn(String date) => t('$date లోపు', 'By $date');
  String poLabel(String po) => 'PO: $po';
  String itemCount(int count) => t('$count మందులు', count == 1 ? '1 medicine' : '$count medicines');

  // ---- send sheet ------------------------------------------------------
  String get messageLanguage => t('మెసేజ్ భాష', 'Message language');
  String get editBeforeSending => t('పంపే ముందు మార్చవచ్చు', 'You can edit the message before sending');
  String get openWhatsapp => t('వాట్సాప్‌లో తెరవండి', 'Open WhatsApp');
  String get messageEmpty => t('మెసేజ్ ఖాళీగా ఉంది', 'Message is empty');
  String get messageRecorded => t('మెసేజ్ నమోదు అయింది', 'Message recorded');
  String get notRecorded => t('పంపలేదు, ఏమీ నమోదు కాలేదు', 'Not sent, nothing recorded');
  String get whatsappFailed => t('వాట్సాప్ తెరవలేకపోయాము', 'Could not open WhatsApp');
  String get invalidPhone => t('కస్టమర్ ఫోన్ నంబర్ సరైనది కాదు', 'Customer phone number is invalid');
  String get couldNotSave => t('సేవ్ కాలేదు. మళ్లీ ప్రయత్నించండి.', 'Could not save. Please try again.');
  String get resetText => t('అసలు మెసేజ్', 'Reset text');
  String recipient(String phone) => t('గ్రహీత: $phone', 'To: $phone');

  // ---- labels for backend values --------------------------------------
  String kindLabel(MessageKind kind) => switch (kind) {
    MessageKind.orderPlaced => t('ఆర్డర్ చేశాము', 'Order placed'),
    MessageKind.etaUpdate => t('ETA అప్‌డేట్', 'ETA update'),
    MessageKind.readyToCollect => t('తీసుకెళ్లడానికి సిద్ధం', 'Ready to collect'),
  };

  String kindHint(MessageKind kind) => switch (kind) {
    MessageKind.orderPlaced => t('మందులు, పరిమాణాలు, గమనిక', 'Medicines, quantities and your note'),
    MessageKind.etaUpdate => t('ప్రతి మందు ఎన్ని రోజుల్లో వస్తుంది', 'How many days each medicine will take'),
    MessageKind.readyToCollect => t('వచ్చిన మందులు + ఆలస్యమైనవి', 'Arrived medicines + any delays'),
  };

  String orderStatusLabel(String status) => switch (status) {
    'ordered' => t('ఆర్డర్ చేశాము', 'Ordered'),
    'eta_shared' => t('ETA పంపాము', 'ETA shared'),
    'ready' => t('సిద్ధం', 'Ready'),
    'collected' => t('తీసుకెళ్లారు', 'Collected'),
    'cancelled' => t('రద్దు', 'Cancelled'),
    _ => status,
  };

  String itemStatusLabel(String status) => switch (status) {
    'ordered' => t('ఆర్డర్ చేశాము', 'Ordered'),
    'arrived' => t('వచ్చింది', 'Arrived'),
    'verified' => t('తనిఖీ చేశాము', 'Verified'),
    'delayed' => t('ఆలస్యం', 'Delayed'),
    'collected' => t('ఇచ్చేశాము', 'Collected'),
    'cancelled' => t('రద్దు', 'Cancelled'),
    _ => status,
  };

  String blockedReason(String code) => switch (code) {
    'ORDER_CLOSED' => closedOrderBanner,
    'REMINDER_OPTED_OUT' => t(
      'కస్టమర్ వాట్సాప్ మెసేజ్‌లకు అనుమతి ఇవ్వలేదు. కస్టమర్ ప్రొఫైల్‌లో అనుమతి మార్చండి.',
      'Customer has not agreed to WhatsApp messages. Change consent on the customer profile.',
    ),
    'REMINDER_INVALID_PHONE' => t(
      'కస్టమర్ ఫోన్ నంబర్ సరైనది కాదు. కస్టమర్ ప్రొఫైల్‌లో సరిచేయండి.',
      'Customer phone number is invalid. Fix it on the customer profile.',
    ),
    'NO_ETA_SET' => t(
      'ముందుగా ఒక మందుకు ETA ఇవ్వండి లేదా "ఆలస్యం"గా గుర్తించండి.',
      'Set an ETA or mark a medicine as Delayed first.',
    ),
    'ITEM_NOT_VERIFIED' => t('తనిఖీ చేసిన మందులు మాత్రమే ఇవ్వగలము.', 'Only verified medicines can be handed over.'),
    'ITEM_COLLECTED' => t('ఈ మందు ఇప్పటికే కస్టమర్‌కు ఇచ్చేశాము.', 'This medicine was already given to the customer.'),
    'NO_VERIFIED_ITEMS' => t(
      'ముందుగా కనీసం ఒక మందును "తనిఖీ చేశాము"గా గుర్తించండి.',
      'Mark at least one medicine as Verified first.',
    ),
    _ => code,
  };

  String get enableWhatsappConsent =>
      t('వాట్సాప్ అనుమతి ఇవ్వండి', 'Enable WhatsApp consent');

  String get whatsappConsentEnabled => t(
    'వాట్సాప్ మెసేజ్‌లకు అనుమతి ఇచ్చారు.',
    'WhatsApp consent enabled for this customer.',
  );
}
