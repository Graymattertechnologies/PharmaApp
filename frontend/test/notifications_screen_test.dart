import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/reminders/reminder_engine.dart';
import 'package:pharmacy_app/screens/notifications_screen.dart';
import 'package:pharmacy_app/widgets/pharmacy_bottom_navigation.dart';

void main() {
  testWidgets('notification actions follow due, reply, and failed routes', (tester) async {
    final now = DateTime(2026, 10, 19, 10);
    final center = ReminderNotificationCenter.instance;
    center.add(ReminderAlert(
      id: 'screen11-due',
      refId: 'screen11-refill-due',
      title: 'Reminder due',
      body: 'Tap to send',
      createdAt: now,
      kind: 'reminder_due',
    ));
    center.add(ReminderAlert(
      id: 'screen11-reply',
      refId: 'screen11-refill-reply',
      title: 'Reply received',
      body: 'Tap to review the refill',
      createdAt: now.add(const Duration(seconds: 1)),
      kind: 'reply_received',
    ));
    center.add(ReminderAlert(
      id: 'screen11-failed',
      refId: 'screen11-refill-failed',
      title: 'Reminder failed',
      body: 'Invalid phone number',
      createdAt: now.add(const Duration(seconds: 2)),
      kind: 'send_failed',
    ));

    final actions = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: NotificationsScreen(
        strings: AppStrings('en'),
        onOpenDue: (id) => actions.add('due:$id'),
        onOpenCustomer: (id) => actions.add('customer:$id'),
        onFixNumber: (id) => actions.add('fix:$id'),
        onCall: (id) => actions.add('call:$id'),
      ),
    ));

    expect(find.text('Open Refills due'), findsOneWidget);
    expect(find.text('Fix number'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    expect(find.byType(PharmacyBottomNavigation), findsOneWidget);

    await tester.tap(find.text('Open Refills due'));
    await tester.pump();
    expect(actions, contains('due:screen11-refill-due'));

    await tester.tap(find.text('Fix number'));
    await tester.pump();
    await tester.tap(find.text('Call'));
    await tester.pump();
    expect(actions, contains('fix:screen11-refill-failed'));
    expect(actions, contains('call:screen11-refill-failed'));

    await tester.tap(find.text('Reply received'));
    await tester.pump();
    expect(actions, contains('customer:screen11-refill-reply'));
  });
}
