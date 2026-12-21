import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/screens/refills_due_screen.dart';

Widget _host(List<Map<String, dynamic>> refills) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('pharmacy_app/reminder_queue'),
          (call) async => null);
  final client = MockClient((request) async {
    if (request.url.path.endsWith('/refills/due')) {
      return http.Response(jsonEncode(refills), 200,
        headers: {'content-type': 'application/json'});
    }
    if (request.url.path.endsWith('/customers/c1')) {
      return http.Response(jsonEncode({
        'id': 'c1', 'name': 'Ravi', 'honorific': true, 'mobile': '9876543210',
        'mobile_masked': '98\u2022\u2022\u2022 \u2022\u2022210', 'whatsapp_same': true,
        'reminder_language': 'en', 'whatsapp_consent': true, 'delivers_to_home': false,
        'address': null, 'landmark': null, 'notes': null, 'opening_udhaar_balance': 0,
        'outstanding_balance': 0, 'archived': false, 'created_at': '', 'updated_at': '',
      }), 200, headers: {'content-type': 'application/json'});
    }
    return http.Response('{}', 404);
  });
  return AppScope(api: ApiClient(baseUrl: 'http://test/api/v1', headers: const {}, client: client),
    strings: AppStrings('en'), onLanguageChanged: (_) {},
    child: const MaterialApp(home: RefillsDueScreen()));
}

Map<String, dynamic> _refill(String id, String medicine) => {
  'id': id, 'customer_id': 'c1', 'customer_name': 'Ravi', 'customer_honorific': true,
  'medicine_id': id, 'medicine_name': medicine, 'quantity': 1, 'unit': 'strip',
  'repeat_days': 30, 'first_due_date': '2026-09-16',
  'next_due_date': DateTime.now().toIso8601String().substring(0, 10),
  'remind_offset': 0, 'status': 'active', 'reminder_send_count': 0,
  'reminder_last_sent_at': null, 'reminder_next_send_at': null,
  'delivery_count': 0, 'due_status': 'today',
};

void main() {
  testWidgets('due tab shows enabled count and hides button on This week', (tester) async {
    await tester.pumpWidget(_host([_refill('r1', 'A'), _refill('r2', 'B')]));
    await _pumpLoaded(tester);
    expect(find.text('No customers yet'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Retry'), findsNothing);
    expect(find.text('No reminders to send'), findsNothing);
    expect(find.text('Send reminders to all (1)'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.ancestor(
      of: find.text('Send reminders to all (1)'), matching: find.byType(FilledButton)));
    expect(button.onPressed, isNotNull);
    await tester.tap(find.textContaining('This week'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Send reminders to all (1)'), findsNothing);
  });

  testWidgets('a reminder sent today shows Sent today, a light Send again and a main Delivered', (tester) async {
    final sent = _refill('r1', 'Telma 40')
      ..['reminder_send_count'] = 1
      ..['reminder_last_sent_at'] = DateTime.now().toUtc().toIso8601String();
    await tester.pumpWidget(_host([sent]));
    await _pumpLoaded(tester);
    expect(find.byKey(const Key('refill_sent_today')), findsOneWidget);
    expect(find.text('Sent today'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Send again'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Delivered'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Send now'), findsNothing);
  });

  testWidgets('a refill not reminded yet keeps Send reminder as the main button', (tester) async {
    await tester.pumpWidget(_host([_refill('r1', 'Telma 40')]));
    await _pumpLoaded(tester);
    expect(find.text('Sent today'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Send reminder'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Delivered'), findsOneWidget);
  });

  testWidgets('empty due list shows disabled No reminders to send button', (tester) async {
    await tester.pumpWidget(_host([]));
    await _pumpLoaded(tester);
    expect(find.text('No reminders to send'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.ancestor(
      of: find.text('No reminders to send'), matching: find.byType(FilledButton)));
    expect(button.onPressed, isNull);
  });

  testWidgets('cards, buttons and tabs fit a 320 wide phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sent = _refill('r1', 'Thyronorm 50 microgram tablets')
      ..['customer_name'] = 'Venkata Subrahmanyam Chandrasekhar'
      ..['reminder_send_count'] = 1
      ..['reminder_last_sent_at'] = DateTime.now().toUtc().toIso8601String();
    await tester.pumpWidget(_host([sent]));
    await _pumpLoaded(tester);
    expect(tester.takeException(), isNull);
    final again = tester.getSize(find.widgetWithText(OutlinedButton, 'Send again'));
    final done = tester.getSize(find.widgetWithText(FilledButton, 'Delivered'));
    expect(again, done);
  });
}

Future<void> _pumpLoaded(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}
