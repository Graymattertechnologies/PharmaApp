import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/l10n/strings.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';
import 'package:pharmacy_app/reminders/udhaar_reminder_helpers.dart';

void main() {
  test('every Settings language gets its own refill and udhaar text', () {
    final seen = <String>{};
    for (final (code, _, _) in kSupportedLanguages) {
      final ready = ReminderMessageBuilder.build(code, 'Ravi', ['Dolo 650'], 'MediShop');
      final udhaar = buildUdhaarPaymentReminderMessage(
        language: code,
        customerName: 'Ravi',
        amount: 250,
        pendingSince: '2026-12-01',
        shopName: 'MediShop',
      );
      expect(ready, contains('Ravi'));
      expect(ready, contains('Dolo 650'));
      expect(ready, contains('MediShop'));
      expect(udhaar, contains('250'));
      expect(udhaar, contains('MediShop'));
      expect(seen.add(ready), isTrue, reason: '$code repeats another language');
    }
  });

  test('Hindi uses Hindi text, unknown languages fall back to English', () {
    expect(ReminderMessageBuilder.build('hi', 'Ravi', ['Dolo'], 'Shop'), startsWith('नमस्ते Ravi जी'));
    expect(ReminderMessageBuilder.build('xx', 'Ravi', ['Dolo'], 'Shop'), startsWith('Namaste Ravi garu'));
    expect(languageDisplayName('kn'), 'Kannada (ಕನ್ನಡ)');
    expect(languageDisplayName('en'), 'English');
  });
}
