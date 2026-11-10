import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/reminders/bulk_reminder_planner.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

void main() {
  final now = DateTime(2026, 10, 16, 10);
  final settings = ReminderSettings();
  BulkCustomer customer(String id, {String phone = '9876543210', bool optedOut = false}) =>
      BulkCustomer(id: id, name: id, phone: phone, language: 'en', optedOut: optedOut);
  BulkRefillCycle cycle(String id, String customerId, {String status = 'active', int count = 0,
    DateTime? last, int offset = 0, int dueDay = 16, String medicine = 'Medicine'}) =>
      BulkRefillCycle(id: id, customerId: customerId, medicineName: medicine,
        dueDate: DateTime(2026, 10, dueDay), status: status, reminderCount: count,
        lastReminderAt: last, remindOffset: offset);
  String reason(BulkRefillCycle item, BulkCustomer customer) =>
      BulkReminderPlanner.plan([item], {customer.id: customer}, settings, now).skipped.single.reason;

  test('reports every skip reason', () {
    expect(reason(cycle('1', 'a'), customer('a', phone: 'bad')), 'invalidPhone');
    expect(reason(cycle('2', 'b'), customer('b', optedOut: true)), 'optedOut');
    expect(reason(cycle('3', 'c', last: now.subtract(const Duration(hours: 2))), customer('c')), 'recentlyReminded');
    expect(reason(cycle('4', 'd', count: 5), customer('d')), 'maxReached');
    expect(reason(cycle('5', 'e', status: 'delivered'), customer('e')), 'delivered');
    expect(reason(cycle('6', 'f', status: 'paused'), customer('f')), 'paused');
    expect(reason(cycle('7', 'g', status: 'stopped'), customer('g')), 'paused');
  });

  test('merges multiple medicines into one recipient', () {
    final result = BulkReminderPlanner.plan([
      cycle('1', 'a', medicine: 'A'), cycle('2', 'a', medicine: 'B'),
    ], {'a': customer('a')}, settings, now);
    expect(result.recipients, hasLength(1));
    expect(result.recipients.single.medicines, [
      'A (1 strip)',
      'B (1 strip)',
    ]);
    expect(result.recipients.single.cycles, hasLength(2));
  });

  test('sorts most overdue first, then due today by customer name', () {
    final result = BulkReminderPlanner.plan([
      cycle('today-b', 'B'), cycle('late-one', 'Late', dueDay: 15),
      cycle('late-many', 'Earlier', dueDay: 13), cycle('today-a', 'A'),
    ], {'A': customer('A'), 'B': customer('B'), 'Earlier': customer('Earlier'),
      'Late': customer('Late')}, settings, now);
    expect(result.recipients.map((e) => e.customer.name), ['Earlier', 'Late', 'A', 'B']);
  });

  test('includes cycles within the configured remind offset', () {
    final result = BulkReminderPlanner.plan([cycle('1', 'a', dueDay: 19, offset: 3)],
        {'a': customer('a')}, settings, now);
    expect(result.recipients, hasLength(1));
  });

  test('a customer saved without refills is noRefills and is absent from bulk count', () {
    const customer = ReminderCustomerData(
      id: 'new-customer',
      name: 'New customer',
      phone: '9876543210',
      language: 'en',
      optedOut: false,
      refills: [],
    );
    expect(isReminderEligible(customer, now).reason, ReminderIneligibleReason.noRefills);
    final plan = BulkReminderPlanner.plan(const [], const {}, settings, now);
    expect(plan.recipients, isEmpty);
  });
}
