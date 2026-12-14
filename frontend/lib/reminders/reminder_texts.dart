/// Customer WhatsApp texts for the reminder languages other than Telugu and
/// English (those two keep their original wording in the builders).
///
/// A language without texts here falls back to English in the builders.
class ReminderTexts {
  ReminderTexts._();

  static const Map<String, _Texts> _byLanguage = {
    'hi': _Texts(
      ready: 'नमस्ते {name} जी 🙏 आपकी दवाइयाँ {medicines} तैयार हैं। — {shop}',
      contact: 'नमस्ते {name} जी, कृपया {shop} से संपर्क करें।',
      udhaar:
          'नमस्ते {name} जी, {date} से आपके ₹{amount} बाकी हैं। सुविधा अनुसार भुगतान करें। — {shop}',
    ),
    'ta': _Texts(
      ready:
          'வணக்கம் {name} அவர்களே 🙏 உங்கள் மருந்துகள் {medicines} தயாராக உள்ளன. — {shop}',
      contact: 'வணக்கம் {name} அவர்களே, தயவுசெய்து {shop}-ஐ தொடர்பு கொள்ளவும்.',
      udhaar:
          'வணக்கம் {name} அவர்களே, {date} முதல் ₹{amount} நிலுவையில் உள்ளது. வசதியான போது செலுத்தவும். — {shop}',
    ),
    'ml': _Texts(
      ready: 'നമസ്കാരം {name} 🙏 നിങ്ങളുടെ മരുന്നുകൾ {medicines} തയ്യാറാണ്. — {shop}',
      contact: 'നമസ്കാരം {name}, ദയവായി {shop}-മായി ബന്ധപ്പെടുക.',
      udhaar:
          'നമസ്കാരം {name}, {date} മുതൽ ₹{amount} ബാക്കിയുണ്ട്. സൗകര്യപ്രദമായ സമയത്ത് അടയ്ക്കുക. — {shop}',
    ),
    'kn': _Texts(
      ready: 'ನಮಸ್ಕಾರ {name} ಅವರೇ 🙏 ನಿಮ್ಮ ಔಷಧಿಗಳು {medicines} ಸಿದ್ಧವಾಗಿವೆ. — {shop}',
      contact: 'ನಮಸ್ಕಾರ {name} ಅವರೇ, ದಯವಿಟ್ಟು {shop} ಅನ್ನು ಸಂಪರ್ಕಿಸಿ.',
      udhaar:
          'ನಮಸ್ಕಾರ {name} ಅವರೇ, {date} ರಿಂದ ₹{amount} ಬಾಕಿ ಇದೆ. ಅನುಕೂಲವಾದಾಗ ಪಾವತಿಸಿ. — {shop}',
    ),
  };

  static String _fill(String template, Map<String, String> values) {
    var out = template;
    values.forEach((key, value) => out = out.replaceAll('{$key}', value));
    return out;
  }

  /// "Your medicines are ready", or null when [language] has no text here.
  static String? ready(String language, String name, String medicines, String shop) {
    final t = _byLanguage[language];
    return t == null ? null : _fill(t.ready, {'name': name, 'medicines': medicines, 'shop': shop});
  }

  /// "Please contact the shop", or null when [language] has no text here.
  static String? contact(String language, String name, String shop) {
    final t = _byLanguage[language];
    return t == null ? null : _fill(t.contact, {'name': name, 'shop': shop});
  }

  /// Udhaar (credit) due reminder, or null when [language] has no text here.
  static String? udhaar(String language, String name, String amount, String date, String shop) {
    final t = _byLanguage[language];
    return t == null
        ? null
        : _fill(t.udhaar, {'name': name, 'amount': amount, 'date': date, 'shop': shop});
  }
}

class _Texts {
  const _Texts({required this.ready, required this.contact, required this.udhaar});

  final String ready;
  final String contact;
  final String udhaar;
}
