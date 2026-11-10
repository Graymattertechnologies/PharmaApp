import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/screens/udhaar_screen.dart';

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json'},
);

Map<String, dynamic> _customer({
  required String id,
  required int pendingDays,
  required double balance,
  bool consent = true,
  String? phone = '9876543210',
}) => {
  'customer_id': id,
  'customer_name': 'Reminder Test Customer',
  'honorific': true,
  'mobile': phone,
  'reminder_language': 'en',
  'whatsapp_consent': consent,
  'archived': false,
  'outstanding_balance': balance,
  'pending_since': '2026-10-08',
  'pending_days': pendingDays,
  'created_at': '2026-10-08T00:00:00Z',
};

void main() {
  Future<void> pumpBook(
    WidgetTester tester, {
    required Map<String, dynamic> customer,
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('pharmacy_app/reminder_queue'),
          (_) async => null,
        );
    final mock = MockClient((request) async {
      // debugPrint('udhaar mock: ${request.method} ${request.url.path}');
      // Keep the detail endpoint explicit so the list fallback cannot mask it.
      if (request.method == 'GET' && request.url.path.endsWith('/udhaar/reminders/status')) {
        return _json(200, {'items': []});
      }
      if (request.method == 'GET' && request.url.path.endsWith('/udhaar/payments')) {
        return _json(200, []);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/udhaar')) {
        final balance = (customer['outstanding_balance'] as num).toDouble();
        final activeItems = balance > 0 ? [customer] : <Map<String, dynamic>>[];
        return _json(200, {
          'items': activeItems,
          'total_outstanding': activeItems.fold<double>(0, (sum, row) => sum + (row['outstanding_balance'] as num).toDouble()),
          'customer_count': activeItems.length,
          'overdue_count': 0,
          'overdue_after_days': 30,
        });
      }
      if (request.method == 'GET' &&
          request.url.path.contains('/udhaar/') &&
          !request.url.path.endsWith('/udhaar/reminders/status') &&
          !request.url.path.endsWith('/udhaar/payments')) {
        final balance = (customer['outstanding_balance'] as num).toDouble();
        return _json(200, {
          'customer': customer,
          'outstanding_balance': balance,
          'transactions': [],
        });
      }
      return _json(404, {'detail': 'not found'});
    });
    final api = ApiClient(
      baseUrl: 'http://localhost/api/v1',
      headers: const {'X-Store-Id': 's1', 'X-Store-Role': 'owner'},
      client: mock,
    );
    await tester.pumpWidget(AppScope(
        api: api,
        strings: AppStrings('en'),
        onLanguageChanged: (_) {},
        child: const MaterialApp(home: UdhaarScreen()),
      ));
    await tester.pumpAndSettle();
  }

  testWidgets('bulk button shows eligible count above navigation and disables at zero', (tester) async {
    await pumpBook(tester, customer: _customer(id: 'customer-1', pendingDays: 15, balance: 500));
    final buttonFinder = find.widgetWithText(FilledButton, 'Send reminders to all overdue (1)');
    expect(buttonFinder, findsOneWidget);
    final button = tester.widget<FilledButton>(buttonFinder);
    expect(button.onPressed, isNotNull);
    expect(tester.getTopLeft(buttonFinder).dy, lessThan(tester.getTopLeft(find.text('Udhaar')).dy));

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpBook(tester, customer: _customer(id: 'customer-2', pendingDays: 14, balance: 500));
    final disabledFinder = find.widgetWithText(FilledButton, 'No reminders to send');
    expect(disabledFinder, findsOneWidget);
    expect(tester.widget<FilledButton>(disabledFinder).onPressed, isNull);
  });

  testWidgets('customer detail puts Record payment before Remind on WhatsApp', (tester) async {
    await pumpBook(tester, customer: _customer(id: 'customer-detail', pendingDays: 15, balance: 500));
    await tester.tap(find.text('Reminder Test Customer').first);
    await tester.pumpAndSettle();
    // debugDumpApp();

    final record = find.text('Record payment');
    final remind = find.text('Remind on WhatsApp');
    expect(record, findsOneWidget);
    expect(remind, findsOneWidget);
    expect(tester.getTopLeft(record).dx, lessThan(tester.getTopLeft(remind).dx));
    expect(tester.getTopLeft(record).dy, closeTo(tester.getTopLeft(remind).dy, 1));
  });
}
