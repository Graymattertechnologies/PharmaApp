import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/reminders/bulk_reminder_planner.dart';
import 'package:pharmacy_app/reminders/reminder_engine.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

void main() {
  final customer = BulkCustomer(id: 'c1', name: 'Test', phone: '9876543210', language: 'en');
  final cycle = BulkRefillCycle(id: 'r1', customerId: 'c1', medicineName: 'M',
    dueDate: DateTime(2026, 10, 16));
  test('findDue raises one alert per due cycle and honors opt out', () {
    final due = ReminderEngine.findDue(now: DateTime.utc(2026, 10, 16, 8),
      cycles: [cycle], customers: {'c1': customer}, settings: const ReminderSettings());
    expect(due, hasLength(1));
    expect(due.single.id, 'r1-1');
    expect(ReminderEngine.findDue(now: DateTime.utc(2026, 10, 16, 8),
      cycles: [cycle], customers: {'c1': customer}, settings: const ReminderSettings(),
      consents: const {'c1': 'opted_out'}), isEmpty);
  });

  test('quiet hours block alerts', () {
    final alerts = ReminderEngine.findDue(now: DateTime.utc(2026, 10, 16, 16),
      cycles: [cycle], customers: {'c1': customer}, settings: const ReminderSettings());
    expect(alerts, isEmpty);
  });

  test('findDue honors a three-day reminder offset', () {
    final beforeDue = BulkRefillCycle(id: 'r-before', customerId: 'c1',
      medicineName: 'M', dueDate: DateTime(2026, 10, 19), remindOffset: 3);
    final alerts = ReminderEngine.findDue(now: DateTime.utc(2026, 10, 16, 8),
      cycles: [beforeDue], customers: {'c1': customer}, settings: const ReminderSettings());
    expect(alerts, hasLength(1));
  });

  test('notification center ignores duplicates and marks read', () {
    final center = ReminderNotificationCenter.instance;
    final alert = ReminderAlert(id: 'dedupe-test', refId: 'r1', title: 'Reminder',
      body: 'Tap', createdAt: DateTime(2026));
    expect(center.add(alert), isTrue);
    expect(center.add(alert), isFalse);
    center.markRead(alert.id, DateTime(2026, 10, 16));
    expect(center.unreadCount, 0);
  });
}
