import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/l10n/catalog.dart';

void main() {
  test('exact wording is translated', () {
    expect(tx('Sales today', 'hi'), 'आज की बिक्री');
    expect(tx('Sales today', 'en'), 'Sales today');
  });

  test('text with values uses the template and keeps the values', () {
    expect(tx('Payment failed: timeout', 'hi'), 'भुगतान विफल: timeout');
    expect(tx('Ledger (12)', 'ta'), 'பதிவேடு (12)');
  });

  test('short templates leave names and addresses alone', () {
    expect(tx('Shop 14', 'hi'), 'दुकान 14');
    expect(tx('Shop 14, Main Road', 'hi'), 'Shop 14, Main Road');
  });

  test('refill reminder wording is translated in every language', () {
    final en = AppStrings('en');
    for (final lang in ['te', 'hi', 'kn', 'ml', 'ta']) {
      expect(tx(en.remindersNote, lang), isNot(en.remindersNote));
      final sent = tx(en.reminderSentCount(2), lang);
      expect(sent, isNot(en.reminderSentCount(2)));
      expect(sent, contains('2'));
    }
  });

  test('unknown text falls back to English', () {
    expect(tx('Dolo 650', 'kn'), 'Dolo 650');
  });

  test('supplier bill upload labels follow the chosen language', () {
    // These used to have Telugu written into the English text, so Telugu
    // showed even when the app was in English.
    expect(tx('Document Preview', 'en'), 'Document Preview');
    expect(tx('Document Preview', 'te'), 'పత్రం ప్రివ్యూ');
    expect(tx('Upload', 'en'), 'Upload');
    expect(tx('Camera initialization failed: timeout', 'te'), 'కెమెరా ప్రారంభించడం విఫలమైంది: timeout');
    for (final key in ['Document Preview', 'Scan Bill', 'Use Photo', 'Retake', 'Camera photo']) {
      for (final code in kCatalog.keys) {
        expect(kCatalog[code]![key], isNotNull, reason: '$code: $key');
      }
    }
  });

  test('every language has the same entries', () {
    final hi = kCatalog['hi']!.keys.toSet();
    for (final code in kCatalog.keys) {
      expect(kCatalog[code]!.keys.toSet(), hi, reason: code);
    }
  });
}
