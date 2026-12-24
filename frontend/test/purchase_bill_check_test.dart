import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/bill_check_view.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_api_service.dart';

const _bill = 'GLYCOMET 850mgTab';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Answers like the server for one bill of 12 strips billed at 838.00.
class _Server {
  final List<String> calls = [];
  Map<String, dynamic>? lastBody;
  String status = 'NEEDS_REVIEW';
  bool needsScan = false;
  bool duplicate = false;
  bool saved = false;
  bool autoSelect = false;
  int? refuseApproval;
  List<Map<String, dynamic>> suggestions = [];

  Map<String, dynamic> form() => {
    'supplier_name': 'EXAMPLE AGENCIES',
    'supplier_gstin': '37ABCDE1234F1Z5',
    'invoice_number': 'S/50336',
    'invoice_date': '2026-10-31',
    'prices_include_gst': false,
    'printed': {'rounding': 0.1, 'grand_total': 838.0},
    'items': [
      {
        'line_id': 'L1',
        'product_name': _bill,
        'bill_text': _bill,
        'pack': '15S',
        'pack_size': 15,
        'unit': 'strip',
        'batch_number': 'B1',
        'expiry_date': '2028-05',
        'quantity': 10,
        'free_quantity': 2,
        'count': null,
        'mrp': 120.0,
        'rate': 84.0,
        'discount_percent': 5.0,
        'gst_percent': 5.0,
        'amount': 798.0,
      },
    ],
  };

  Map<String, dynamic> check(Map<String, dynamic> form) {
    final item = (form['items'] as List).first as Map;
    final count = item['count'] as num?;
    final flags = [
      if (duplicate)
        {
          'key': 'dup',
          'code': 'DUPLICATE_BILL',
          'line_id': null,
          'line': null,
          'field': 'invoice_number',
          'message': "This supplier's bill with the same number is already saved for this financial year.",
          'action': 'Open the earlier record.',
          'can_accept': false,
          'place': null,
        },
      if (count != null && count != 12)
        {
          'key': 'short-$count',
          'code': 'QUANTITY_MISMATCH',
          'line_id': 'L1',
          'line': 1,
          'field': 'count',
          'message': 'Short by ${12 - count} strips.',
          'action': 'Recount, then report a shortage to the supplier.',
          'can_accept': true,
          'place': {
            'page': 0,
            'box': [0.1, 0.4, 0.5, 0.45],
          },
        },
    ];
    return {
      'result': flags.isEmpty && count != null ? 'MATCHED' : 'NEEDS_REVIEW',
      'flags': flags,
      'missing_counts': [if (count == null) 'L1'],
      'duplicate_id': duplicate ? 'PINV-OLD' : null,
      'items': [
        {
          'line_id': 'L1',
          'unit': 'strip',
          'received': 12,
          'tablets': 180,
          'difference': count == null ? null : count - 12,
          'mrp_value': 1440.0,
          'cost': 837.9,
          'unit_cost': 69.83,
        },
      ],
      'totals': {
        'products': 1,
        'received_quantity': 12,
        'mrp_value': 1440.0,
        'subtotal': 840.0,
        'discount': 42.0,
        'taxable': 798.0,
        'gst': 39.9,
        'gst_groups': [
          {'rate': 5, 'taxable': 798.0, 'gst': 39.9},
        ],
        'cgst': 19.95,
        'sgst': 19.95,
        'igst': 0,
        'other_state': false,
        'adjustments': 0,
        'before_rounding': 837.9,
        'rounding': 0.1,
        'grand_total': 838.0,
      },
    };
  }

  Map<String, dynamic> view([Map<String, dynamic>? edited]) => {
    'invoice_id': 'PINV-1',
    'status': status,
    'needs_scan': needsScan,
    'is_saved': saved,
    'is_confirmed': false,
    'form': edited ?? form(),
    'scan_form': form(),
    'notes': ['The prices on this bill already include GST.'],
    'reader': 'local',
    'pages': 1,
    'accepted': [],
    'check': check(edited ?? form()),
  };

