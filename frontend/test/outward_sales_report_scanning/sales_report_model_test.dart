import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/models/sales_report.dart';

void main() {
  group('SalesReport and SalesLineItem Models', () {
    test('Calculates loose units for strip packaging correctly', () {
      final line = SalesLineItem(
        id: 'line-1',
        originalOcrText: 'Dolo 650 3 strips',
        matchedProductId: 'MED-000101',
        matchedProductName: 'Dolo 650',
        genericName: 'Paracetamol',
        confidenceScore: 0.95,
        quantity: 3,
        unit: 'strip',
        unitsPerPack: 15,
        packUnit: 'strip',
      );

      // 3 strips x 15 tablets/strip = 45 loose tablets
      expect(line.calculatedLooseUnits, equals(45));
      expect(line.confidence, equals(MatchConfidence.high));
      expect(line.isMatched, isTrue);
      expect(line.needsResolution, isFalse);
    });

    test('Identifies low confidence or missing product ID as needing resolution', () {
      final line = SalesLineItem(
        id: 'line-2',
        originalOcrText: 'Unclear brand 2 boxes',
        matchedProductId: '',
        confidenceScore: 0.45,
        quantity: 2,
        unit: 'box',
      );

      expect(line.confidence, equals(MatchConfidence.low));
      expect(line.isMatched, isFalse);
      expect(line.needsResolution, isTrue);
    });

    test('Calculates report-level statistics accurately', () {
      final line1 = SalesLineItem(
        id: 'l-1',
        originalOcrText: 'Crocin 500 2 strips',
        matchedProductId: 'MED-000456',
        matchedProductName: 'Crocin 500',
        confidenceScore: 0.92,
        quantity: 2,
        unit: 'strip',
        unitsPerPack: 10,
        reviewStatus: SalesLineReviewStatus.accepted,
      );

      final line2 = SalesLineItem(
        id: 'l-2',
        originalOcrText: 'Pan 40 10 tablets',
        matchedProductId: 'MED-000103',
        matchedProductName: 'Pan 40',
        confidenceScore: 0.85,
        quantity: 10,
        unit: 'tablet',
        unitsPerPack: 1,
        reviewStatus: SalesLineReviewStatus.accepted,
      );

      final report = SalesReport(
        id: 'SR-TEST-001',
        reportReference: 'REF-2026-11-06',
        reportDate: DateTime(2026, 11, 6),
        status: SalesReportStatus.pendingReview,
        selectedFileName: 'scan.jpg',
        selectedFileSize: '200 KB',
        lines: [line1, line2],
        authorizer: 'Pharmacist Jane',
      );

      expect(report.totalLines, equals(2));
      expect(report.unresolvedLinesCount, equals(0));
      // line1: 2*10=20, line2: 10*1=10 -> total 30 loose units
      expect(report.totalLooseUnitsDeducted, equals(30));
    });

    test('Parses fromBackendJson correctly', () {
      final backendJson = {
        'id': 'backend-line',
        'raw_text': 'Azithral 500 2 strips',
        'matched_product_id': 'MED-AZ-500',
        'matched_brand_name': 'Azithral 500',
        'generic_name': 'Azithromycin',
        'quantity_entered': 2,
        'unit_entered': 'strip',
        'converted_base_quantity': 20,
        'batch_allocated': 'B-AZ-2024',
        'units_per_pack': 10,
      };

      final parsed = SalesLineItem.fromBackendJson(backendJson, 1);
      expect(parsed.matchedProductId, equals('MED-AZ-500'));
      expect(parsed.matchedProductName, equals('Azithral 500'));
      expect(parsed.quantity, equals(20)); // converted_base_quantity taken
      expect(parsed.batchNumber, equals('B-AZ-2024'));
    });
  });
}

