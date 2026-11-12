import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/modules/customer_order_notifications/customer_order_scope.dart';
import 'package:pharmacy_app/modules/customer_order_notifications/data/special_orders_api.dart';
import 'package:pharmacy_app/modules/customer_order_notifications/screens/special_orders_list_screen.dart';
import 'package:pharmacy_app/modules/customer_order_notifications/theme.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

http.Response _json(int status, Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Small in-memory stand-in for the backend special-orders + customers API.
class _FakeBackend {
  final orders = <String, Map<String, dynamic>>{};
  final messages = <Map<String, dynamic>>[];
  final recorded = <Map<String, dynamic>>[];
  final recordKeys = <String?>[];
  final itemPatches = <Map<String, dynamic>>[];

  _FakeBackend() {
    orders['o1'] = {
      'id': 'o1',
      'store_id': 's1',
      'customer_id': 'c1',
      'status': 'ordered',
      'po_ref': 'PO-7',
      'note': 'Keep aside',
      'created_by': 'pharmacist-1',
      'created_at': '2026-11-11T10:00:00Z',
      'updated_at': '2026-11-11T10:00:00Z',
      'items': [
        {
          'id': 'i1',
          'medicine_id': 'm-dolo',
          'medicine_name': 'Dolo 650',
          'quantity': 2,
          'unit': 'strip',
          'status': 'ordered',
          'eta_days': null,
          'expected_date': null,
          'delay_note': null,
        },
      ],
      'last_message_kind': null,
      'last_message_at': null,
    };
  }

  Map<String, dynamic> _customer() => {
    'id': 'c1',
    'name': 'Lakshmi',
    'honorific': true,
    'mobile_masked': '98•••••210',
    'mobile': '9876543210',
    'whatsapp_same': true,
    'reminder_language': 'en',
    'whatsapp_consent': true,
    'delivers_to_home': false,
    'opening_udhaar_balance': 0,
    'outstanding_balance': 0,
    'archived': false,
    'created_at': '2026-11-01T00:00:00Z',
    'updated_at': '2026-11-01T00:00:00Z',
  };

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    final order = orders['o1']!;
    if (request.method == 'GET' && path.endsWith('/stores/s1/customers')) {
      return _json(200, {
        'items': [
          {..._customer(), 'next_due_date': null, 'refill_status': 'none', 'medicines': <String>[]},
        ],
        'counts': {'all': 1},
      });
    }
    if (request.method == 'GET' && path.endsWith('/stores/s1/customers/c1')) return _json(200, _customer());
    if (request.method == 'GET' && path.endsWith('/stores/s1/special-orders')) {
      return _json(200, {'items': orders.values.toList()});
    }
    if (request.method == 'GET' && path.endsWith('/special-orders/o1')) return _json(200, order);
    if (request.method == 'GET' && path.endsWith('/special-orders/o1/messages')) {
      return _json(200, {'items': messages.reversed.toList()});
    }
    if (request.method == 'GET' && path.contains('/messages/') && path.endsWith('/preview')) {
      final kind = path.split('/').reversed.elementAt(1);
      final items = order['items'] as List;
      final hasEta = items.any((i) => (i as Map)['eta_days'] != null);
      final blocked = kind == 'eta_update' && !hasEta ? 'NO_ETA_SET' : null;
      return _json(200, {
        'kind': kind,
        'language': request.url.queryParameters['language'] ?? 'en',
        'text': 'Namaste Lakshmi garu,\n- Dolo 650 × 2 strip\n\n— Sri Sai Medicals',
        'recipient_mobile': '9876543210',
        'can_send': blocked == null,
        'blocked_reason': blocked,
      });
    }
    if (request.method == 'PATCH' && path.endsWith('/items/i1')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final item = (order['items'] as List).first as Map<String, dynamic>;
      itemPatches.add(body);
      item.addAll(body);
      if (body.containsKey('eta_days')) item['expected_date'] = body['eta_days'] == null ? null : '2026-11-14';
      return _json(200, item);
    }
    if (request.method == 'POST' && path.endsWith('/special-orders/o1/messages')) {
      final body = jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;
      recorded.add(body);
      recordKeys.add(request.headers['Idempotency-Key']);
      final message = {
        'id': 'm${messages.length + 1}',
        'order_id': 'o1',
        'customer_id': 'c1',
        'kind': body['kind'],
        'language': body['language'],
        'message': body['text'],
        'channel': 'whatsapp_click_to_chat',
        'status': 'sent_manual',
        'sent_by': 'pharmacist-1',
        'sent_at': '2026-11-11T10:30:00Z',
      };
      messages.add(message);
      order['last_message_kind'] = body['kind'];
      if (body['kind'] == 'eta_update') order['status'] = 'eta_shared';
      return _json(201, message);
    }
    return _json(404, {'detail': 'Not found in fake: ${request.method} $path', 'code': 'NOT_FOUND'});
  }
}

