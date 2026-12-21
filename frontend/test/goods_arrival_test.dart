import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/core/api/api_client.dart';
import 'package:pharmacy_app/core/models/purchase_order.dart';
import 'package:pharmacy_app/core/services/mock_data_service.dart';
import 'package:pharmacy_app/features/purchase_orders/goods_arrival.dart';
import 'package:pharmacy_app/features/purchase_orders/screens/goods_receipt_flow_screen.dart';
import 'package:pharmacy_app/features/purchase_orders/screens/order_tracking_timeline_screen.dart';
import 'package:pharmacy_app/features/purchase_orders/screens/po_detail_screen.dart';

PurchaseOrder _order({DateTime? due, POStatus status = POStatus.sent, int received = 0}) =>
    PurchaseOrder(
      id: 'po-1',
      purchaseOrderNumber: 'PO-000006',
      supplierId: 'sup-001',
      supplierName: 'Sri Venkateswara Pharma Distributors',
      status: status,
      expectedDeliveryDate: due,
      items: [
        POLineItem(
          lineId: 'L1',
          productId: 'P-1',
          productName: 'Amoxicillin 500',
          unitOfPurchase: 'strip',
          orderedQuantity: 2,
          receivedQuantity: received,
        ),
      ],
    );

void main() {
  final receipts = <http.Request>[];
  late http.Response Function() receiptAnswer;
  var orderList = <Map<String, dynamic>>[];

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  setUp(() {
    receipts.clear();
    orderList = [];
    receiptAnswer = () => json({
      'id': 'gr-1',
      'receipt_number': 'GRN-000003',
      'po_number': 'PO-000006',
      'po_status_after_receipt': 'Received',
    }, 201);
    ApiClient().setClient(
      MockClient((req) async {
        if (req.url.path.endsWith('/purchase-orders/po-1/receipts')) {
          receipts.add(req);
          return receiptAnswer();
        }
        if (req.url.path.endsWith('/purchase-orders')) return json(orderList);
        return json(<Object>[]);
      }),
    );
    ApiSession.accessToken = 'test-token';
    ApiSession.user = {'id': 'u1', 'role': 'OWNER', 'ownerStoreId': 'shop-1', 'fullName': 'Arun K'};
  });

  tearDown(() {
    ApiSession.accessToken = null;
    ApiSession.user = {};
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(500 * 2, 1100 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  Future<void> fillAndReview(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pump();
    await tester.enterText(find.byKey(const Key('receipt_batch_L1')), 'AMX77');
    await tester.enterText(find.byKey(const Key('receipt_expiry_L1')), '10/28');
    await tester.tap(find.textContaining('Proceed to Review'));
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.text('Confirm Receipt').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & Post to Ledger'));
    await tester.pumpAndSettle();
  }

  testWidgets('batch and expiry start empty and must be typed', (tester) async {
    MockDataService().addPurchaseOrder(_order());
    await open(tester, GoodsReceiptFlowScreen(purchaseOrder: _order()));
    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pump();

    String value(String key) => tester
        .widget<EditableText>(
          find.descendant(of: find.byKey(Key(key)), matching: find.byType(EditableText)),
        )
        .controller
        .text;
    expect(value('receipt_batch_L1'), '');
    expect(value('receipt_expiry_L1'), '');

    Future<void> next() async {
      await tester.tap(find.textContaining('Proceed to Review'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await next();
    expect(find.textContaining('Batch number is required'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('receipt_batch_L1')), 'AMX77');
    await next();
    expect(find.textContaining('Expiry date is required'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('receipt_expiry_L1')), '10/2020');
    await next();
    expect(find.textContaining('Expired stock rejected'), findsOneWidget);
    expect(find.text('Confirm Receipt'), findsNothing);
  });

  testWidgets('no more than what is still due can be counted', (tester) async {
    await open(tester, GoodsReceiptFlowScreen(purchaseOrder: _order(received: 1)));
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pump();
    }
    expect(find.textContaining('(1 accepted units)'), findsOneWidget);
  });

  testWidgets('confirming sends the receipt to the server', (tester) async {
    MockDataService().addPurchaseOrder(_order());
    await open(tester, GoodsReceiptFlowScreen(purchaseOrder: _order()));
    await fillAndReview(tester);
    expect(find.textContaining('Arun K'), findsOneWidget);
    expect(find.textContaining('Aditya'), findsNothing);
    expect(receipts, isEmpty);
    await confirm(tester);

    final body = jsonDecode(receipts.single.body) as Map<String, dynamic>;
    expect(body['verified_by'], 'Arun K');
    final item = (body['items'] as List).single as Map<String, dynamic>;
    expect(item['product_id'], 'P-1');
    expect(item['received_now'], 1);
    expect(item['batch_number'], 'AMX77');
    expect(item['expiry_date'], '2028-10');
    expect(find.textContaining('GRN-000003'), findsOneWidget);
    final po = MockDataService().purchaseOrders.firstWhere((p) => p.id == 'po-1');
    expect(po.status, POStatus.received);
    expect(po.items.single.receivedQuantity, 1);
  });

  testWidgets('a refused receipt is not shown as recorded; retry keeps its key', (
    tester,
  ) async {
    MockDataService().addPurchaseOrder(_order());
    final ok = receiptAnswer;
    receiptAnswer = () => json({'detail': {'code': 'X', 'message': 'Server busy'}}, 503);
    await open(tester, GoodsReceiptFlowScreen(purchaseOrder: _order()));
    await fillAndReview(tester);
    await confirm(tester);
    expect(find.textContaining('Receipt not saved: Server busy'), findsOneWidget);
    expect(
      MockDataService().purchaseOrders.firstWhere((p) => p.id == 'po-1').status,
      POStatus.sent,
    );

    receiptAnswer = ok;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(find.textContaining('GRN-000003'), findsOneWidget);
    String key(http.Request r) => r.headers.entries
        .firstWhere((h) => h.key.toLowerCase() == 'idempotency-key')
        .value;
    expect(receipts, hasLength(2));
    expect(key(receipts[0]), key(receipts[1]));
  });

  testWidgets('before the expected date the app asks if the goods are here', (
    tester,
  ) async {
    final due = DateTime.now().add(const Duration(days: 3));
    MockDataService().addPurchaseOrder(_order(due: due));
    await open(tester, const PODetailScreen(poId: 'po-1'));
    expect(
      find.text('Awaiting delivery, expected ${due.day}/${due.month}/${due.year}'),
      findsOneWidget,
    );
    await tester.tap(find.text(goodsArrivedLabel));
    await tester.pumpAndSettle();
    expect(find.text('Has the delivery actually arrived?'), findsOneWidget);
    expect(find.byType(GoodsReceiptFlowScreen), findsNothing);
    await tester.tap(find.text('Yes, goods are here'));
    await tester.pumpAndSettle();
    expect(find.byType(GoodsReceiptFlowScreen), findsOneWidget);
  });

  testWidgets('on the expected date it opens straight away', (tester) async {
    MockDataService().addPurchaseOrder(_order(due: DateTime.now()));
    await open(tester, const PODetailScreen(poId: 'po-1'));
    await tester.tap(find.text(goodsArrivedLabel));
    await tester.pumpAndSettle();
    expect(find.byType(GoodsReceiptFlowScreen), findsOneWidget);
  });

  testWidgets('a received order from the server opens its timeline', (tester) async {
    MockDataService().addPurchaseOrder(_order(status: POStatus.received, received: 2));
    await open(tester, const OrderTrackingTimelineScreen(poId: 'po-1'));
    expect(tester.takeException(), isNull);
  });

  test('the expected date is read back from the server', () async {
    orderList = [
      {
        'id': 'po-9',
        'po_number': 'PO-000009',
        'supplier_id': 'sup-001',
        'supplier_name': 'Balaji',
        'status': 'Sent',
        'items': <Object>[],
        'expected_delivery_date': '2026-12-24',
      },
    ];
    await MockDataService().syncPurchaseOrdersFromBackend();
    final po = MockDataService().purchaseOrders.firstWhere((p) => p.id == 'po-9');
    expect(po.expectedDeliveryDate, DateTime(2026, 12, 24));
  });

  test('expiry is read as printed on packs', () {
    expect(parseExpiry('10/28'), '2028-10');
    expect(parseExpiry('3/2029'), '2029-03');
    expect(parseExpiry('2028-10'), '2028-10');
    expect(parseExpiry('13/2028'), isNull);
    expect(parseExpiry('soon'), isNull);
  });
}
