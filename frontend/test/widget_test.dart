import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/main.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/services/supplier_po_service.dart';

void main() {
  setUp(() {
    SupplierPOService().resetLocal();
  });

  testWidgets('Pharmacy app main shell smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const PharmacyApp());
    await tester.pumpAndSettle();

    // Verify store title and main navigation elements
    expect(find.text('Sri Balaji Medical Store'), findsWidgets);
    expect(find.text('Home'), findsWidgets);
    expect(find.text('Transactions'), findsWidgets);
  });
}
