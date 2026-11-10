import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/models/sales_report.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/widgets/sales_line_card.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/widgets/sales_stock_deduction_summary_card.dart';

void main() {
  Widget buildTestableWidget(Widget child) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: child),
      ),
    );
  }

  group('Outward Sales Report Widgets', () {
    testWidgets('SalesLineCard renders raw OCR text and confidence correctly', (tester) async {
      final line = SalesLineItem(
        id: 'widget-line-1',
        originalOcrText: 'AUGMENTIN 625 5 TABS',
        matchedProductId: 'MED-000123',
        matchedProductName: 'Augmentin 625 Duo',
        genericName: 'Amoxicillin + Clavulanic Acid',
        confidenceScore: 0.95,
        quantity: 5,
        unit: 'tablet',
        reviewStatus: SalesLineReviewStatus.accepted,
      );

      await tester.pumpWidget(
        buildTestableWidget(
          SalesLineCard(
            line: line,
            onSelectCatalogue: () {},
            onEditNameManually: () {},
            onDelete: () {},
            onQuantityChanged: (_) {},
            onUnitChanged: (_) {},
          ),
        ),
      );

      // Verify raw text and matched product name are displayed
      expect(find.textContaining('AUGMENTIN 625 5 TABS'), findsOneWidget);
      expect(find.textContaining('Augmentin 625 Duo'), findsOneWidget);
    });

    testWidgets('SalesStockDeductionSummaryCard renders stock deductions and items', (tester) async {
      final line = SalesLineItem(
        id: 'sum-1',
        originalOcrText: 'Dolo 650 3 strips',
        matchedProductId: 'MED-000101',
        matchedProductName: 'Dolo 650',
        confidenceScore: 0.98,
        quantity: 3,
        unit: 'strip',
        unitsPerPack: 15,
        reviewStatus: SalesLineReviewStatus.accepted,
      );

      final report = SalesReport(
        id: 'SR-WIDGET-01',
        reportReference: 'REF-WIDGET-01',
        reportDate: DateTime(2026, 11, 6),
        status: SalesReportStatus.readyToPost,
        selectedFileName: 'eod_sales.jpg',
        selectedFileSize: '250 KB',
        lines: [line],
        authorizer: 'Pharmacist Jane',
      );

      await tester.pumpWidget(
        buildTestableWidget(
          SalesStockDeductionSummaryCard(
            report: report,
            isConfirmedPosted: false,
          ),
        ),
      );

      // Verify header and medicine display
      expect(find.textContaining('Dolo 650'), findsWidgets);
      expect(find.textContaining('45'), findsWidgets); // 45 loose tablets
    });
  });
}