  late final client = MockClient((request) async {
    final call = '${request.method} ${request.url.path.split('/purchase-invoices/').last}';
    calls.add(call);
    if (request.body.isNotEmpty) lastBody = jsonDecode(request.body) as Map<String, dynamic>;
    http.Response json(Object body, [int code = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), code, headers: {'content-type': 'application/json'});
    final sent = (lastBody?['form'] as Map?)?.cast<String, dynamic>();
    switch (call) {
      case 'GET PINV-1/bill':
        return json(view());
      case 'POST PINV-1/scan':
        needsScan = false;
        return json(view());
      case 'POST PINV-1/check':
        return json(check(sent!));
      case 'PUT PINV-1/bill':
        saved = true;
        return json(view(sent));
      case 'POST PINV-1/approve':
        if (refuseApproval != null) {
          return json({
            'detail': {
              'code': 'BILL_NOT_MATCHED',
              'message': 'Correct or accept every flag and enter every count before approving.',
              'check': {...check(sent!), 'result': 'NEEDS_REVIEW'},
            },
          }, refuseApproval!);
        }
        return json({'status': 'APPROVED', 'quantity_added': 12});
      case 'POST PINV-1/reject':
        return json({'status': 'REJECTED'});
      case 'GET PINV-1/history':
        return json({
          'events': [
            {'action': 'SCANNED', 'actor': 'Priya', 'at': '2026-12-20T05:00:00Z', 'detail': {}},
            {
              'action': 'CHANGED',
              'actor': 'Priya',
              'at': '2026-12-20T05:01:00Z',
              'detail': {'item': _bill, 'field': 'mrp', 'from': 12.0, 'to': 120.0},
            },
          ],
        });
      case 'GET bill-check-settings' || 'PUT bill-check-settings':
        return json({
          'line_tolerance': 0.01,
          'total_tolerance': 0.05,
          'rounding_min': -0.49,
          'rounding_max': 0.5,
          'near_expiry_days': 90,
        });
      case 'GET PINV-1/pages/0':
        return http.Response.bytes(_png, 200, headers: {'content-type': 'image/png'});
      case 'POST catalogue-matches':
        return json({
          'matches': [
            {'input': _bill, 'autoSelect': autoSelect, 'suggestions': suggestions},
          ],
        });
    }
    return json({}, 404);
  });
}

Future<(_Server, List<String>)> _open(WidgetTester tester, [_Server? given]) async {
  final server = given ?? _Server();
  final done = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BillCheckView(
          api: InvoiceApiService(baseUrl: 'https://pharmacy.test', storeId: 's', client: server.client),
          invoiceId: 'PINV-1',
          onDone: done.add,
          onOpenBill: (id) => done.add('open $id'),
          onDiscard: () => done.add('discard'),
          onDeleteDraft: () => done.add('delete'),
        ),
      ),
    ),
  );
  await _settle(tester);
  return (server, done);
}

/// Lets the picture decode for real, and the check after an edit run.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 600));
  }
}

Future<void> _type(WidgetTester tester, String field, String text) async {
  final finder = find.byKey(Key('bill_$field'));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}

