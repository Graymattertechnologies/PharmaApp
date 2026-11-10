import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/screens/udhaar_screen.dart';

void main() {
  testWidgets('Paid collects part then full payment for the selected customer and retains named history', (tester) async {
    final balances = {'customer-ramesh': 1500.0, 'customer-suresh': 900.0};
    final payments = <Map<String, dynamic>>[];
    final paymentPaths = <String>[];
    final client = MockClient((request) async {
      final uri = request.url;
      if (request.method == 'GET' && uri.path.endsWith('/udhaar')) {
        final items = [
          ('customer-ramesh', 'Ramesh Kumar'),
          ('customer-suresh', 'Suresh Kumar'),
        ].where((entry) => balances[entry.$1]! > 0).map((entry) => {
          'customer_id': entry.$1,
          'customer_name': entry.$2,
          'honorific': false,
          'mobile': null,
          'reminder_language': 'en',
          'whatsapp_consent': false,
          'archived': false,
          'outstanding_balance': balances[entry.$1],
          'pending_since': '2026-10-20',
          'pending_days': 3,
          'created_at': '2026-10-20T00:00:00Z',
        }).toList();
        return _json(200, {
          'items': items,
          'total_outstanding': balances.values.fold<double>(0, (a, b) => a + b),
          'customer_count': items.length,
          'overdue_count': 0,
          'overdue_after_days': 30,
        });
      }
      if (request.method == 'GET' && uri.path.endsWith('/udhaar/payments')) {
        return _json(200, payments);
      }
      if (request.method == 'POST' && uri.path.contains('/udhaar/') && uri.path.endsWith('/payments')) {
        paymentPaths.add(uri.path);
        final customerId = uri.path.split('/').elementAt(uri.path.split('/').length - 2);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final amount = (body['amount'] as num).toDouble();
        final before = balances[customerId]!;
        balances[customerId] = before - amount;
        payments.add({
          'id': 'payment-${payments.length + 1}',
          'customer_id': customerId,
          'customer_name': customerId == 'customer-ramesh' ? 'Ramesh Kumar' : 'Suresh Kumar',
          'amount': amount,
          'transaction_type': 'PAYMENT',
          'payment_kind': amount >= before ? 'FULL_PAYMENT' : 'PART_PAYMENT',
          'payment_mode': body['payment_mode'],
          'date': body['date'],
          'created_at': '2026-10-23T10:30:00Z',
          'note': body['note'],
        });
        return _json(201, {
          'transaction': {
            'id': 'payment-${payments.length}',
            'customer_id': customerId,
            'amount': amount,
            'transaction_type': 'PAYMENT',
            'payment_mode': body['payment_mode'],
            'date': body['date'],
            'created_at': '2026-10-23T10:30:00Z',
            'note': body['note'],
          },
          'outstanding_balance': balances[customerId],
        });
      }
      return _json(404, {'detail': 'unexpected test request'});
    });
    final api = ApiClient(
      baseUrl: 'http://localhost/api/v1',
      headers: const {'X-Store-Id': 's1', 'X-Store-Role': 'owner'},
      client: client,
    );

    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        api: api,
        strings: AppStrings('en'),
        onLanguageChanged: (_) {},
        child: const UdhaarScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Ramesh Kumar'), findsOneWidget);
    expect(find.text('Outstanding: ₹1,500'), findsOneWidget);
    expect(find.text('Suresh Kumar'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Paid').first);
    await tester.pumpAndSettle();
    expect(find.text('Customer: Ramesh Kumar'), findsOneWidget);
    expect(find.text('Outstanding: ₹1,500'), findsNWidgets(2));

    await tester.enterText(find.byType(TextField).first, '1500');
    await tester.pump();
    await tester.tap(find.text('Collect ₹1,500'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Part payment must be less'), findsOneWidget);
    expect(paymentPaths, isEmpty);

    await tester.enterText(find.byType(TextField).first, '500');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UPI').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collect ₹500'));
    await tester.pumpAndSettle();

    expect(paymentPaths.single, contains('/customer-ramesh/payments'));
    expect(balances['customer-ramesh'], 1000);
    expect(balances['customer-suresh'], 900);
    expect(find.text('Ramesh Kumar'), findsOneWidget);
    expect(find.text('Outstanding: ₹1,000'), findsOneWidget);
    expect(find.text('Payment collected for Ramesh Kumar'), findsOneWidget);
    expect(payments.first['payment_mode'], 'upi');

    await tester.tap(find.widgetWithText(FilledButton, 'Paid').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full Payment'));
    await tester.pumpAndSettle();
    expect(find.text('Full Payment: ₹1,000'), findsOneWidget);
    await tester.tap(find.text('Collect ₹1,000'));
    await tester.pumpAndSettle();

    expect(paymentPaths.last, contains('/customer-ramesh/payments'));
    expect(balances['customer-ramesh'], 0);
    expect(balances['customer-suresh'], 900);
    expect(find.text('Ramesh Kumar'), findsNothing);
    expect(find.text('Payment collected for Ramesh Kumar'), findsOneWidget);
    expect(payments.last['payment_mode'], 'cash');

    payments.insert(0, {
      'id': 'legacy-payment',
      'customer_id': 'customer-suresh',
      'customer_name': 'Suresh Kumar',
      'amount': 100,
      'transaction_type': 'PAYMENT',
      'payment_kind': 'PART_PAYMENT',
      'payment_mode': null,
      'date': '2026-10-22',
      'created_at': '2026-10-22T08:00:00Z',
      'note': null,
    });
    await tester.tap(find.text('Collection History'));
    await tester.pumpAndSettle();
    expect(find.text('Ramesh Kumar'), findsNWidgets(2));
    expect(find.text('Suresh Kumar'), findsOneWidget);
    expect(find.textContaining('Part Payment'), findsNWidgets(2));
    expect(find.textContaining('Full Payment'), findsOneWidget);
    expect(find.textContaining('UPI'), findsOneWidget);
    expect(find.textContaining('Cash'), findsOneWidget);
    expect(find.textContaining('—'), findsOneWidget);
    expect(find.textContaining('23 Oct 2026'), findsNWidgets(2));
    expect(payments.map((row) => row['customer_name']).toSet(), {'Ramesh Kumar', 'Suresh Kumar'});
  });
}

http.Response _json(int statusCode, Object body) => http.Response(
      jsonEncode(body),
      statusCode,
      headers: const {'content-type': 'application/json'},
    );
