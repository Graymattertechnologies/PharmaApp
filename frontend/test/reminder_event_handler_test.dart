import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/reminders/reminder_event_handler.dart';

void main() {
  test('delivery states only move forward and duplicate events are ignored', () {
    final handler = ReminderEventHandler(strings: AppStrings('en'),
      onCycleStateChanged: (_, _) {}, onCustomerOptOut: (_) {});
    expect(handler.onRefillMessageEvent(cycleId: 'cycle-status', type: 'read', payload: {'eventId': 'read-1'}), isTrue);
    expect(handler.statusFor('cycle-status'), 'read');
    expect(handler.onRefillMessageEvent(cycleId: 'cycle-status', type: 'delivered', payload: {'eventId': 'delivered-1'}), isTrue);
    expect(handler.statusFor('cycle-status'), 'read');
    expect(handler.onRefillMessageEvent(cycleId: 'cycle-status', type: 'delivered', payload: {'eventId': 'delivered-1'}), isFalse);
  });

  test('reply maps refill state, stops reminders, and processes STOP opt out', () {
    final changes = <String>[];
    final optedOut = <String>[];
    final handler = ReminderEventHandler(strings: AppStrings('en'),
      onCycleStateChanged: (cycle, state) => changes.add('$cycle:$state'),
      onCustomerOptOut: optedOut.add);
    handler.onRefillMessageEvent(cycleId: 'cycle-reply', type: 'reply',
      customerId: 'customer-test', payload: {'eventId': 'pickup', 'reply': ' pickup_today '});
    handler.onRefillMessageEvent(cycleId: 'cycle-stop', type: 'reply',
      customerId: 'customer-test', payload: {'eventId': 'stop', 'reply': ' STOP '});
    expect(changes, ['cycle-reply:pickup_today']);
    expect(handler.autoStoppedCycles, containsAll(['cycle-reply', 'cycle-stop']));
    expect(optedOut, ['customer-test']);
  });

  test('failed event creates a notification', () {
    final handler = ReminderEventHandler(strings: AppStrings('en'),
      onCycleStateChanged: (_, _) {}, onCustomerOptOut: (_) {});
    expect(handler.onRefillMessageEvent(cycleId: 'cycle-failed', type: 'failed',
      payload: {'eventId': 'failed-1'}), isTrue);
    expect(handler.statusFor('cycle-failed'), 'failed');
  });
}
