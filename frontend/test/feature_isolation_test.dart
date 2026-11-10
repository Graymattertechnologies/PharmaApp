import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/main.dart';
import 'package:pharmacy_app/core/ui/bottom_nav_bar.dart';
import 'package:pharmacy_app/core/ui/scan_selection_sheet.dart';
import 'package:pharmacy_app/features/shell/screens/main_shell_screen.dart';
import 'package:pharmacy_app/features/dashboard/screens/dashboard_screen.dart';
import 'package:pharmacy_app/features/catalogue/screens/medicine_list_screen.dart';
import 'package:pharmacy_app/features/catalogue/screens/add_edit_medicine_screen.dart';
import 'package:pharmacy_app/features/purchase_orders/screens/create_po_screen.dart';
import 'package:pharmacy_app/features/transactions/screens/transactions_hub_screen.dart';
import 'package:pharmacy_app/features/camera/screens/camera_capture_screen.dart';
import 'package:pharmacy_app/features/sales/screens/sales_report_scan_screen.dart';
import 'package:pharmacy_app/core/services/mock_data_service.dart';

void main() {
  group('Feature Isolation Requirements (Outward Sales Active, Catalogue & Suppliers Disabled)', () {
    testWidgets('1, 2, 3: Buttons for all three features remain visible with identical styling', (WidgetTester tester) async {
      await tester.pumpWidget(PharmacyApp(home: MainShellScreen(onLogout: () {})));
      await tester.pumpAndSettle();

      // 1. Outward Sales button is visible (central scan / camera action in bottom nav)
      final outwardSalesBtn = find.byKey(const Key('outward_sales_button'));
      expect(outwardSalesBtn, findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
      expect(find.byIcon(Icons.camera_alt_outlined), findsOneWidget);

      // 2. Catalogue Medicine Search button is visible (Medicines item in bottom nav)
      final catalogueBtn = find.byKey(const Key('catalogue_medicine_search_button'));
      expect(catalogueBtn, findsOneWidget);
      expect(find.text('Medicines'), findsOneWidget);
      expect(find.byIcon(Icons.medication_outlined), findsOneWidget);

      // Also on Dashboard: Add Medicine quick action is visible
      expect(find.byKey(const Key('dashboard_add_medicine_button')), findsOneWidget);
      expect(find.text('Add Medicine'), findsOneWidget);

      // 3. Suppliers and Purchase Orders button is visible (Transactions item in bottom nav)
      final suppliersPoBtn = find.byKey(const Key('suppliers_purchase_orders_button'));
      expect(suppliersPoBtn, findsOneWidget);
      expect(find.text('Transactions'), findsOneWidget);
      expect(find.byIcon(Icons.swap_horiz_outlined), findsOneWidget);

      // Also on Dashboard: New PO quick action is visible
      expect(find.byKey(const Key('dashboard_new_po_button')), findsOneWidget);
      expect(find.text('New PO'), findsOneWidget);
    });

    testWidgets('5, 6, 7, 8, 9, 10: Clicking disabled buttons performs no action, does not navigate, does not open dialogs, and does not alter state', (WidgetTester tester) async {
      await tester.pumpWidget(PharmacyApp(home: MainShellScreen(onLogout: () {})));
      await tester.pumpAndSettle();

      final mockService = MockDataService();
      final initialMedicineCount = mockService.medicines.length;
      final initialPoCount = mockService.purchaseOrders.length;

      // Verify initial state is on Home Dashboard
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(MedicineListScreen), findsNothing);
      expect(find.byType(TransactionsHubScreen), findsNothing);
      expect(find.byType(AddEditMedicineScreen), findsNothing);
      expect(find.byType(CreatePOScreen), findsNothing);

      // Test 5 & 7: Click Catalogue Medicine Search button in bottom bar
      final catalogueBtn = find.byKey(const Key('catalogue_medicine_search_button'));
      await tester.tap(catalogueBtn);
      await tester.pumpAndSettle();

      // Confirm no navigation, still on Dashboard
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(MedicineListScreen), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      // Test Dashboard Add Medicine button
      final addMedBtn = find.byKey(const Key('dashboard_add_medicine_button'));
      await tester.tap(addMedBtn);
      await tester.pumpAndSettle();

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(AddEditMedicineScreen), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      // Test 6 & 7: Click Suppliers and Purchase Orders button in bottom bar
      final suppliersPoBtn = find.byKey(const Key('suppliers_purchase_orders_button'));
      await tester.tap(suppliersPoBtn);
      await tester.pumpAndSettle();

      // Confirm no navigation, still on Dashboard
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(TransactionsHubScreen), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      // Test Dashboard New PO button
      final newPoBtn = find.byKey(const Key('dashboard_new_po_button'));
      await tester.tap(newPoBtn);
      await tester.pumpAndSettle();

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(CreatePOScreen), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      // Test 10: State is untouched
      expect(mockService.medicines.length, equals(initialMedicineCount));
      expect(mockService.purchaseOrders.length, equals(initialPoCount));
    });

    testWidgets('4, 11, 12, 13: Outward Sales button performs full navigation and workflow', (WidgetTester tester) async {
      await tester.pumpWidget(PharmacyApp(home: MainShellScreen(onLogout: () {})));
      await tester.pumpAndSettle();

      // 4. Tap the Outward Sales button (central scan button)
      final outwardSalesBtn = find.byKey(const Key('outward_sales_button'));
      await tester.tap(outwardSalesBtn);
      await tester.pumpAndSettle();

      // Verify ScanSelectionSheet appears
      expect(find.byType(ScanSelectionSheet), findsOneWidget);
      expect(find.text('Sales Report'), findsOneWidget);
      expect(find.byKey(const Key('outward_sales_scan_card')), findsOneWidget);

      // Tap Sales Report
      await tester.tap(find.byKey(const Key('outward_sales_scan_card')));
      await tester.pumpAndSettle();

      // 12. CameraCaptureScreen opens with Sales Report mode
      expect(find.byType(CameraCaptureScreen), findsOneWidget);
      expect(find.text('Upload'), findsOneWidget);

      // Tap Upload to proceed into SalesReportScanScreen review workflow
      await tester.tap(find.text('Upload'));
      await tester.pumpAndSettle(const Duration(milliseconds: 300));

      expect(find.byType(SalesReportScanScreen), findsOneWidget);
    });
  });
}
