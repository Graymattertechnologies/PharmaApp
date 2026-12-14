import 'package:flutter_test/flutter_test.dart';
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

  test('unknown text falls back to English', () {
    expect(tx('Dolo 650', 'kn'), 'Dolo 650');
  });

  test('every language has the same entries', () {
    final hi = kCatalog['hi']!.keys.toSet();
    for (final code in kCatalog.keys) {
      expect(kCatalog[code]!.keys.toSet(), hi, reason: code);
    }
  });
}
