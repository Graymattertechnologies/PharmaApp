import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/models/purchase_order.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/screens/create_po_screen.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/screens/goods_receipt_flow_screen.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/screens/po_detail_screen.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/screens/po_list_screen.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/screens/supplier_list_screen.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/services/supplier_po_service.dart';

Widget _buildTestApp(Widget child) {
  return MaterialApp(
    home: child,
  );
}

void main() {
  setUp(() {
    SupplierPOService().resetLocal();
  });

  group('Supplier & Purchase Orders Screen Widget Tests', () {
    testWidgets('POListScreen renders orders, search bar, and filter tabs', (tester) async {
      await tester.pumpWidget(_buildTestApp(const POListScreen()));
      await tester.pumpAndSettle();

      // Check header search field
      expect(find.byType(TextField), findsOneWidget);

      // Check Filter Chips
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'Draft'), findsOneWidget);
      expect(find.text('Received'), findsOneWidget);

      // Check that initial PO cards appear
      expect(find.text('PO-000101'), findsOneWidget);

      // Tap on Filter Chip 'Draft'
      await tester.tap(find.widgetWithText(FilterChip, 'Draft'));
      await tester.pumpAndSettle();
      expect(find.text('PO-000101'), findsOneWidget);

      // Check FloatingActionButton
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('CreatePOScreen renders supplier picker and add item button', (tester) async {
      await tester.pumpWidget(_buildTestApp(const CreatePOScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Create Purchase Order'), findsOneWidget);
      expect(find.text('Supplier Information'), findsOneWidget);
      expect(find.text('Add Item'), findsOneWidget);
      expect(find.text('Save as Draft'), findsOneWidget);
      expect(find.text('Send Order'), findsOneWidget);
    });

    testWidgets('PODetailScreen renders order details, items, and status badge', (tester) async {
      await tester.pumpWidget(_buildTestApp(const PODetailScreen(poId: 'po-sample-1')));
      await tester.pumpAndSettle();

      expect(find.text('PO-000101'), findsWidgets);
      expect(find.text('Dolo 650mg'), findsOneWidget);
      expect(find.text('Augmentin 625 Duo'), findsOneWidget);
      expect(find.text('Send Purchase Order'), findsOneWidget);
    });

    testWidgets('GoodsReceiptFlowScreen renders verification form and item counts', (tester) async {
      const po = PurchaseOrder(
        id: 'po-test-gr',
        poNumber: 'PO-000105',
        supplierId: 'sup-001',
        supplierName: 'Sri Venkateswara Pharma',
        status: POStatus.sent,
        items: [
          POLineItem(
            productId: 'MED-000101',
            productName: 'Dolo 650mg',
            orderedQuantity: 100,
            unitRatePaise: 3000,
          ),
        ],
        totalOrderedUnits: 100,
        estimatedTotalPaise: 300000,
      );

      await tester.pumpWidget(_buildTestApp(const GoodsReceiptFlowScreen(po: po)));
      await tester.pumpAndSettle();

      expect(find.text('Record Goods Receipt (GRN)'), findsOneWidget);
      expect(find.text('Order: PO-000105'), findsOneWidget);
      expect(find.text('Dolo 650mg'), findsOneWidget);
      expect(find.text('Confirm Physical Count & Post Stock'), findsOneWidget);
    });

    testWidgets('SupplierListScreen renders registered suppliers and add button', (tester) async {
      await tester.pumpWidget(_buildTestApp(const SupplierListScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Sri Venkateswara Pharma Distributors'), findsOneWidget);
      expect(find.text('Balaji Drug Agencies'), findsOneWidget);
      expect(find.text('Add Supplier'), findsOneWidget);
    });

    testWidgets('SupplierListScreen shows delete confirmation dialog and cancels', (tester) async {
      await tester.pumpWidget(_buildTestApp(const SupplierListScreen()));
      await tester.pumpAndSettle();

      // Find the delete button for sup-003 (MedPlus Wholesale Supply)
      final deleteBtn = find.byKey(const Key('delete_supplier_sup-003'));
      expect(deleteBtn, findsOneWidget);

      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      // Check dialog content
      expect(find.text('Delete Supplier?'), findsOneWidget);
      expect(find.textContaining('remove the supplier from active records'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      // Tap Cancel
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Dialog is closed and supplier remains
      expect(find.text('Delete Supplier?'), findsNothing);
      expect(find.text('MedPlus Wholesale Supply'), findsOneWidget);
    });

    testWidgets('SupplierListScreen deletes supplier and refreshes list on confirm', (tester) async {
      await tester.pumpWidget(_buildTestApp(const SupplierListScreen()));
      await tester.pumpAndSettle();

      // sup-003 has no active purchase orders in seed data
      final deleteBtn = find.byKey(const Key('delete_supplier_sup-003'));
      expect(deleteBtn, findsOneWidget);

      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      // Confirm deletion
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      // Supplier sup-003 should no longer be displayed
      expect(find.text('MedPlus Wholesale Supply'), findsNothing);
      expect(find.textContaining('deleted successfully'), findsOneWidget);
    });
  });
}
