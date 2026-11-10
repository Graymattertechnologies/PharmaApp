import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/models/sales_report.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/providers/sales_report_provider.dart';

void main() {
  group('SalesReportProvider State Management', () {
    late SalesReportProvider provider;
    late SalesReport testReport;

    setUp(() {
      provider = SalesReportProvider();
      testReport = SalesReport(
        id: 'SR-PROV-1',
        reportReference: 'REF-PROV-1',
        reportDate: DateTime(2026, 11, 6),
        status: SalesReportStatus.pendingReview,
        selectedFileName: 'scan_report.jpg',
        selectedFileSize: '150 KB',
        lines: [
          SalesLineItem(
            id: 'line-unmatched',
            originalOcrText: 'Unmatched 5 tabs',
            matchedProductId: '',
            confidenceScore: 0.3,
            quantity: 5,
            unit: 'tablet',
            reviewStatus: SalesLineReviewStatus.unresolved,
          ),
        ],
        authorizer: 'Pharmacist Jane',
      );
    });

    test('Initial state is idle and has no active report', () {
      expect(provider.isLoading, isFalse);
      expect(provider.errorMessage, isNull);
      expect(provider.activeReport, isNull);
      expect(provider.reports, isEmpty);
    });

    test('Sets and clears active report correctly', () {
      provider.setActiveReport(testReport);
      expect(provider.activeReport, equals(testReport));
      expect(provider.activeReport!.reportReference, equals('REF-PROV-1'));

      provider.setActiveReport(null);
      expect(provider.activeReport, isNull);
    });

    test('Updates line item with manual catalogue resolution and notifies listeners', () {
      provider.setActiveReport(testReport);

      bool notified = false;
      provider.addListener(() {
        notified = true;
      });

      provider.updateLineItem(
        lineIndex: 0,
        productId: 'MED-000101',
        brandName: 'Dolo 650',
        genericName: 'Paracetamol',
        quantity: 2,
        unit: 'strip',
        conversionFactor: 15,
      );

      expect(notified, isTrue);
      final updatedLine = provider.activeReport!.lines[0];
      expect(updatedLine.matchedProductId, equals('MED-000101'));
      expect(updatedLine.matchedProductName, equals('Dolo 650'));
      expect(updatedLine.confidenceScore, equals(1.0));
      expect(updatedLine.reviewStatus, equals(SalesLineReviewStatus.manuallyResolved));
      expect(updatedLine.quantity, equals(2));
      expect(updatedLine.unit, equals('strip'));
      expect(updatedLine.unitsPerPack, equals(15));
      expect(updatedLine.calculatedLooseUnits, equals(30));
    });

    test('Sets list of reports and clears error', () {
      provider.setReports([testReport]);
      expect(provider.reports.length, equals(1));

      provider.clearError();
      expect(provider.errorMessage, isNull);
    });
  });
}

