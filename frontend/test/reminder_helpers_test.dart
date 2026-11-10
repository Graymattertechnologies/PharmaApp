import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

void main() {
  test('normalizes Indian phone numbers and masks them', () {
    expect(PhoneNormalizer.normalize('98765 43210'), '919876543210');
    expect(PhoneNormalizer.normalize('+91-98765-43210'), '919876543210');
    expect(PhoneNormalizer.normalize('919876543210'), '919876543210');
    expect(PhoneNormalizer.normalize('12345'), isNull);
    expect(PhoneNormalizer.maskedDisplay('9876543210'), '98••• ••210');
  });

  test('builds Telugu, English, and udhaar messages', () {
    expect(
      ReminderMessageBuilder.build('te', 'Ravi', ['A', 'B'], 'Shop'),
      contains('A, B'),
    );
    expect(
      ReminderMessageBuilder.build('en', 'Ravi', ['A'], 'Shop'),
      contains('🙏'),
    );
    expect(
      ReminderMessageBuilder.buildUdhaar('en', 'Ravi', 50, 'Monday', 'Shop'),
      contains('₹50'),
    );
    expect(
      ReminderMessageBuilder.buildUdhaar('te', 'Ravi', 50, 'Monday', 'Shop'),
      contains('₹50'),
    );
  });

  test('builds encoded WhatsApp links and deduplicates reminder logs', () {
    final link = WhatsAppLink.build('9876543210', 'నమస్తే 🙏');
    expect(link.toString(), contains('wa.me/919876543210'));
    expect(link.toString(), contains('%'));
    expect(
      WhatsAppLink.build('9876543210', 'A & B').toString(),
      'https://wa.me/919876543210?text=A%20%26%20B',
    );
    expect(WhatsAppLink.build('', 'hi'), isNull);
    expect(WhatsAppLink.build('123', 'hi'), isNull);
    final now = DateTime(2026);
    final metadata = RecordMetadata(
      id: 'one',
      storeId: 's1',
      createdAt: now,
      updatedAt: now,
    );
    final log = ReminderLog(
      metadata: metadata,
      customerId: 'c1',
      refillCycleId: 'r1',
      language: 'en',
      status: 'sent_manual',
      idempotencyKey: 'r1-1',
    );
    final repository = ReminderLogRepository();
    expect(repository.saveOnce(log), same(log));
    expect(repository.saveOnce(log), isNull);
    expect(repository.all, hasLength(1));
  });

  test('validates customer phones as ten digit Indian mobile numbers', () {
    expect(isValidPhone('9876543210'), isTrue);
    expect(isValidPhone('5876543210'), isFalse);
    expect(isValidPhone('+919876543210'), isFalse);
    expect(isValidPhone(null), isFalse);
  });

  test('due refill selection applies offsets and excludes delivered refills', () {
    final customer = ReminderCustomerData(
      id: 'c1',
      name: 'Ravi',
      phone: '9876543210',
      language: 'en',
      optedOut: false,
      refills: [
        ReminderRefillData(
          id: 'r0',
          medicineName: 'A',
          quantity: 1,
          unit: 'strip',
          repeatDays: 30,
          nextDueDate: DateTime(2026, 10, 19),
        ),
        ReminderRefillData(
          id: 'r3',
          medicineName: 'B',
          quantity: 2,
          unit: 'strips',
          repeatDays: 30,
          nextDueDate: DateTime(2026, 10, 22),
          reminderOffsetDays: 3,
        ),
        ReminderRefillData(
          id: 'later',
          medicineName: 'C',
          quantity: 1,
          unit: 'strip',
          repeatDays: 30,
          nextDueDate: DateTime(2026, 10, 20),
        ),
        ReminderRefillData(
          id: 'delivered',
          medicineName: 'D',
          quantity: 1,
          unit: 'strip',
          repeatDays: 30,
          nextDueDate: DateTime(2026, 10, 1),
          status: 'delivered',
        ),
      ],
    );

    final due = dueRefills(customer, DateTime(2026, 10, 19));
    expect(due.map((refill) => refill.id), ['r0', 'r3']);
  });

  test('eligibility reports noRefills, invalidPhone, and optedOut', () {
    final base = ReminderCustomerData(
      id: 'c1',
      name: 'Ravi',
      phone: '9876543210',
      language: 'en',
      optedOut: false,
      refills: [],
    );
    final due = ReminderRefillData(
      id: 'r1',
      medicineName: 'Telma 40',
      quantity: 1,
      unit: 'strip',
      repeatDays: 30,
      nextDueDate: DateTime(2026, 10, 19),
    );
    final today = DateTime(2026, 10, 19);
    expect(
      isReminderEligible(base, today).reason,
      ReminderIneligibleReason.noRefills,
    );
    expect(
      isReminderEligible(
        ReminderCustomerData(
          id: 'c2',
          name: 'Ravi',
          phone: '123',
          language: 'en',
          optedOut: false,
          refills: [due],
        ),
        today,
      ).reason,
      ReminderIneligibleReason.invalidPhone,
    );
    expect(
      isReminderEligible(
        ReminderCustomerData(
          id: 'c3',
          name: 'Ravi',
          phone: '9876543210',
          language: 'en',
          optedOut: true,
          refills: [due],
        ),
        today,
      ).reason,
      ReminderIneligibleReason.optedOut,
    );
  });

  test('message lists every due medicine with quantity in English and Telugu', () {
    final customer = ReminderCustomerData(
      id: 'c1',
      name: 'Ravi',
      phone: '9876543210',
      language: 'en',
      optedOut: false,
      refills: [],
    );
    final one = ReminderRefillData(
      id: 'r1',
      medicineName: 'Telma 40',
      quantity: 1,
      unit: 'strip',
      repeatDays: 30,
      nextDueDate: DateTime(2026, 10, 19),
    );
    final two = ReminderRefillData(
      id: 'r2',
      medicineName: 'Metformin 500',
      quantity: 2,
      unit: 'strips',
      repeatDays: 30,
      nextDueDate: DateTime(2026, 10, 19),
    );
    final single = buildMessage(customer, [one], 'Shop');
    expect(single, contains('Telma 40 (1 strip)'));
    expect(single, contains('is ready'));
    final several = buildMessage(customer, [one, two], 'Shop');
    expect(several, contains('Telma 40 (1 strip), Metformin 500 (2 strips)'));
    expect(several, contains('are ready'));

    final telugu = ReminderCustomerData(
      id: 'c2',
      name: 'Ravi',
      phone: '9876543210',
      language: 'te',
      optedOut: false,
      refills: [],
    );
    expect(buildMessage(telugu, [one], 'Shop'), contains('Telma 40 (1 strip)'));
    expect(buildMessage(telugu, [one, two], 'Shop'), contains('Metformin 500 (2 strips)'));
    expect(buildMessage(telugu, [], 'Shop'), isNotEmpty);
  });

  test('WhatsApp link percent-encodes Telugu, emoji, ampersand, and hash', () {
    const message = 'నమస్తే 🙏 A&B #1';
    final uri = buildWhatsAppLink('9876543210', message)!;
    expect(uri.toString(), startsWith('https://wa.me/919876543210?text='));
    expect(uri.toString(), contains('%26'));
    expect(uri.toString(), contains('%23'));
    expect(uri.queryParameters['text'], message);
  });

  test('delivery creates the next refill from today plus repeat days', () {
    final refill = ReminderRefillData(
      id: 'r1',
      medicineName: 'Telma 40',
      quantity: 1,
      unit: 'strip',
      repeatDays: 30,
      nextDueDate: DateTime(2026, 10, 1),
    );
    final next = refill.deliveredOn(DateTime(2026, 10, 19));
    expect(next.status, 'active');
    expect(next.nextDueDate, DateTime(2026, 11, 18));
    expect(next.id, 'r1-next');
  });
}
