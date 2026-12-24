import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/data/api_client.dart';
import 'package:pharmacy_app/features/dashboard/screens/summary_screen.dart';
import 'package:pharmacy_app/features/supplier_ledger/screens/central_supplier_ledger_screen.dart';
import 'package:pharmacy_app/features/supplier_ledger/services/supplier_ledger_api.dart';
import 'package:pharmacy_app/screens/admin_history_screen.dart';

String _today() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime(now.year, now.month, now.day).toIso8601String().substring(0, 10);
}

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// A dashboard server whose day starts live and becomes confirmed.
class _SummaryServer {
  _SummaryServer({this.expired = 0});

  final int? expired;
  bool confirmed = false;
  Map<String, dynamic>? posted;

  Map<String, dynamic> get _day => {
        'summary_date': _today(),
        'confirmed': confirmed,
        'live': !confirmed,
        'confirmed_at': confirmed ? DateTime.now().toUtc().toIso8601String() : null,
        'total_sales_paise': 125050,
        'total_purchases_paise': 40000,
        'udhaar_collected_paise': 0,
        'udhaar_issued_paise': 2500,
        'expired_stock_value_paise': expired,
        'low_stock_sku_count': 3,
      };

  late final client = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/reports/trend')) {
      return _json({'points': [{'summary_date': _today()}]});
    }
    if (path.endsWith('/reports/stock-now')) return _json({'available': false});
    if (path.endsWith('/reports/daily-summary')) return _json(_day);
    if (path.endsWith('/reports/confirm-summary') && request.method == 'POST') {
      posted = jsonDecode(request.body) as Map<String, dynamic>;
      confirmed = true;
      return _json(_day);
    }
    return http.Response('not found', 404);
  });
}