bool _canApprove(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(const Key('approve_bill'))).onPressed != null;

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(1300, 1000);
    view.devicePixelRatio = 1.0;
  });
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  testWidgets('a matching count turns the bill to Matched and adds the stock once', (tester) async {
    final (server, done) = await _open(tester);
    expect(find.text('Needs review'), findsOneWidget);
    expect(find.text('1 item still to be counted.'), findsOneWidget);
    expect(_canApprove(tester), isFalse);
    // The strip and MRP tally, and the three total lines together.
    for (final text in ['180', '₹1,440.00', '₹837.90', '₹69.83', '+₹0.10', '₹838.00']) {
      expect(find.text(text), findsWidgets, reason: text);
    }

    await _type(tester, 'L1|count', '12');
    expect(find.text('Matched'), findsOneWidget);
    expect(find.text('Difference'), findsOneWidget);
    await _tap(tester, 'approve_bill');
    await _tap(tester, 'approve_confirm');
    expect(server.calls.where((c) => c == 'POST PINV-1/approve'), hasLength(1));
    expect(((server.lastBody!['form'] as Map)['items'] as List).first['count'], 12);
    expect(done.single, contains('12 strips and units were added'));
  });

  testWidgets('a shortage needs a reason, and a new count needs a new one', (tester) async {
    final (server, _) = await _open(tester);
    await _type(tester, 'L1|count', '10');
    expect(find.text('Quantity mismatch · $_bill'), findsOneWidget);
    expect(find.text('Short by 2 strips.'), findsNWidgets(2));
    expect(_canApprove(tester), isFalse);

    await _tap(tester, 'accept_flag_0');
    expect(tester.widget<FilledButton>(find.byKey(const Key('reason_confirm'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('reason_field')), 'Supplier sends 2 later');
    await tester.pump();
    await _tap(tester, 'reason_confirm');
    expect(find.text('Accepted: Supplier sends 2 later'), findsOneWidget);
    expect(_canApprove(tester), isTrue);

    await _type(tester, 'L1|count', '9');
    expect(_canApprove(tester), isFalse);
    await _type(tester, 'L1|count', '10');
    await _tap(tester, 'approve_bill');
    await _tap(tester, 'approve_confirm');
    expect(server.lastBody!['accepted'], [
      {'key': 'short-10', 'reason': 'Supplier sends 2 later'},
    ]);
  });

  testWidgets('tapping a flag marks its place on the bill image', (tester) async {
    await _open(tester);
    await _type(tester, 'L1|count', '10');
    expect(find.byKey(const Key('bill_highlight')), findsNothing);
    await _tap(tester, 'bill_flag_0');
    expect(find.byKey(const Key('bill_highlight')), findsOneWidget);
  });

  testWidgets('a corrected value keeps the scan value beside it', (tester) async {
    final (server, _) = await _open(tester);
    expect(find.textContaining('Scan:'), findsNothing);
    await _type(tester, 'L1|mrp', '125.5');
    expect(find.text('Scan: 120'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('bill_|invoice_date'))).controller!.text, '31/10/2026');
    await _type(tester, 'L1|expiry_date', '06/28');
    expect(find.text('Scan: 05/28'), findsOneWidget);
    final item = ((server.lastBody!['form'] as Map)['items'] as List).first as Map;
    expect(item['mrp'], 125.5);
    expect(item['expiry_date'], '2028-06');
  });

  testWidgets('a wrongly typed value is refused and nothing can be approved', (tester) async {
    final (server, _) = await _open(tester);
    await _type(tester, 'L1|count', '12');
    final checks = server.calls.length;
    await _type(tester, 'L1|expiry_date', '13/28');
    expect(find.text('Use MM/YY'), findsOneWidget);
    expect(_canApprove(tester), isFalse);
    expect(server.calls, hasLength(checks));
  });

  testWidgets('a duplicate can only be opened, not accepted', (tester) async {
    final (_, done) = await _open(tester, _Server()..duplicate = true);
    await _type(tester, 'L1|count', '12');
    expect(find.text('Accept with a reason'), findsNothing);
    expect(_canApprove(tester), isFalse);
    await _tap(tester, 'open_earlier_bill');
    expect(done, ['open PINV-OLD']);
  });

  testWidgets('rejecting asks for a reason and adds no stock', (tester) async {
    final (server, done) = await _open(tester);
    await _tap(tester, 'reject_bill');
    await tester.enterText(find.byKey(const Key('reason_field')), 'Wrong goods');
    await tester.pump();
    await _tap(tester, 'reason_confirm');
    expect(server.lastBody!['reason'], 'Wrong goods');
    expect(server.calls, isNot(contains('POST PINV-1/approve')));
    expect(done.single, 'Bill rejected. Stock was not changed.');
  });

  testWidgets('a refused approval shows the reason and stays open', (tester) async {
    final (_, done) = await _open(tester, _Server()..refuseApproval = 409);
    await _type(tester, 'L1|count', '12');
    await _tap(tester, 'approve_bill');
    await _tap(tester, 'approve_confirm');
    expect(done, isEmpty);
    expect(find.text('Needs review'), findsOneWidget);
  });

  testWidgets('a bill saved before is read first, and a draft can be saved', (tester) async {
    final (server, _) = await _open(tester, _Server()..needsScan = true);
    expect(server.calls.take(2), ['GET PINV-1/bill', 'POST PINV-1/scan']);
    expect(find.byKey(const Key('discard_bill')), findsOneWidget);
    await _type(tester, 'L1|count', '11');
    await _tap(tester, 'save_bill_draft');
    expect(tester.widget<TextField>(find.byKey(const Key('bill_L1|count'))).controller!.text, '11');
    expect(find.byKey(const Key('review_delete_draft_button')), findsOneWidget);
  });

  testWidgets('an approved bill no longer asks for a review', (tester) async {
    await _open(tester, _Server()..status = 'APPROVED');
    expect(find.text('Needs review'), findsNothing);
    expect(find.text('Approved. The stock was added.'), findsOneWidget);
    expect(find.byKey(const Key('approve_bill')), findsNothing);
  });

  testWidgets('a rejected bill is read only', (tester) async {
    await _open(tester, _Server()..status = 'REJECTED');
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.byKey(const Key('approve_bill')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const Key('bill_L1|mrp'))).readOnly, isTrue);
  });

  testWidgets('a clear catalogue match is filled in and can be undone', (tester) async {
    final server = _Server()
      ..autoSelect = true
      ..suggestions = [
        {'id': '1', 'name': 'Glycomet 850 Tablet', 'manufacturer': 'USV', 'composition': '', 'pack': ''},
      ];
    await _open(tester, server);
    String name() => tester.widget<TextField>(find.byKey(const Key('bill_L1|product_name'))).controller!.text;
    expect(name(), 'Glycomet 850 Tablet');
    expect(find.textContaining('Bill says: $_bill'), findsOneWidget);
    await _tap(tester, 'catalogue_change_0');
    await _tap(tester, 'catalogue_keep_bill_text_0');
    expect(name(), _bill);
  });

  testWidgets('a close call waits for staff', (tester) async {
    final server = _Server()
      ..suggestions = [
        for (final name in ['Glycomet 850 Tablet', 'Glycomet 850 SR Tablet'])
          {'id': name, 'name': name, 'manufacturer': 'USV', 'composition': '', 'pack': ''},
      ];
    await _open(tester, server);
    expect(find.text('Which medicine is this?'), findsOneWidget);
    await _tap(tester, 'catalogue_option_0_1');
    expect(((server.lastBody!['form'] as Map)['items'] as List).first['product_name'], 'Glycomet 850 SR Tablet');
  });

  testWidgets('history and limits open', (tester) async {
    final (server, _) = await _open(tester);
    await _tap(tester, 'bill_settings_button');
    await tester.enterText(find.byKey(const Key('setting_near_expiry_days')), '60');
    await _tap(tester, 'save_bill_settings');
    expect(server.calls, contains('PUT bill-check-settings'));
    await _tap(tester, 'bill_history_button');
    expect(find.text('$_bill: MRP: 12.0 → 120.0'), findsOneWidget);
  });

  testWidgets('fits a phone without overflowing', (tester) async {
    TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.physicalSize = const Size(360, 740);
    await _open(tester);
    await _type(tester, 'L1|count', '10');
    await _tap(tester, 'toggle_bill_image');
    expect(tester.takeException(), isNull);
  });
}
