import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/reminders/message_contracts.dart';
import 'package:pharmacy_app/reminders/reminder_engine.dart';

void main() {
  test('notification summary counts unread replies and failures', () {
    final center = ReminderNotificationCenter.instance;
    center.add(ReminderAlert(id: 'summary-reply', refId: 'r', title: 'Reply', body: 'Review',
      createdAt: DateTime(2026), kind: 'reply_received'));
    center.add(ReminderAlert(id: 'summary-failure', refId: 'r', title: 'Failed', body: 'Retry',
      createdAt: DateTime(2026), kind: 'send_failed'));
    center.add(ReminderAlert(id: 'summary-read', refId: 'r', title: 'Reply', body: 'Review',
      createdAt: DateTime(2026), kind: 'reply_received'));
    center.markRead('summary-read', DateTime(2026));
    final summary = NotificationSummary.getSummary('s1');
    expect(summary.unreadReplies, 1);
    expect(summary.failedMessages, 1);
    expect(summary.accountProblem, isFalse);
  });
}
