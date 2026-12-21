import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/core/api/api_client.dart';
import 'package:pharmacy_app/modules/inventory_batches_stock_ledger/screens/inventory_dashboard_screen.dart';
import 'package:pharmacy_app/modules/inventory_batches_stock_ledger/screens/return_to_supplier_dialog.dart';
import 'package:pharmacy_app/modules/inventory_batches_stock_ledger/services/inventory_service.dart';

void main() {
  testWidgets('Quarantined batch can be marked as disposed from its card', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = InventoryService()..toggleBackendStatus(); // in-memory
    final batch = service.allStoreBatches.firstWhere((b) => b.isExpired && b.currentQuantity > 0);
    await service.segregateExpiredBatchAsync(batchId: batch.id, idempotencyKey: 'Q-1');
    service.setShowQuarantinedBatches(true);

    await tester.pumpWidget(MaterialApp(home: InventoryDashboardScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.textContaining('Batches (FEFO)'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Batches (FEFO)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quarantined: '), findsOneWidget);

    // Cancelling changes nothing.
    await tester.tap(find.byKey(const Key('mark_disposed')));
    await tester.pumpAndSettle();
    expect(find.text('Mark as disposed?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.quarantinedBatchesCount, 1);

    await tester.tap(find.byKey(const Key('mark_disposed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_mark_disposed')));
    await tester.pumpAndSettle();
    expect(service.quarantinedBatchesCount, 0);
    expect(find.text('No quarantined batches'), findsOneWidget);

    // It is now with the sold-out batches, with the disposal date.
    service.setShowSoldOutBatches(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Disposed: '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Expiry counts are shown as a calm summary with an explanation', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = InventoryService()..toggleBackendStatus(); // in-memory
    await tester.pumpWidget(MaterialApp(home: InventoryDashboardScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.textContaining('Batches (FEFO)'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Batches (FEFO)'));
    await tester.pumpAndSettle();

    final card = tester.widget<Container>(find.byKey(const Key('expiry_summary')));
    expect((card.decoration! as BoxDecoration).color, Colors.white);
    expect(find.text('${service.expiredBatchesCount} expired'), findsOneWidget);
    expect(
      find.text('Total Capital at Risk: ₹${service.atRiskPurchaseValue.toStringAsFixed(2)} '
          '(${service.atRiskUnitsCount} units expired or expiring within 60 days)'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('expiry_info')));
    await tester.pumpAndSettle();
    expect(find.textContaining('the ${service.atRiskUnitsCount} units'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Quarantined batch can be returned to the supplier from its card', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final service = InventoryService()..toggleBackendStatus(); // in-memory
    final batch = service.allStoreBatches.firstWhere((b) => b.isExpired && b.currentQuantity > 0);
    final qty = batch.currentQuantity;
    await service.segregateExpiredBatchAsync(batchId: batch.id, idempotencyKey: 'Q-2');
    service.setShowQuarantinedBatches(true);

    await tester.pumpWidget(MaterialApp(home: InventoryDashboardScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.textContaining('Batches (FEFO)'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Batches (FEFO)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('return_quarantined')));
    await tester.pumpAndSettle();
    expect(find.textContaining('In quarantine: '), findsOneWidget);
    expect(find.text('Expired Stock Return'), findsOneWidget);

    // The supplier has to be filled in.
    await tester.tap(find.byKey(const Key('confirm_return')));
    await tester.pumpAndSettle();
    // Shown as the hint and as the error.
    expect(find.text('Choose a saved supplier or type a name'), findsNWidgets(2));
    expect(service.quarantinedBatchesCount, 1);

    await tester.enterText(find.byKey(const Key('return_supplier')), 'Asha Distributors');
    await tester.tap(find.byKey(const Key('confirm_return')));
    await tester.pumpAndSettle();
    expect(service.quarantinedBatchesCount, 0);
    expect(service.returnedQuarantineBatches[batch.id]!.quantity, qty);
    expect(service.currentStoreTransactions.first.quantity, 0);

    service.setShowSoldOutBatches(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Returned to supplier: '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Choosing a saved supplier', () {
    late InventoryService service;
    late String suppliersJson;

    setUp(() {
      suppliersJson = jsonEncode([
        {'id': 'sup-9', 'code': 'SUP-000009', 'name': 'Asha Distributors', 'phone': '9000000001', 'active': true},
        {'id': 'sup-8', 'code': 'SUP-000008', 'name': 'Closed Traders', 'phone': '9000000002', 'active': false},
      ]);
      ApiClient().setClient(MockClient((_) async => http.Response(suppliersJson, 200)));
      addTearDown(() => ApiClient().setClient(http.Client()));
      service = InventoryService()..toggleBackendStatus(); // in-memory
    });

    Future<void> openForm(WidgetTester tester) async {
      tester.view.physicalSize = const Size(420, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final batch = service.allStoreBatches.firstWhere((b) => b.currentQuantity > 0);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => ReturnToSupplierDialog(service: service, batch: batch),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('choose_supplier')));
      await tester.pumpAndSettle();
    }

    testWidgets('fills in the picked supplier and saves the return with it', (tester) async {
      await openForm(tester);
      expect(find.text('Closed Traders'), findsNothing);
      await tester.tap(find.text('Asha Distributors'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Asha Distributors'), findsOneWidget);

      // The value box lines up with the quantity box beside it.
      final quantityBox = tester.getRect(find.ancestor(
        of: find.byWidgetPredicate((w) => w is EditableText && w.keyboardType.index == TextInputType.number.index),
        matching: find.byType(InputDecorator),
      ));
      final valueBox = tester.getRect(find.byKey(const Key('return_value')));
      expect(valueBox.top, quantityBox.top);
      expect(valueBox.height, closeTo(quantityBox.height, 1));

      await tester.tap(find.byKey(const Key('confirm_return')));
      await tester.pumpAndSettle();
      expect(find.byType(ReturnToSupplierDialog), findsNothing);
      expect(service.currentStoreTransactions.first.notes, contains('to supplier Asha Distributors'));
    });

    testWidgets('keeps its buttons fully visible on a short screen', (tester) async {
      suppliersJson = '[]';
      await openForm(tester);
      tester.view.physicalSize = const Size(360, 520);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const Key('confirm_return'))).bottom, lessThanOrEqualTo(500));
      expect(tester.takeException(), isNull);
    });

    testWidgets('says so when there are none, without listing sample suppliers', (tester) async {
      suppliersJson = '[]';
      await openForm(tester);
      expect(find.text('No saved suppliers found. Type the supplier name instead.'), findsOneWidget);
      expect(find.text('Select Active Supplier'), findsNothing);
    });
  });

  test('Part of the quarantined stock can be returned and the rest disposed of', () async {
    final service = InventoryService()..toggleBackendStatus(); // in-memory
    final batch = service.allStoreBatches.firstWhere((b) => b.isExpired && b.currentQuantity > 1);
    final qty = batch.currentQuantity;
    await service.segregateExpiredBatchAsync(batchId: batch.id, idempotencyKey: 'Q-3');

    Future<String?> giveBack(double quantity, String key) => service.returnToSupplierAsync(
          batchId: batch.id,
          supplierId: 'Asha Distributors',
          quantity: quantity,
          returnReason: 'Expired Stock Return',
          idempotencyKey: key,
          fromQuarantine: true,
        );
    expect(await giveBack(qty + 1, 'R-0'), isNotNull);
    expect(await giveBack(1, 'R-1'), isNull);
    expect(service.quarantinedBatches[batch.id]!.quantity, qty - 1);
    expect(await service.disposeQuarantinedBatchAsync(batchId: batch.id, idempotencyKey: 'R-2'), isNull);
    expect(service.disposedBatches[batch.id]!.quantity, qty - 1);
    expect(service.quarantinedBatchesCount, 0);
  });

  test('A return is sent with the field names the server expects', () async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"id": "TXN-1"}', 201);
      }
      return http.Response('{}', 503);
    });
    await http.runWithClient(() async {
      final service = InventoryService();
      if (!service.isBackendConnected) service.toggleBackendStatus();
      final batch = service.allStoreBatches.firstWhere((b) => b.currentQuantity > 0);
      final err = await service.returnToSupplierAsync(
        batchId: batch.id,
        supplierId: 'sup-9',
        supplierName: 'Asha Distributors',
        quantity: 1,
        returnReason: 'Expired Stock Return',
        idempotencyKey: 'R-9',
        supplierInvoiceRef: 'INV-1',
        creditNoteNumber: 'CN-1',
        notes: 'Two boxes',
      );
      expect(err, isNull);
    }, () => client);
    expect(sent, {
      'supplier_id': 'sup-9',
      'supplier_name': 'Asha Distributors',
      'quantity': 1,
      'reason': 'Expired Stock Return. Two boxes',
      'idempotency_key': 'R-9',
      'supplier_invoice_reference': 'INV-1',
      'credit_note_reference': 'CN-1',
    });
  });
}
