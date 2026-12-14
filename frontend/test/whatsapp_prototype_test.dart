import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/reminders/bulk_reminder_planner.dart';
import 'package:pharmacy_app/reminders/guided_bulk_sender.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';
import 'package:pharmacy_app/screens/add_customer_screen.dart';
import 'package:pharmacy_app/screens/customers_list_screen.dart';
import 'package:pharmacy_app/screens/refills_due_screen.dart';

const customerJson = <String, dynamic>{
  'id': 'c1',
  'name': 'Ramesh Babu',
  'honorific': true,
  'mobile': '9876543210',
  'mobile_masked': '98xx xx210',
  'whatsapp_same': true,
  'reminder_language': 'en',
  'whatsapp_consent': true,
  'delivers_to_home': false,
  'address': null,
  'landmark': null,
  'notes': null,
  'opening_udhaar_balance': 0,
  'outstanding_balance': 0,
  'archived': false,
};
Map<String, dynamic> refillJson() => {
  'id': 'r1',
  'customer_id': 'c1',
  'customer_name': 'Ramesh Babu',
  'customer_honorific': true,
  'medicine_id': 'm1',
  'medicine_name': 'Telma 40',
  'quantity': 1,
  'unit': 'strip',
  'repeat_days': 30,
  'first_due_date': '2026-01-01',
  'next_due_date': DateTime.now().toIso8601String().substring(0, 10),
  'remind_offset': 0,
  'status': 'active',
  'reminder_send_count': 0,
  'delivery_count': 0,
};
Widget host(Widget child, {bool optedOut = false, bool includeCustomerInSearch = true}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('pharmacy_app/reminder_queue'),
        (_) async => null,
      );
  final c = Map<String, dynamic>.from(customerJson)
    ..['whatsapp_consent'] = !optedOut;
  final client = MockClient((req) async {
    if (req.url.path.endsWith('/customers/c1'))
      return http.Response(jsonEncode(c), 200);
    if (req.url.path.endsWith('/customers'))
      return http.Response(
        jsonEncode({
          'items': includeCustomerInSearch ? [
            {
              'id': 'c1',
              'name': 'Ramesh Babu',
              'honorific': true,
              'mobile_masked': '98xx xx210',
              'reminder_language': 'en',
              'whatsapp_consent': !optedOut,
              'outstanding_balance': 0,
              'refill_status': 'today',
              'medicines': ['Telma 40'],
            },
          ] : [],
          'counts': {'all': 1, 'refill_due': 1, 'owes': 0},
        }),
        200,
      );
    if (req.url.path.endsWith('/refills/due'))
      return http.Response(jsonEncode([refillJson()]), 200);
    if (req.method == 'PATCH' ||
        req.url.path.endsWith('/manual-sent') ||
        req.url.path.endsWith('/delivered') ||
        req.url.path.endsWith('/call'))
      return http.Response(jsonEncode(c), 200);
    return http.Response('{}', 404);
  });
  return AppScope(
    api: ApiClient(
      baseUrl: 'http://test/api/v1',
      headers: const {},
      client: client,
    ),
    strings: AppStrings('en'),
    onLanguageChanged: (_) {},
    child: MaterialApp(home: child),
  );
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('All chip shows customer row and Add customer footer', (t) async {
    await t.pumpWidget(host(const CustomersListScreen()));
    await settle(t);
    await t.tap(find.textContaining('All '));
    await t.pump();
    expect(find.text('Ramesh Babu garu'), findsOneWidget);
    expect(find.text('+ Add customer'), findsOneWidget);
  });
  testWidgets('Due screen shows reminder card and bulk footer only on Due', (t) async {
    await t.pumpWidget(host(const RefillsDueScreen()));
    await settle(t);
    expect(find.text('Telma 40 (1 strip)'), findsOneWidget);
    expect(find.text('Not reminded yet'), findsOneWidget);
    expect(find.text('Send reminders to all (1)'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsOneWidget);
    await t.tap(find.textContaining('This week'));
    await t.pump();
    expect(find.text('Send reminders to all (1)'), findsNothing);
  });
  testWidgets('Add customer validates phone live without medicine fields', (
    t,
  ) async {
    await t.pumpWidget(host(const AddCustomerScreen(), includeCustomerInSearch: false));
    final save = find.byKey(const Key('save-customer'));
    expect(t.widget<FilledButton>(save).onPressed, isNull);
    await t.enterText(find.byKey(const Key('customer-name')), 'Test Customer');
    await t.enterText(find.byKey(const Key('customer-phone')), '5876543210');
    await t.pump();
    expect(find.textContaining('Enter a 10-digit mobile number'), findsOneWidget);
    expect(t.widget<FilledButton>(save).onPressed, isNull);
    await t.enterText(find.byKey(const Key('customer-phone')), '9876543210');
    await t.pump();
      await t.scrollUntilVisible(
        find.byKey(const Key('reminder-language')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    // The reminder language is a dropdown of every Settings language.
    await t.tap(find.byKey(const Key('reminder-language')));
    await t.pumpAndSettle();
    await t.tap(find.text('Hindi (हिन्दी)').last);
    await settle(t);
    expect(find.text('Hindi (हिन्दी)'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('Number is available'),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Number is available'), findsOneWidget);
    expect(t.widget<FilledButton>(save).onPressed, isNotNull);
    expect(find.byKey(const Key('medicine-dropdown')), findsNothing);
    expect(find.text('+ Add this medicine'), findsNothing);
  });
  testWidgets('Opted-out customer has Agrees again action', (t) async {
    await t.pumpWidget(host(const RefillsDueScreen(), optedOut: true));
    await settle(t);
    await t.tap(find.text('Send reminder'));
    await t.pumpAndSettle();
    expect(
      find.textContaining('asked not to get WhatsApp reminders'),
      findsOneWidget,
    );
    expect(find.text('Agrees again'), findsOneWidget);
  });
  testWidgets('Guided screen shows progress preview and WhatsApp action', (
    t,
  ) async {
    final cycle = BulkRefillCycle(
      id: 'r1',
      customerId: 'c1',
      medicineName: 'Telma 40',
      dueDate: DateTime.now(),
    );
    final entry = RecipientEntry(
      customer: const BulkCustomer(
        id: 'c1',
        name: 'Ramesh Babu',
        phone: '9876543210',
        language: 'en',
      ),
      cycles: [cycle],
      medicines: const ['Telma 40'],
      dueDate: DateTime.now(),
    );
    await t.pumpWidget(
      host(
        GuidedSendingScreen(
          entries: [entry],
          api: ApiClient(
            baseUrl: 'http://test/api/v1',
            headers: const {},
            client: MockClient((_) async => http.Response('{}', 200)),
          ),
          settings: const ReminderSettings(shopName: 'Sri Sai Medicals'),
        ),
      ),
    );
    await t.pump();
    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.text('Open WhatsApp'), findsOneWidget);
    expect(
      find.textContaining('Your Telma 40 (1 strip) is ready'),
      findsOneWidget,
    );
  });
  testWidgets('Guided skip opens Did you send these with Confirm and Back', (
    t,
  ) async {
    final cycle = BulkRefillCycle(
      id: 'r1',
      customerId: 'c1',
      medicineName: 'Telma 40',
      dueDate: DateTime.now(),
    );
    final entry = RecipientEntry(
      customer: const BulkCustomer(
        id: 'c1',
        name: 'Ramesh Babu',
        phone: '9876543210',
        language: 'en',
      ),
      cycles: [cycle],
      medicines: const ['Telma 40'],
      dueDate: DateTime.now(),
    );
    await t.pumpWidget(
      host(
        GuidedSendingScreen(
          entries: [entry],
          api: ApiClient(
            baseUrl: 'http://test/api/v1',
            headers: const {},
            client: MockClient((_) async => http.Response('{}', 200)),
          ),
          settings: const ReminderSettings(),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.text('Skip this customer'));
    await t.pumpAndSettle();
    expect(find.text('Did you send these?'), findsOneWidget);
    expect(find.text('Confirm'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);
  });
  testWidgets('Single send confirmation shows sent and not yet actions', (
    t,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (_) async => true);
    await t.pumpWidget(host(const RefillsDueScreen()));
    await settle(t);
    await t.tap(find.text('Send reminder'));
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.text('Did you send it?'), findsOneWidget);
    expect(find.text('Yes, sent'), findsOneWidget);
    expect(find.text('Not yet'), findsOneWidget);
  });
}
