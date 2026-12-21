import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/modules/whatsapp_notifications/module.dart';

Widget _host(Widget home) => AppScope(
  api: ApiClient(
    baseUrl: 'http://test/api/v1',
    headers: const {},
    client: MockClient((_) async => http.Response(
      '[]',
      200,
      headers: {'content-type': 'application/json'},
    )),
  ),
  strings: AppStrings('en'),
  onLanguageChanged: (_) {},
  child: MaterialApp(home: home),
);

void _prepare(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('pharmacy_app/reminder_queue'),
        (call) async => null,
      );
}

void main() {
  testWidgets('settings fit a small phone and save what was typed', (
    tester,
  ) async {
    _prepare(tester);
    await tester.pumpWidget(_host(const ReminderSettingsScreen()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Neither changed anything, so they are not offered.
    expect(find.text('Default language'), findsNothing);
    expect(find.text('Sending mode'), findsNothing);

    final shop = find.widgetWithText(TextField, 'Shop name');
    await tester.ensureVisible(shop);
    await tester.enterText(shop, 'My Medicals');
    await tester.tap(find.text('Save settings'));
    await tester.pumpAndSettle();
    expect(ReminderSettingsStore.instance.current.shopName, 'My Medicals');
    expect(ReminderSettingsStore.instance.current.maxRemindersPerCycle, 5);

    final start = find.byKey(const Key('reminder_time_start'));
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
  });

  testWidgets('Open Refills due on the Alerts tab goes to Refills Due', (
    tester,
  ) async {
    _prepare(tester);
    ReminderNotificationCenter.instance.add(ReminderAlert(
      id: 'tab-due',
      refId: 'r1',
      title: 'Reminder due for Ravi garu',
      body: 'Tap to send',
      createdAt: DateTime.now(),
      kind: 'reminder_due',
    ));
    await tester.pumpWidget(_host(const WhatsappNotificationsScreen()));
    await tester.pumpAndSettle();
    int tab() =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    expect(tab(), 1);
    await tester.tap(find.text('Open Refills due'));
    await tester.pumpAndSettle();
    expect(tab(), 0);
    expect(tester.takeException(), isNull);
  });
}
