import 'catalog.dart';
class AppStrings {
  AppStrings(this.language);

  final String language;

  bool get isTelugu => language == 'te';

  String t(String te, String en) => switch (language) {
    'te' => te,
    'en' => en,
    _ => tx(en, language),
  };

  String get customers => t('కస్టమర్లు', 'Customers');
  String get refills => t('రీఫిల్స్', 'Refills');
  String get searchHint => t('పేరు లేదా ఫోన్ వెతకండి', 'Search name or phone');
  String get noCustomersMatchSearch => t(
    'ఈ శోధనకు సరిపోలే కస్టమర్లు లేరు',
    'No customers match this search',
  );
  String get all => t('అందరూ', 'All');
  String get refillDue => t('రీఫిల్ పెండింగ్', 'Refill due');
  String get owes => t('అప్పు', 'Owes');
  String get addCustomer => t('కస్టమర్ జోడించండి', 'Add customer');
  String get quickAdd => t('శీఘ్ర జోడింపు', 'Quick add');
  String get name => t('పేరు', 'Name');
  String get addressAsGaru => t('"గారు" అని పిలవండి', 'Address as "garu"');
  String get mobileNumber => t('మొబైల్ నంబర్', 'Mobile number');
  String get sameOnWhatsapp =>
      t('అదే నంబర్ వాట్సాప్‌లో', 'Same number on WhatsApp');
  String get reminderLanguage => t('రిమైండర్ భాష', 'Reminder language');
  String get telugu => 'తెలుగు';
  String get english => 'English';
  String get teluguLabel => t('\u0C24\u0C46\u0C32\u0C41\u0C17\u0C41', 'Telugu');
  String get selectMedicine => t('\u0C2E\u0C02\u0C26\u0C41\u0C28\u0C41 \u0C0E\u0C02\u0C1A\u0C41\u0C15\u0C4B\u0C02\u0C21\u0C3F', 'Select medicine');
  String get today => t('\u0C08\u0C30\u0C4B\u0C1C\u0C41', 'Today');
  String get inThreeDays => t('3 \u0C30\u0C4B\u0C1C\u0C41\u0C32\u0C4D\u0C32\u0C4B', 'In 3 days');
  String get inThirtyDays => t('30 \u0C30\u0C4B\u0C1C\u0C41\u0C32\u0C4D\u0C32\u0C4B', 'In 30 days');
  String get customerSavedAddRefill => t(
    '\u0C15\u0C38\u0C4D\u0C1F\u0C2E\u0C30\u0C4D \u0C38\u0C47\u0C35\u0C4D \u0C05\u0C2F\u0C4D\u0C2F\u0C3E\u0C30\u0C41. + Add refill \u0C24\u0C4B \u0C2E\u0C30\u0C3F\u0C28\u0C4D\u0C28\u0C3F \u0C12\u0C37\u0C27\u0C3E\u0C32\u0C28\u0C41 \u0C1C\u0C4B\u0C21\u0C3F\u0C02\u0C1A\u0C02\u0C21\u0C3F.',
    'Customer saved. Add more medicines with + Add refill',
  );
  String get noRefillsYet => t('\u0C07\u0C02\u0C15\u0C3E \u0C30\u0C40\u0C2B\u0C3F\u0C32\u0C4D\u0C32\u0C41 \u0C32\u0C47\u0C35\u0C41.', 'No refills yet.');
  String get messageReadyToSend => t('\u0C2A\u0C02\u0C2A\u0C21\u0C3E\u0C28\u0C3F\u0C15\u0C3F \u0C38\u0C3F\u0C26\u0C4D\u0C27\u0C02\u0C17\u0C3E \u0C09\u0C28\u0C4D\u0C28 \u0C38\u0C02\u0C26\u0C47\u0C36\u0C02', 'Message ready to send');
  String get invalidPhoneReason => t('\u0C2B\u0C4B\u0C28\u0C4D \u0C28\u0C02\u0C2C\u0C30\u0C4D\u0C28\u0C3F \u0C38\u0C30\u0C3F\u0C26\u0C3F\u0C26\u0C4D\u0C26\u0C02\u0C21\u0C3F', 'Invalid phone number');
  String dueTodayCount(int count) => t('\u0C08\u0C30\u0C4B\u0C1C\u0C41 \u0C30\u0C40\u0C2B\u0C3F\u0C32\u0C4D\u0C32\u0C41 $count', 'Refills due today $count');
  String get todayTitle => t('Today · \u0C08 \u0C30\u0C4B\u0C1C\u0C41', 'Today');
  String remindersReadyToSend(int count) => t('\u0C2A\u0C02\u0C2A\u0C21\u0C3E\u0C28\u0C3F\u0C15\u0C3F \u0C38\u0C3F\u0C26\u0C4D\u0C27\u0C02\u0C17\u0C3E \u0C09\u0C28\u0C4D\u0C28 \u0C30\u0C3F\u0C2E\u0C48\u0C02\u0C21\u0C30\u0C4D\u0C32\u0C41: $count', 'Reminders ready to send: $count');
  String get validWhatsAppCustomers => t('\u0C38\u0C30\u0C3F\u0C2F\u0C48\u0C28 WhatsApp \u0C28\u0C02\u0C2C\u0C30\u0C4D \u0C09\u0C28\u0C4D\u0C28 \u0C15\u0C38\u0C4D\u0C1F\u0C2E\u0C30\u0C4D\u0C32\u0C41', 'Customers with a valid WhatsApp number');
  String get tapToSeeDue => t('\u0C30\u0C3F\u0C2E\u0C48\u0C02\u0C21\u0C30\u0C4D \u0C15\u0C3E\u0C35\u0C3E\u0C32\u0C4D\u0C38\u0C3F\u0C28\u0C35\u0C3E\u0C33\u0C4D\u0C33\u0C28\u0C3F \u0C1A\u0C42\u0C21\u0C1F\u0C3E\u0C28\u0C3F\u0C15\u0C3F \u0C24\u0C3E\u0C15\u0C02\u0C21\u0C3F', 'Tap to see who needs a reminder');
  String get invalidNumberReason => t('\u0C1A\u0C46\u0C32\u0C4D\u0C32\u0C28\u0C3F \u0C2B\u0C4B\u0C28\u0C4D \u0C28\u0C02\u0C2C\u0C30\u0C4D', 'Invalid phone number');
  String get optedOutReason => t('\u0C12\u0C2A\u0C4D\u0C1F\u0C4D \u0C05\u0C2D\u0C3E\u0C35\u0C41', 'Opted out');
  String get nameRequired => t('\u0C2A\u0C47\u0C30\u0C41 \u0C28\u0C3F\u0C02\u0C2A\u0C02\u0C21\u0C3F', 'Enter a name');
  String get enterWhatsAppNumber => t(
    '\u0C15\u0C38\u0C4D\u0C1F\u0C2E\u0C30\u0C4D WhatsApp \u0C35\u0C3E\u0C21\u0C47 10 \u0C05\u0C02\u0C15\u0C46\u0C32 \u0C28\u0C02\u0C2C\u0C30\u0C4D \u0C28\u0C3F\u0C02\u0C2A\u0C02\u0C21\u0C3F',
    'Enter the 10-digit number the customer uses on WhatsApp',
  );
  String get phoneLooksValid => t('\u0C28\u0C02\u0C2C\u0C30\u0C4D \u0C38\u0C30\u0C3F\u0C17\u0C4D\u0C17\u0C3E \u0C09\u0C02\u0C26\u0C3F', 'Number looks valid');
  String get invalidIndianPhone => t(
    '6, 7, 8 \u0C32\u0C47\u0C26\u0C3E 9 \u0C24\u0C4B \u0C2E\u0C4A\u0C26\u0C32\u0C2F\u0C4D\u0C2F\u0C47 10 \u0C05\u0C02\u0C15\u0C46\u0C32 \u0C2E\u0C4A\u0C2C\u0C48\u0C32\u0C4D \u0C28\u0C02\u0C2C\u0C30\u0C4D \u0C28\u0C3F\u0C02\u0C2A\u0C02\u0C21\u0C3F',
    'Enter a valid 10-digit Indian mobile number (starts with 6, 7, 8 or 9)',
  );
  String get customerAgreesToWhatsApp => t(
    '\u0C35\u0C3E\u0C1F\u0C4D\u0C38\u0C3E\u0C2A\u0C4D \u0C30\u0C3F\u0C2E\u0C48\u0C02\u0C21\u0C30\u0C4D\u0C32\u0C15\u0C41 \u0C15\u0C38\u0C4D\u0C1F\u0C2E\u0C30\u0C4D \u0C05\u0C02\u0C17\u0C40\u0C15\u0C30\u0C3F\u0C02\u0C1A\u0C3E\u0C30\u0C41',
    'Customer agrees to WhatsApp reminders',
  );
  String get phoneEditHelp => t(
    '\u0C15\u0C38\u0C4D\u0C1F\u0C2E\u0C30\u0C4D \u0C2B\u0C4B\u0C28\u0C4D \u0C28\u0C02\u0C2C\u0C30\u0C4D\u0C28\u0C3F \u0C38\u0C30\u0C3F\u0C26\u0C3F\u0C26\u0C4D\u0C26\u0C21\u0C3E\u0C28\u0C3F\u0C15\u0C3F \u0C0E\u0C21\u0C3F\u0C1F\u0C4D \u0C1A\u0C47\u0C2F\u0C02\u0C21\u0C3F.',
    'Edit this customer to fix the phone number.',
  );
  String get noRefillsDue => t('\u0C2A\u0C46\u0C02\u0C21\u0C3F\u0C02\u0C17\u0C4D\u0C32\u0C4B \u0C30\u0C40\u0C2B\u0C3F\u0C32\u0C4D\u0C32\u0C41 \u0C32\u0C47\u0C35\u0C41.', 'No refills due.');
  String customerOptedOut(String name) => t('$name WhatsApp రిమైండర్‌లను వద్దన్నారు', '$name opted out');
  String get optedOutExplanation => t('ఈ కస్టమర్ WhatsApp రిమైండర్‌లను వద్దన్నారు.', 'This customer asked not to get WhatsApp reminders.');
  String get fixNumber => t('\u0C28\u0C02\u0C2C\u0C30\u0C4D\u0C28\u0C3F \u0C38\u0C30\u0C3F \u0C1A\u0C47\u0C2F\u0C02\u0C21\u0C3F', 'Fix number');
  String get openRefillsDue => t('\u0C38\u0C30\u0C2B\u0C30\u0C3E\u0C32\u0C41 \u0C2A\u0C46\u0C02\u0C21\u0C3F\u0C02\u0C17\u0C4D', 'Open Refills due');
  String get saveChanges => t('\u0C2E\u0C3E\u0C30\u0C4D\u0C2A\u0C41\u0C32\u0C28\u0C41 \u0C38\u0C47\u0C35\u0C4D \u0C1A\u0C47\u0C2F\u0C02\u0C21\u0C3F', 'Save changes');
  String get whatsapp => 'WhatsApp';
  String get close => t('\u0C2E\u0C42\u0C38\u0C3F\u0C35\u0C47\u0C2F\u0C02\u0C21\u0C3F', 'Close');
  String get agreesAgain => t(
    '\u0C2E\u0C33\u0C4D\u0C33\u0C40 \u0C05\u0C02\u0C17\u0C40\u0C15\u0C30\u0C3F\u0C02\u0C1A\u0C3E\u0C30\u0C41',
    'Agrees again',
  );
  String get remove => t('\u0C24\u0C4A\u0C32\u0C17\u0C3F\u0C02\u0C1A\u0C41', 'Remove');
  String get openBookNextRelease => t(
    '\u0C16\u0C3E\u0C24\u0C3E \u0C24\u0C30\u0C4D\u0C35\u0C3E\u0C24\u0C3F \u0C35\u0C3F\u0C21\u0C24\u0C32\u0C32\u0C4B',
    'Open book (next release)',
  );
  String get testOnWhatsApp => t('\u0C35\u0C3E\u0C1F\u0C4D\u0C38\u0C3E\u0C2A\u0C4D\u0C32\u0C4B \u0C2A\u0C30\u0C40\u0C15\u0C4D\u0C37\u0C3F\u0C02\u0C1A\u0C02\u0C21\u0C3F', 'Test on WhatsApp');
  String get whatsappNumber => t('\u0C35\u0C3E\u0C1F\u0C4D\u0C38\u0C3E\u0C2A\u0C4D \u0C28\u0C02\u0C2C\u0C30\u0C4D', 'WhatsApp number');
  String get saving => t('\u0C38\u0C47\u0C35\u0C4D \u0C1A\u0C47\u0C38\u0C4D\u0C24\u0C41\u0C28\u0C4D\u0C28\u0C3E\u0C2E\u0C41...', 'Saving...');
  String get consent =>
      t('వాట్సాప్ రిమైండర్లు పంపడానికి సరే', 'OK to send WhatsApp reminders');
  String get moreDetails => t('మరిన్ని వివరాలు', 'More details');
  String get moreDetailsSubtitle => t(
    'డెలివరీ, నోట్స్, పాత అప్పు బ్యాలెన్స్',
    'Delivery, notes, old udhaar balance',
  );
  String get deliversToHome => t('ఇంటికి డెలివరీ', 'Delivers to home');
  String get addressLandmark =>
      t('చిరునామా లేదా ల్యాండ్‌మార్క్', 'Address or landmark');
  String get notes => t('నోట్స్', 'Notes');
  String get existingUdhaar =>
      t('పాత అప్పు బ్యాలెన్స్', 'Existing udhaar balance');
  String get existingUdhaarHint => t(
    'పాత నోట్‌బుక్‌లో బ్యాలెన్స్ ఉంటే మాత్రమే. ఉధార్ బుక్‌లో కనిపిస్తుంది.',
    'Only if the old notebook shows a balance. Shows in the Udhaar book.',
  );
  String get prescriptionPhoto =>
      t('ప్రిస్క్రిప్షన్ ఫోటో', 'Prescription photo');
  String get noPrescriptionUploaded =>
      t('\u0C2A\u0C4D\u0C30\u0C3F\u0C38\u0C4D\u0C15\u0C4D\u0C30\u0C3F\u0C2A\u0C4D\u0C37\u0C28\u0C4D \u0C05\u0C2A\u0C4D\u0C32\u0C4B\u0C21\u0C4D \u0C1A\u0C47\u0C2F\u0C32\u0C47\u0C26\u0C41', 'No prescription uploaded');
  String get uploadPrescription =>
      t('\u0C2A\u0C4D\u0C30\u0C3F\u0C38\u0C4D\u0C15\u0C4D\u0C30\u0C3F\u0C2A\u0C4D\u0C37\u0C28\u0C4D \u0C05\u0C2A\u0C4D\u0C32\u0C4B\u0C21\u0C4D', 'Upload Prescription');
  String get replacePrescription =>
      t('\u0C2A\u0C4D\u0C30\u0C3F\u0C38\u0C4D\u0C15\u0C4D\u0C30\u0C3F\u0C2A\u0C4D\u0C37\u0C28\u0C4D \u0C2E\u0C3E\u0C30\u0C4D\u0C1A\u0C02\u0C21\u0C3F', 'Replace Prescription');
  String get viewPrescription =>
      t('\u0C2A\u0C4D\u0C30\u0C3F\u0C38\u0C4D\u0C15\u0C4D\u0C30\u0C3F\u0C2A\u0C4D\u0C37\u0C28\u0C4D \u0C1A\u0C42\u0C21\u0C02\u0C21\u0C3F', 'View Prescription');
  String get uploading => t('\u0C05\u0C2A\u0C4D\u0C32\u0C4B\u0C21\u0C4D \u0C1A\u0C47\u0C38\u0C4D\u0C24\u0C41\u0C28\u0C4D\u0C28\u0C3E\u0C02', 'Uploading…');
  String get addPhoto => t('ఫోటో జోడించండి', 'Add photo');
  String get phase2 => 'Phase 2';
  String get noPhone => t(
    'ఫోన్ నంబర్ లేదా? పేరుతో మాత్రమే సేవ్ చేయండి. రిమైండర్లు ఆఫ్.',
    'No phone number? Save with name only. Reminders will be off for that customer.',
  );
  String get saveCustomer => t('కస్టమర్‌ను సేవ్ చేయండి', 'Save customer');
  String get saveAndAddRefill =>
      t('సేవ్ చేసి రీఫిల్ జోడించండి', 'Save & add refill');
  String get offline =>
      t('ఆఫ్‌లైన్ — మళ్లీ ప్రయత్నించండి', 'You are offline — retry');
  String get loading => t('లోడ్ అవుతోంది...', 'Loading...');
  String get emptyCustomers => t('ఇంకా కస్టమర్లు లేరు', 'No customers yet');
  String get regularSince => t('నుండి రెగ్యులర్', 'Regular since');
  String get regularMedicines => t('రెగ్యులర్ మందులు', 'Regular medicines');
  String get addRefill => t('రీఫిల్ జోడించండి', 'Add refill');
  String get prescriptions => t('ప్రిస్క్రిప్షన్లు', 'Prescriptions');
  String get udhaarBalance => t('అప్పు బ్యాలెన్స్', 'Udhaar balance');
  String get openBook => t('ఖాతా తెరవండి', 'Open book');
  String get call => t('కాల్', 'Call');
  String get sendNow => t('ఇప్పుడు పంపు', 'Send now');
  String get sendReminder => t('రిమైండర్ పంపు', 'Send reminder');
  String get delivered => t('డెలివరీ', 'Delivered');
  String get due => t('డ్యూ', 'Due');
  String get thisWeek => t('ఈ వారం', 'This week');
  String get newRefill => t('కొత్త రీఫిల్', 'New refill');
  String get customer => t('కస్టమర్', 'Customer');
  String get medicine => t('మందు', 'Medicine');
  String get quantityEachTime => t('ప్రతిసారి పరిమాణం', 'Quantity each time');
  String get repeatEvery => t('పునరావృతం', 'Repeat every');
  String get days => t('రోజులు', 'days');
  String get firstRefillDue => t('మొదటి రీఫిల్ తేదీ', 'First refill due');
  String get startReminding => t('రిమైండర్ ప్రారంభించు', 'Start reminding');
  String get onDueDay => t('డ్యూ రోజున', 'On due day');
  String get threeDaysBefore => t('3 రోజుల ముందు', '3 days before');
  String get whatsappPreview => t('వాట్సాప్ ప్రివ్యూ', 'WhatsApp preview');
  String get saveRefill => t('రీఫిల్ సేవ్ చేయండి', 'Save refill');
  String get everyMonth => t('\u0C28\u0C46\u0C32\u0C15\u0C41 \u0C12\u0C15\u0C38\u0C3E\u0C30\u0C3F', 'every month');
  String everyNDays(int count) => t('\u0C2A\u0C4D\u0C30\u0C24\u0C3F $count \u0C30\u0C4B\u0C1C\u0C41\u0C32\u0C15\u0C41', 'every $count days');
  String get skippedCustomersLabel => t('\u0C26\u0C3E\u0C1F\u0C35\u0C47\u0C38\u0C3F\u0C28\u0C35\u0C3E\u0C30\u0C41:', 'Skipped:');
  String get couldNotSaveRefill => t('\u0C30\u0C40\u0C2B\u0C3F\u0C32\u0C4D\u0C28\u0C41 \u0C38\u0C47\u0C35\u0C4D \u0C1A\u0C47\u0C2F\u0C32\u0C47\u0C15\u0C2A\u0C4B\u0C2F\u0C3E\u0C2E\u0C41', 'Could not save refill');
  String get remindersNote => t(
    'షాప్ వాట్సాప్ నుండి రిమైండర్లు వెళ్తాయి మరియు మీరు డెలివరీ నొక్కే వరకు పునరావృతమవుతాయి.',
    "Reminders go from the shop's WhatsApp and repeat until you tap Delivered.",
  );
  String get reminderSent => t('రిమైండర్ పంపబడింది', 'Reminder sent');
  String reminderSentNoReply(int count) => t(
    'రిమైండర్ $count పంపారు · సమాధానం లేదు',
    'Reminder $count sent · no reply yet',
  );
  String get couldNotOpenWhatsApp =>
      t('వాట్సాప్ తెరవలేకపోయాము', 'Could not open WhatsApp');
  String get invalidPhone =>
      t('చెల్లుబాటు అయ్యే ఫోన్ నంబర్ లేదు', 'Invalid phone number');
  String get optedOutReminder => t(
    'ఈ కస్టమర్ వాట్సాప్ రిమైండర్లను ఆపివేశారు',
    'This customer opted out of WhatsApp reminders',
  );
  String get didYouSendIt => t('మీరు పంపించారా?', 'Did you send it?');
  String get backInAppAfterWhatsApp => t(
    'వాట్సాప్ తర్వాత యాప్‌కు తిరిగి రండి',
    'Back in the app after WhatsApp',
  );
  String reminderConfirmationSaved(int count, String time) => t(
    'అవును నమోదు చేస్తుంది: రిమైండర్ $count పంపారు · తదుపరిది రేపు $time',
    'Yes saves it: Reminder $count sent · next one tomorrow $time',
  );
  String get yesSent => t('అవును, పంపించాను', 'Yes, sent');
  String get notYet => t('ఇంకా లేదు', 'Not yet');
  String get remindAgain => t('మళ్లీ గుర్తు చేయండి', 'Remind again');
  String get callCustomer => t('కస్టమర్‌కు కాల్ చేయండి', 'Call customer');
  String sendAll(int count) =>
      t('అందరికీ రిమైండర్లు పంపండి ($count)', 'Send reminders to all ($count)');
  String get noRemindersToSend =>
      t('పంపడానికి రిమైండర్లు లేవు', 'No reminders to send');
  String sendToCustomers(int count) =>
      t('$count మంది కస్టమర్లకు పంపాలా?', 'Send to $count customers?');
  String skippedCount(int count) =>
      t('వదిలివేసినవి ($count)', 'Skipped ($count)');
  String startSending(int count) =>
      t('పంపడం ప్రారంభించండి ($count)', 'Start sending ($count)');
  String get startSendingLabel => t('పంపడం ప్రారంభించండి', 'Start sending');
  String get medicines => t('మందులు', 'Medicines');
  String get dueToday => t('ఈరోజు గడువు', 'Due today');
  String get newCustomer => t('\u0C15\u0C4A\u0C24\u0C4D\u0C24', 'New');
  String daysLate(int count) => t('$count రోజులు ఆలస్యం', '$count days late');
  String dueInDays(int count) =>
      t('$count రోజుల్లో గడువు', 'Due in $count days');
  String skippedReason(String reason) => switch (reason) {
    'invalidPhone' => t('చెల్లని ఫోన్ నంబర్', 'Invalid phone number'),
    'optedOut' => t('రిమైండర్లకు అంగీకరించలేదు', 'Opted out'),
    'recentlyReminded' => t('ఇటీవలే రిమైండర్ పంపారు', 'Recently reminded'),
    'maxReached' => t('గరిష్ఠ రిమైండర్లు చేరాయి', 'Maximum reminders reached'),
    'delivered' => t('డెలివరీ అయింది', 'Delivered'),
    'couldNotOpenWhatsApp' => t('WhatsApp తెరవలేదు', 'Could not open WhatsApp'),
    'skippedByStaff' => t('సిబ్బంది తప్పించారు', 'Skipped by staff'),
    'stoppedByStaff' => t('సిబ్బంది ఆపారు', 'Stopped by staff'),
    'Skipped by staff' => t('సిబ్బంది తప్పించారు', 'Skipped by staff'),
    'Stopped by staff' => t('సిబ్బంది ఆపారు', 'Stopped by staff'),
    'Could not open WhatsApp' => t('WhatsApp తెరవలేదు', 'Could not open WhatsApp'),
    'paused' => t('రిమైండర్లు నిలిపివేశారు', 'Paused'),
    _ => reason,
  };
  String get sendingReminders => t('రిమైండర్లు పంపుతోంది', 'Sending reminders');
  String progressOf(int current, int total) =>
      t('$total లో $current', '$current of $total');
  String get openWhatsApp => t('వాట్సాప్ తెరవండి', 'Open WhatsApp');
  String get skipCustomer => t('ఈ కస్టమర్‌ను దాటవేయండి', 'Skip this customer');
  String openingNext(String name) =>
      t('తర్వాత: $name 3 సెకన్లలో', 'Opening next: $name in 3 seconds');
  String openingNextCountdown(String name, int seconds) =>
      t('తర్వాత: $name $seconds సెకన్లలో', 'Opening next: $name in $seconds s');
  String get openNow => t('ఇప్పుడే తెరవండి', 'Open now');
  String get stop => t('ఆపండి', 'Stop');
  String get confirmSentThese => t('వీటిని పంపించారా?', 'Did you send these?');
  String get notSent => t('పంపలేదు', 'Not sent');
  String get confirm => t('నిర్ధారించండి', 'Confirm');
  String get back => t('వెనక్కి', 'Back');
  String remindersRecorded(int count) =>
      t('$count రిమైండర్లు నమోదు అయ్యాయి', '$count reminders recorded');
  String thenRemindersRecorded(int count) => t(
    'తర్వాత: $count రిమైండర్లు నమోదు అయ్యాయి',
    'Then: "$count reminders recorded"',
  );
  String get reminderFailed => t('రిమైండర్ పంపలేదు', 'Reminder failed');
  String get replyReceived => t('సమాధానం వచ్చింది', 'Reply received');
  String get tapToRetryCall => t(
    'మళ్లీ ప్రయత్నించడానికి లేదా కాల్ చేయడానికి తాకండి',
    'Tap to retry or call',
  );
  String get tapToReviewRefill =>
      t('రీఫిల్ సమాధానాన్ని చూడటానికి తాకండి', 'Tap to review the refill');
  String get simulateEvents => t('ఈవెంట్లను అనుకరించండి', 'Simulate events');
  String get testCycleId => t('పరీక్ష రీఫిల్ ID', 'Test cycle ID');
  String get eventType => t('ఈవెంట్ రకం', 'Event type');
  String get eventPayload => t('సమాధానం', 'Reply');
  String get simulate => t('అనుకరించండి', 'Simulate');
  String eventApplied(String status) =>
      t('ఈవెంట్ వర్తించింది: $status', 'Event applied: $status');
  String get eventDelivered => t('డెలివరీ అయింది', 'Delivered');
  String get eventRead => t('చదివారు', 'Read');
  String get eventFailed => t('విఫలమైంది', 'Failed');
  String get eventReply => t('సమాధానం', 'Reply');
  String get duplicateEvent => t('నకిలీ ఈవెంట్', 'Duplicate event');
  String get settings => t('సెట్టింగ్‌లు', 'Settings');
  String get reminderTime => t('రిమైండర్ సమయం', 'Reminder time');
  String get quietHours => t('నిశ్శబ్ద సమయం', 'Quiet hours');
  String get quietStart => t('ప్రారంభం', 'Start');
  String get quietEnd => t('ముగింపు', 'End');
  String get maxPerCycle =>
      t('ఒక రీఫిల్‌కు గరిష్ఠ రిమైండర్లు', 'Maximum reminders per refill');
  String get minimumGapHours =>
      t('రిమైండర్ల మధ్య కనీస గంటలు', 'Minimum hours between reminders');
  String get defaultLanguage => t('డిఫాల్ట్ భాష', 'Default language');
  String get shopName => t('షాప్ పేరు', 'Shop name');
  String get sendingMode => t('పంపే విధానం', 'Sending mode');
  String get clickToChat => t('చాట్ తెరవండి', 'Click to chat');
  String get testMode => t('పరీక్ష విధానం', 'Test mode');
  String get saveSettings => t('సెట్టింగ్‌లను సేవ్ చేయండి', 'Save settings');
  String get settingsSaved => t('సెట్టింగ్‌లు సేవ్ అయ్యాయి', 'Settings saved');
  String get settingsError =>
      t('సెట్టింగ్‌లను తనిఖీ చేయండి', 'Check the settings values');
  String get ownerOnlySettingsTodo => t(
    'యజమాని మాత్రమే: సెట్టింగ్‌లు తర్వాత అందుబాటులో ఉంటాయి',
    'Owner only: settings access is pending',
  );
  String get messagesLog => t('సందేశాల చరితం', 'Messages log');
  String get filterAll => t('అన్నీ', 'All');
  String get filterFailed => t('విఫలమైనవి', 'Failed');
  String get filterReplies => t('సమాధానాలు', 'Replies');
  String get sentByStaff => t('సిబ్బంది పంపారు', 'Sent by staff');
  String get deliveredStatus => t('డెలివరీ అయింది', 'Delivered');
  String get readStatus => t('చదివారు', 'Read');
  String get sentStatus => t('పంపబడింది', 'Sent');
  String get failedStatus => t('విఫలమైంది', 'Failed');
  String get retry => t('మళ్లీ ప్రయత్నించండి', 'Retry');
  String get couldNotSaveReminder =>
      t('రిమైండర్ నమోదు చేయలేకపోయాము', 'Could not save reminder records');
  String get notifications => t('నోటిఫికేషన్లు', 'Notifications');
  String get noNotifications => t('నోటిఫికేషన్లు లేవు', 'No notifications');
  String get markAllRead => t('అన్నీ చదివినట్లు గుర్తించండి', 'Mark all read');
  String get notRemindedYet => t('ఇంకా రిమైండర్ లేదు', 'Not reminded yet');
  String get navToday => 'Today';
  String get _reminderSentNextTemplate => t(
    '\u0C30\u0C3F\u0C2E\u0C48\u0C02\u0C21\u0C30\u0C4D {count} \u0C38\u0C3E\u0C30\u0C4D\u0C32\u0C41 \u0C2A\u0C02\u0C2A\u0C3E\u0C30\u0C41 \u00B7 \u0C24\u0C26\u0C41\u0C2A\u0C30\u0C3F\u0C26\u0C3F \u0C30\u0C47\u0C2A\u0C41 \u0C09\u0C26\u0C2F\u0C02 10 \u0C17\u0C02\u0C1F\u0C32\u0C15\u0C41',
    'Reminder {count} sent \u00B7 next one tomorrow 10 am',
  );
  String reminderSentNext(int count) => _reminderSentNextTemplate
      .replaceAll('{count}', count.toString());
  String lateDays(int count) => t(
    count == 1 ? '1 \u0C30\u0C4B\u0C1C\u0C41 \u0C06\u0C32\u0C38\u0C4D\u0C2F\u0C02' : '$count \u0C30\u0C4B\u0C1C\u0C41\u0C32\u0C41 \u0C06\u0C32\u0C38\u0C4D\u0C2F\u0C02',
    count == 1 ? '1 day late' : '$count days late',
  );
  String get navStock => 'Stock';
  String get navCustomers => 'Customers';
  String get navUdhaar => 'Udhaar';
  String sendUdhaarReminders(int count) => t(
    'గడువు దాటిన వారందరికీ రిమైండర్లు పంపండి ($count)',
    'Send reminders to all overdue ($count)',
  );
  String get noUdhaarRemindersToSend => t('పంపడానికి రిమైండర్లు లేవు', 'No reminders to send');
  String remindedDaysAgo(int days) => t('$days రోజుల క్రితం గుర్తు చేశారు', 'Reminded $days days ago');
  String lastUdhaarReminder(int days) => t('చివరి రిమైండర్: $days రోజుల క్రితం', 'Last reminder: $days days ago');
  String get remindOnWhatsApp => t('WhatsAppలో గుర్తు చేయండి', 'Remind on WhatsApp');
  String get udhaarCollectedNothingPending => t('బాకీ చెల్లించారు, ఏదీ పెండింగ్‌లో లేదు', 'Udhaar collected, nothing pending');
  String paymentPromisedFor(String date) => t('చెల్లింపు $date నాటికి హామీ ఇచ్చారు', 'Payment promised for $date');
  String alreadyRemindedSendAgain(int days) => t('$days రోజుల క్రితం గుర్తు చేశారు. మళ్లీ పంపాలా?', 'Already reminded $days days ago. Send again?');
  String get sendAgain => t('మళ్లీ పంపండి', 'Send again');
  String get editCustomer => t('కస్టమర్ వివరాలు సవరించండి', 'Edit customer');
  String get skipThisCustomer => t('ఈ కస్టమర్‌ను దాటవేయండి', 'Skip this customer');
  String get skippedByUser => t('మీరు ఈ కస్టమర్‌ను దాటవేశారు', 'Skipped by you');
  String get nextCustomer => t('తదుపరి కస్టమర్', 'Next customer');
  String get skippedCustomers => t('దాటవేసిన కస్టమర్లు', 'Skipped customers');
  String get notOverdueForUdhaarReminder => t('ఇంకా గడువు దాటలేదు', 'Not overdue yet');
  String get confirmUdhaarReminders => t('రిమైండర్లను నిర్ధారించండి', 'Confirm reminders');
  String get alreadyCollected => t('ఇప్పటికే చెల్లించారు', 'Already collected');
  String get reminderStatusUnavailable => t('రిమైండర్ స్థితిని లోడ్ చేయలేకపోయాం', 'Could not load reminder status');
  String get couldNotOpenWhatsAppPopup => t(
    'WhatsApp తెరవలేకపోయాం. ఈ సైట్‌కు పాప్-అప్‌లను అనుమతించి మళ్లీ ప్రయత్నించండి',
    'Could not open WhatsApp. Allow pop-ups for this site and try again',
  );
  String get udhaarBook => t('బాకీ పుస్తకం', 'Udhaar book');
  String pendingFrom(int count) => t('$count మంది కస్టమర్ల నుంచి బాకీ', 'Pending from $count ${count == 1 ? 'customer' : 'customers'}');
  String get add => t('జోడించు', 'Add');
  String get addUdhaar => t('బాకీ జోడించు', 'Add Udhaar');
  String get selectCustomer => t('కస్టమర్ని ఎంచుకోండి', 'Select customer');
  String get addNewCustomer => t('కొత్త కస్టమర్ని జోడించు', 'Add new customer');
  String get amount => t('మొత్తం', 'Amount');
  String get date => t('తేదీ', 'Date');
  String get noteOptional => t('గానోట్ (ఇష్టమైతే)', 'Note (optional)');
  String get creditNoteHint => t('ఈ బాకీ ఏది?', 'What was this credit for?');
  String get recordPayment => t('చెల్లింపుని నమోదు చేయి', 'Record payment');
  String get paymentReceived => t('చెల్లింపు వచ్చింది', 'Payment received');
  String get remainingBalance => t('మిగిలిన బాకీ', 'Remaining balance');
  String get outstanding => t('మిగిలిన బాకీ', 'Outstanding');
  String get since => t('నుండి', 'Since');
  String daysPending(int count) => t('$count రోజులు', '$count days pending');
  String get noOutstandingUdhaar => t('ప్రస్తుతం బాకీ లేదు', 'No outstanding Udhaar');
  String get mostOverdue => t('అతిగా పాత బాకీ', 'Most overdue');
  String get highestAmount => t('ఎక్కువ మొత్తం', 'Highest amount');
  String get recentlyAdded => t('ఇటీవల జోడించినవి', 'Recently added');
  String sendPoliteReminder(int count) => t('$count మందికి సౌమ్యంగా రిమైండర్ పంపు', 'Send polite reminder to $count overdue');
  String get confirmReminder => t('రిమైండర్ పంపాలా?', 'Send reminder?');
  String get send => t('పంపు', 'Send');
  String get save => t('సేవ్', 'Save');
  String get phoneNumber => t('మొబైల్ నంబర్', 'Mobile number');
  String get garu => t('\u0C17\u0C3E\u0C30\u0C41', 'garu');
  String get duplicateWarning =>
      t('ఈ నంబర్ ఇప్పటికే సేవ్ అయ్యింది', 'This number is already saved');
  String get archiveCustomer =>
      t('కస్టమర్‌ను ఆర్కైవ్ చేయండి', 'Archive customer');
  String get archiveConfirmMessage => t(
    'ఈ కస్టమర్ జాబితా నుండి తొలగించబడుతుంది. రీఫిల్ రిమైండర్లు ఆగిపోతాయి. రికార్డులు భద్రంగా ఉంటాయి.',
    'This customer will be removed from the list and refill reminders will stop. Their records are kept.',
  );
  String get archive => t('ఆర్కైవ్', 'Archive');
  String get restoreCustomer => t('పునరుద్ధరించు', 'Restore');
  String get cancel => t('రద్దు', 'Cancel');
  String get archived => t('ఆర్కైవ్ చేయబడింది', 'Archived');
  String get customerArchived =>
      t('కస్టమర్ ఆర్కైవ్ చేయబడింది', 'Customer archived');
  String get customerRestored =>
      t('కస్టమర్ పునరుద్ధరించబడింది', 'Customer restored');
  String get couldNotArchive =>
      t('ఆర్కైవ్ చేయలేకపోయాము', 'Could not archive customer');

  String refillStatusLabel(String status) {
    switch (status) {
      case 'late':
        return t('లేట్', 'Late');
      case 'today':
        return t('ఈరోజు', 'Refill today');
      case 'this_week':
        return t('ఈ వారం', 'Due this week');
      case 'upcoming':
        return t('రాబోయేది', 'Upcoming');
      case 'none':
        return t('అప్పుడప్పుడు', 'Occasional');
      default:
        return status;
    }
  }

  String dueStatusLabel(String status) {
    switch (status) {
      case 'late':
        return t('ఆలస్యం', 'Late');
      case 'today':
        return t('ఈరోజు డ్యూ', 'Due today');
      case 'this_week':
        return t('ఈ వారం', 'This week');
      default:
        return t('రాబోయేది', 'Upcoming');
    }
  }

  String renderRefillReady({
    required String customerName,
    required bool honorific,
    required String medicineName,
    required String storeName,
  }) {
    final salutation = honorific ? '$customerName $garu' : customerName;
    if (isTelugu) {
      return 'నమస్తే $salutation, మీ $medicineName మందులు సిద్ధంగా ఉన్నాయి. — $storeName';
    }
    return 'Namaste $salutation, your $medicineName medicines are ready. — $storeName';
  }
}