Future<({_FakeBackend backend, List<String> opened})> _pump(WidgetTester tester) async {
  // Tall phone-sized viewport so every section of the detail screen is on screen.
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.5;
  addTearDown(tester.view.reset);
  // Device in dark mode: the module follows the device theme on every screen, like Module 12.
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  final backend = _FakeBackend();
  final client = MockClient(backend.handle);
  final opened = <String>[];
  final appApi = ApiClient(baseUrl: 'http://api.test/api/v1', headers: const {'X-Store-Role': 'owner'}, client: client);
  await tester.pumpWidget(
    AppScope(
      api: appApi,
      strings: AppStrings('en'),
      onLanguageChanged: (_) {},
      child: MaterialApp(
        home: CustomerOrderScope(
          orders: SpecialOrdersApi.fromApiClient(appApi, client: client),
          storeId: 's1',
          openWhatsApp: (phone, message) async {
            opened.add('$phone|$message');
            return WhatsAppOpenResult.opened;
          },
          child: const OrderThemed(child: SpecialOrdersListScreen()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (backend: backend, opened: opened);
}

void main() {
  testWidgets('list shows the order with customer name, status and dark module theme', (tester) async {
    await _pump(tester);
    expect(find.text('Customer orders'), findsOneWidget);
    expect(find.text('Lakshmi'), findsOneWidget);
    expect(find.text('Dolo 650'), findsOneWidget);
    expect(find.textContaining('PO: PO-7'), findsOneWidget);
    final theme = Theme.of(tester.element(find.text('Lakshmi')));
    expect(theme.brightness, Brightness.dark);
    expect(theme.extension<OrderStatusColors>(), OrderStatusColors.dark);
  });

  testWidgets('ETA update is blocked until an ETA is set, then the edited message is recorded', (tester) async {
    final env = await _pump(tester);
    await tester.tap(find.byKey(const Key('special_order_card_o1')));
    await tester.pumpAndSettle();
    expect(find.text('Order details'), findsOneWidget);
    expect(find.text('No ETA yet'), findsOneWidget);
    // Theme carried into the pushed route.
    expect(Theme.of(tester.element(find.text('Order details'))).brightness, Brightness.dark);

    // Blocked: no ETA on any medicine yet.
    await tester.tap(find.byKey(const Key('special_order_notify_eta_update')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('special_order_blocked_banner')), findsOneWidget);
    expect(find.text('Set an ETA or mark a medicine as Delayed first.'), findsOneWidget);
    final openButton = tester.widget<ButtonStyleButton>(find.byKey(const Key('special_order_open_whatsapp')));
    expect(openButton.onPressed, isNull);
    Navigator.of(tester.element(find.byKey(const Key('special_order_blocked_banner')))).pop();
    await tester.pumpAndSettle();

    // Set ETA = 3 days on Dolo 650.
    // The "Edit status" button opens the medicine editor.
    expect(find.text('Edit status'), findsOneWidget);
    await tester.tap(find.byKey(const Key('special_order_item_edit_i1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('special_order_item_eta')), '3');
    await tester.tap(find.byKey(const Key('special_order_item_save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('In 3 days'), findsOneWidget);

    // Now send: edit text, open WhatsApp, confirm "Yes, sent".
    await tester.tap(find.byKey(const Key('special_order_notify_eta_update')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('special_order_blocked_banner')), findsNothing);
    await tester.enterText(find.byKey(const Key('special_order_message_text')), 'Dolo 650 arrives in 3 days');
    await tester.tap(find.byKey(const Key('special_order_open_whatsapp')));
    await tester.pumpAndSettle();
    expect(find.text('Did you send it?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('special_order_yes_sent')));
    await tester.pumpAndSettle();

    expect(env.opened, ['9876543210|Dolo 650 arrives in 3 days']);
    expect(env.backend.recorded, [
      {'kind': 'eta_update', 'language': 'en', 'text': 'Dolo 650 arrives in 3 days'},
    ]);
    expect(env.backend.recordKeys.single, isNotNull);
    expect(find.text('Message recorded'), findsOneWidget);
    expect(find.text('ETA shared'), findsOneWidget); // status pill refreshed
  });

  testWidgets('medicine editor shows only the fields for the chosen status', (tester) async {
    final env = await _pump(tester);
    await tester.tap(find.byKey(const Key('special_order_card_o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('special_order_item_edit_i1')));
    await tester.pumpAndSettle();

    // Ordered: "Arrives in" only.
    expect(find.text('Arrives in (days)'), findsOneWidget);
    expect(find.text('Delayed by (days)'), findsNothing);
    expect(find.text('Reason for delay (optional)'), findsNothing);
    expect(find.text('Verified by pharmacist'), findsNothing);

    // Delayed: "Delayed by" + reason, and the new date is worked out from today.
    await tester.tap(find.byKey(const Key('special_order_item_status_delayed')));
    await tester.pumpAndSettle();
    expect(find.text('Arrives in (days)'), findsNothing);
    expect(find.text('Delayed by (days)'), findsOneWidget);
    expect(find.text('Reason for delay (optional)'), findsOneWidget);
    expect(find.text('No expected date yet.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('special_order_item_delay_days')), '2');
    await tester.pumpAndSettle();
    expect(find.textContaining('New expected date:'), findsOneWidget);

    // Arrived: no date / reason boxes, a "Verified by pharmacist" tick instead.
    await tester.tap(find.byKey(const Key('special_order_item_status_arrived')));
    await tester.pumpAndSettle();
    expect(find.text('Delayed by (days)'), findsNothing);
    expect(find.text('Reason for delay (optional)'), findsNothing);
    expect(find.text('Verified by pharmacist'), findsOneWidget);
    await tester.tap(find.byKey(const Key('special_order_item_verified')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('special_order_item_save')));
    await tester.pumpAndSettle();

    expect(env.backend.itemPatches.last, {'status': 'verified'});
    expect(find.text('Verified · ready to collect'), findsOneWidget);
  });

  testWidgets('choosing "Not yet" records nothing', (tester) async {
    final env = await _pump(tester);
    await tester.tap(find.byKey(const Key('special_order_card_o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('special_order_notify_order_placed')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Namaste Lakshmi garu'), findsOneWidget);
    await tester.tap(find.byKey(const Key('special_order_open_whatsapp')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('special_order_not_sent')));
    await tester.pumpAndSettle();
    expect(env.opened, hasLength(1));
    expect(env.backend.recorded, isEmpty);
    expect(find.text('Not sent, nothing recorded'), findsOneWidget);
  });
}