Future<void> _pumpSummary(WidgetTester tester, _SummaryServer server, {bool owner = true}) async {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: SummaryScreen(
      apiClient: ApiClient(client: server.client),
      storeId: 'shop-1',
      canConfirm: owner,
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group("Confirm today's figures", () {
    testWidgets('the owner confirms the live figures shown', (tester) async {
      final server = _SummaryServer();
      await _pumpSummary(tester, server);

      await tester.tap(find.byKey(const Key('summary_confirm')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sales ₹1,250.50 and purchases ₹400'), findsOneWidget);
      await tester.tap(find.byKey(const Key('summary_confirm_ok')));
      await tester.pumpAndSettle();

      expect(server.posted, {
        'total_sales_paise': 125050,
        'total_purchases_paise': 40000,
        'udhaar_collected_paise': 0,
        'udhaar_issued_paise': 2500,
        'expired_stock_value_paise': 0,
        'low_stock_sku_count': 3,
      });
      // Confirmed: the button is gone and the day says so.
      expect(find.byKey(const Key('summary_confirm')), findsNothing);
      expect(find.textContaining('Report confirmed'), findsOneWidget);
    });

    testWidgets('staff do not see the button', (tester) async {
      await _pumpSummary(tester, _SummaryServer(), owner: false);
      expect(find.byKey(const Key('summary_confirm')), findsNothing);
    });

    testWidgets('a day with an unknown figure cannot be confirmed', (tester) async {
      await _pumpSummary(tester, _SummaryServer(expired: null));
      final button = tester.widget<FilledButton>(find.byKey(const Key('summary_confirm')));
      expect(button.onPressed, isNull);
      expect(find.textContaining('cannot be confirmed'), findsOneWidget);
    });
  });

  testWidgets('Supplier ledger: the Advances report lists who holds an advance', (tester) async {
    final calls = <String>[];
    final client = MockClient((request) async {
      calls.add(request.url.path);
      final path = request.url.path;
      if (path.endsWith('/reports/advances')) {
        return _json({
          'store_id': 's', 'filter': 'advance', 'supplier_count': 2,
          'total_purchases': 0, 'total_payments': 0, 'total_gross_outstanding': 0,
          'total_available_advance': 1500, 'total_net_payable': 0, 'total_overdue': 0,
          'suppliers': [
            {'supplier_id': 'a', 'supplier_name': 'Small Agencies', 'available_advance': 500},
            {'supplier_id': 'b', 'supplier_name': 'Big Traders', 'available_advance': 1000,
             'gross_outstanding_payable': 200},
          ],
        });
      }
      if (path.endsWith('/reports/overdue')) return _json([]);
      if (path.endsWith('/reports/outstanding-invoices')) return _json([]);
      return _json({
        'store_id': 's', 'filter': 'all', 'supplier_count': 0, 'total_purchases': 0,
        'total_payments': 0, 'total_gross_outstanding': 0, 'total_available_advance': 0,
        'total_net_payable': 0, 'total_overdue': 0, 'suppliers': [],
      });
    });
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: CentralSupplierLedgerScreen(api: SupplierLedgerApi(client: client, baseUrl: 'http://x')),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reports & Statements'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ledger_report_1')));
    await tester.pumpAndSettle();
    expect(calls.last, '/api/supplier-ledger/reports/overdue');
    expect(find.text('No supplier bills are past their due date.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ledger_report_3')));
    await tester.pumpAndSettle();
    expect(calls.last, '/api/supplier-ledger/reports/advances');
    expect(find.text('2 suppliers hold ₹1500.00 in advance'), findsOneWidget);
    // Biggest advance first.
    expect(
      tester.getTopLeft(find.text('Big Traders')).dy,
      lessThan(tester.getTopLeft(find.text('Small Agencies')).dy),
    );
    expect(find.text('Still owed on bills: ₹200.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Activity history', () {
    http.Client server({String? lastAction}) => MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/admin/shops')) {
            return _json({'items': [{'_id': 'shop-123456789', 'shopName': 'Sri Sai Medicals'}]});
          }
          if (path.endsWith('/audit')) {
            final action = request.url.queryParameters['action'];
            final items = [
              // The same owner twice, and a user id shorter than 10 characters.
              {'actorUserId': 'owner-aaaaaaaaaaaa', 'actorRole': 'SHOP_OWNER', 'action': 'auth.login',
               'storeId': 'shop-123456789', 'result': 'SUCCESS', 'createdAt': '2026-12-21T10:30:00.000Z'},
              {'actorUserId': 'owner-aaaaaaaaaaaa', 'actorRole': 'SHOP_OWNER', 'action': 'owner.bill.create',
               'storeId': 'shop-123456789', 'result': 'SUCCESS', 'createdAt': '2026-12-21T10:31:00.000Z'},
              {'actorUserId': 'adm', 'actorRole': 'SUPER_ADMIN', 'action': 'admin.shops.status',
               'result': 'DENIED', 'createdAt': '2026-12-21T09:00:00.000Z'},
            ].where((i) => action == null || i['action'] == action).toList();
            return _json({'count': items.length, 'items': items});
          }
          return http.Response('not found', 404);
        });

    testWidgets('shows plain words, shop names and filters without crashing', (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: AdminHistoryScreen(client: server())));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Signed in'), findsOneWidget);
      expect(find.text('Saved a bill'), findsOneWidget);
      expect(find.text('Changed a shop status'), findsOneWidget);
      expect(find.textContaining('Sri Sai Medicals'), findsNWidgets(2));
      expect(find.text('Refused'), findsOneWidget);

      // Each person once in the Who filter.
      await tester.tap(find.byKey(const Key('history_user')));
      await tester.pumpAndSettle();
      expect(find.text('Shop owner · Sri Sai Medicals'), findsWidgets);
      expect(find.text('Super Admin · adm'), findsWidgets);
      await tester.tap(find.text('Everyone').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('history_action')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Saved a bill').last);
      await tester.pumpAndSettle();
      expect(find.text('Signed in'), findsNothing);
      expect(find.text('1 entries'), findsOneWidget);
    });
  });
}
