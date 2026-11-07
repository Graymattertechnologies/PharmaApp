import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/api/models.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';
import 'package:pharmacy_app/reminders/udhaar_reminder_helpers.dart';

UdhaarCustomer _customer({
  double balance = 100,
  int pendingDays = 15,
  bool consent = true,
  String? phone = '9876543210',
}) => UdhaarCustomer(
  customerId: 'customer-1',
  customerName: 'Test Customer',
  honorific: true,
  mobile: phone,
  reminderLanguage: 'en',
  whatsappConsent: consent,
  archived: false,
  outstandingBalance: balance,
  pendingSince: '2026-08-12',
  pendingDays: pendingDays,
  createdAt: '2026-08-12T00:00:00Z',
);

void main() {
  group('Udhaar reminder eligibility', () {
    final now = DateTime(2026, 10, 23, 12);

    test('uses 15 days as the inclusive overdue boundary', () {
      expect(udhaarReminderSkipReason(_customer(pendingDays: 14), now: now),
          UdhaarReminderSkipReason.notOverdue);
      expect(udhaarReminderSkipReason(_customer(pendingDays: 15), now: now), isNull);
    });

    test('allows reminders again at seven days, but not at six', () {
      expect(udhaarReminderSkipReason(
        _customer(), now: now, lastReminderAt: now.subtract(const Duration(days: 6)),
      ), UdhaarReminderSkipReason.recentlyReminded);
      expect(udhaarReminderSkipReason(
        _customer(), now: now, lastReminderAt: now.subtract(const Duration(days: 7)),
      ), isNull);
    });

    test('excludes opted out, invalid phone, and fully collected accounts', () {
      expect(udhaarReminderSkipReason(_customer(consent: false), now: now),
          UdhaarReminderSkipReason.optedOut);
      expect(udhaarReminderSkipReason(_customer(phone: '12345'), now: now),
          UdhaarReminderSkipReason.invalidPhone);
      expect(udhaarReminderSkipReason(_customer(balance: 0), now: now),
          UdhaarReminderSkipReason.collected);
    });
  });

  test('cleans Udhaar phone variants without changing refill normalization', () {
    expect(PhoneNormalizer.normalizeUdhaar('98765 43210'), '919876543210');
    expect(PhoneNormalizer.normalizeUdhaar('+91 98765 43210'), '919876543210');
    expect(PhoneNormalizer.normalizeUdhaar('919876543210'), '919876543210');
    expect(PhoneNormalizer.normalizeUdhaar('09876543210'), '919876543210');
    expect(PhoneNormalizer.normalizeUdhaar('(98765).43210'), '919876543210');
    expect(PhoneNormalizer.normalize('98765 43210'), '919876543210');
  });

  test('builds localized current-balance messages and encodes the WhatsApp link', () {
    final english = buildUdhaarPaymentReminderMessage(
      language: 'en',
      customerName: 'Test Customer',
      amount: 123456.78,
      pendingSince: '2026-08-12',
      shopName: 'Demo Pharmacy',
    );
    expect(english, 'Namaste Test Customer garu, a gentle reminder about ₹1,23,456.78 pending since 12 Aug. Please pay when convenient. — Demo Pharmacy');

    final telugu = buildUdhaarPaymentReminderMessage(
      language: 'te',
      customerName: 'Test Customer',
      amount: 1000,
      pendingSince: '2026-08-12',
      shopName: 'Demo Pharmacy',
    );
    expect(telugu, contains('₹1,000'));
    expect(telugu, contains('12 Aug'));

    final link = buildUdhaarWhatsAppLink('919876543210', telugu)!;
    expect(link.toString(), startsWith('https://wa.me/919876543210?text='));
    expect(link.queryParameters['text'], telugu);
  });
}
