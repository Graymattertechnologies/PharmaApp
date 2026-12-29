import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/screens/settings_screen.dart';

void main() {
  test('shows sign-in times as day, month and time', () {
    final now = DateTime(2026, 12, 22);
    final local = DateTime(2026, 12, 21, 17, 11);
    expect(formatSessionTime(local.toIso8601String(), now: now),
        '21 Dec, 5:11 pm');
  });

  test('adds the year for an earlier year', () {
    final now = DateTime(2027, 1, 2);
    final local = DateTime(2026, 12, 21, 9, 5);
    expect(formatSessionTime(local.toIso8601String(), now: now),
        '21 Dec 2026, 9:05 am');
  });

  test('converts server (UTC) times to local time', () {
    final utc = DateTime.utc(2026, 12, 21, 11, 41);
    final local = utc.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    expect(formatSessionTime('2026-12-21T11:41:46.110Z', now: local),
        contains('$hour:${local.minute.toString().padLeft(2, '0')}'));
  });

  test('is empty for missing or broken values', () {
    expect(formatSessionTime(null), '');
    expect(formatSessionTime('not a date'), '');
  });
}
