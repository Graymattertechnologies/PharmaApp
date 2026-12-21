import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/inventory_batches_stock_ledger/screens/inventory_dashboard_screen.dart';
import 'package:pharmacy_app/modules/inventory_batches_stock_ledger/services/inventory_service.dart';

void main() {
  testWidgets('Saved audits are loaded on opening, with a retry when that fails', (tester) async {
    var online = false;
    final client = MockClient((request) async {
      if (!online || !request.url.path.endsWith('/inventory/audits')) return http.Response('{}', 503);
      return http.Response(
        jsonEncode([
          {
            'id': 'AUD-20261220-ABC123',
            'store_id': request.url.pathSegments[request.url.pathSegments.length - 3],
            'title': 'Top shelf count',
            'audit_type': 'CYCLE_COUNT',
            'status': 'IN_PROGRESS',
            'total_items_expected': 5,
            'total_items_counted': 2,
            'created_at': '2026-12-20T10:00:00Z',
            'updated_at': '2026-12-20T10:00:00Z',
          },
        ]),
        200,
      );
    });
    await http.runWithClient(() async {
      // Started offline, so the server does not know it.
      final service = InventoryService(initialStoreId: 'real-shop');
      await service.createAuditSessionAsync(title: 'Offline count');
      await tester.pumpWidget(MaterialApp(home: InventoryDashboardScreen(service: service)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Audits'));
      await tester.pumpAndSettle();
      expect(service.auditsLoadFailed, isTrue);
      expect(find.text('Offline count'), findsOneWidget);
      expect(find.text('Top shelf count'), findsNothing);

      online = true;
      await tester.tap(find.byKey(const Key('retry_audits')));
      await tester.pumpAndSettle();
      expect(find.text('Top shelf count'), findsOneWidget);
      expect(find.text('Offline count'), findsOneWidget);
      expect(find.byKey(const Key('retry_audits')), findsNothing);
    }, () => client);
  });

  for (final width in [320.0, 420.0]) {
    testWidgets('An audit can be run from start to finish at width $width without overflowing', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final service = InventoryService()..toggleBackendStatus(); // in-memory
      await tester.pumpWidget(MaterialApp(home: InventoryDashboardScreen(service: service)));
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.text('Audits'));
      final newAudit = tester.getRect(
        find.ancestor(of: find.text('New Audit'), matching: find.byWidgetPredicate((w) => w is ElevatedButton)),
      );
      expect(newAudit.right, lessThanOrEqualTo(width - 20));

      await tap(find.text('New Audit'));
      await tap(find.text('Start Audit Session'));

      final productId = service.catalogueProducts.first['id'];
      final batch = service.allStoreBatches.firstWhere((b) => b.productId == productId && b.currentQuantity > 1);
      final counted = batch.currentQuantity - 1;
      await tap(find.text('Count Sheet'));
      await tester.enterText(find.widgetWithText(TextField, 'Batch / Lot *'), batch.batchNumber);
      await tester.enterText(find.widgetWithText(TextField, 'Count Qty *'), '$counted');
      await tap(find.text('Add'));
      await tap(find.textContaining('Submit Physical Counts'));

      await tap(find.text('Review & Reconcile'));
      await tester.ensureVisible(find.text('-1.0 units', skipOffstage: false));
      await tester.pumpAndSettle();
      expect(find.text('-1.0 units'), findsOneWidget);
      await tap(find.text('Reconcile & Update Ledger'));
      await tap(find.text('Confirm & Post to Ledger'));

      expect(find.text('View Ledger Record'), findsOneWidget);
      expect(service.allStoreBatches.firstWhere((b) => b.id == batch.id).currentQuantity, counted);
    });
  }
}
