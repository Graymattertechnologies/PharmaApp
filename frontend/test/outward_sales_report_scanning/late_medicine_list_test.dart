import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/models/medicine.dart';
import 'package:pharmacy_app/core/services/mock_data_service.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/screens/sales_report_scan_screen.dart';

void main() {
  testWidgets('a saved strip size is used even when the medicine list loads after the scan', (tester) async {
    tester.view.physicalSize = const Size(500, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: SalesReportScanScreen(
          aiScanResponse: {
            'items': [
              {
                'medicine_name': 'Zzlate 650',
                'matched_product_id': 'P-LATE',
                'matched_product_name': 'Zzlate 650',
                'matched_base_unit': 'tablet',
                'quantity': 2,
                'quantity_unit': 'strip',
                'available_quantity': 100,
              },
            ],
          },
        ),
      ),
    );
    await tester.pump();
    // Not loaded yet: it asks instead of assuming 10.
    expect(find.text('-2 strips to deduct'), findsOneWidget);

    MockDataService().addMedicine(
      const Medicine(
        productId: 'P-LATE',
        name: 'Zzlate 650',
        genericName: 'Zzlate',
        strength: '',
        form: 'tablet',
        category: 'medicine',
        manufacturer: '',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 15,
      ),
    );
    await tester.pump();
    expect(find.text('-30 tablets to deduct'), findsOneWidget);
  });
}
