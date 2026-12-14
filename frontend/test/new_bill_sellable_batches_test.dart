import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/screens/new_bill_screen.dart';

void main() {
  final today = DateTime(2026, 12, 8);
  Map<String, dynamic> row(String name, String batch, String expiry, num qty) =>
      {'medicineName': name, 'batchNumber': batch, 'expiryDate': expiry, 'quantity': qty};

  test('drops expired and empty batches, earliest good expiry first', () {
    final out = sellableBatches([
      row('Augmentin', 'A-OLD', '2026-11-25T00:00:00.000Z', 6),
      row('Augmentin', 'A-LATE', '2028-03-31T00:00:00.000Z', 4),
      row('Augmentin', 'A-SOON', '2026-12-25T00:00:00.000Z', 2),
      row('Augmentin', 'A-EMPTY', '2027-02-20T00:00:00.000Z', 0),
    ], today: today);
    expect(out.map((e) => e['batchNumber']), ['A-SOON', 'A-LATE']);
  });

  test('a batch expiring today can still be sold', () {
    final out = sellableBatches([row('Dolo', 'D1', '2026-12-08', 3)], today: today);
    expect(out.single['expiredOnly'], isNull);
  });

  test('medicine with only expired stock is shown once, marked expired', () {
    final out = sellableBatches([
      row('Candid', 'C1', '2026-11-25', 1),
      row('Candid', 'C2', '2026-10-01', 2),
    ], today: today);
    expect(out, hasLength(1));
    expect(out.single['expiredOnly'], isTrue);
  });

  test('expiry label', () {
    expect(billExpiryLabel('2027-02-20T00:00:00.000Z'), 'Exp Feb 2027');
    expect(billExpiryLabel(null), '');
  });
}
