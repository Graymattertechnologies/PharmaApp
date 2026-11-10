import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/main.dart';
import 'package:pharmacy_app/modules/catalogue_search_units/models/medicine_model.dart';
import 'package:pharmacy_app/modules/catalogue_search_units/module.dart';
import 'package:pharmacy_app/modules/catalogue_search_units/services/catalogue_service.dart';
import 'package:pharmacy_app/modules/catalogue_search_units/widgets/pack_unit_converter_card.dart';

void main() {
  group('Medicine Model & Conversions (Module 2)', () {
    test('Pure conversion formulas enforce golden ratio rules', () {
      // 1. Packs to base units
      expect(CatalogueService.packsToUnits(3, 15), 45);
      expect(CatalogueService.packsToUnits(10, 10), 100);
      expect(CatalogueService.packsToUnits(0, 10), 0);
      expect(() => CatalogueService.packsToUnits(5, 0), throwsArgumentError);

      // 2. Base units to packs + loose units
      final r1 = CatalogueService.unitsToPacks(293, 15);
      expect(r1.packs, 19);
      expect(r1.looseUnits, 8);

      final r2 = CatalogueService.unitsToPacks(100, 10);
      expect(r2.packs, 10);
      expect(r2.looseUnits, 0);

      expect(() => CatalogueService.unitsToPacks(100, -1), throwsArgumentError);

      // 3. Loose unit price
      expect(CatalogueService.looseUnitPrice(150.0, 15), 10.0);
      expect(CatalogueService.looseUnitPrice(125.50, 10), 12.55);
      expect(() => CatalogueService.looseUnitPrice(100.0, 0), throwsArgumentError);
    });

    test('Medicine model serializes and deserializes correctly', () {
      const med = Medicine(
        productId: 'MED-000101',
        name: 'Dolo 650',
        genericName: 'Paracetamol',
        strength: '650 mg',
        form: 'Tablet',
        category: 'Medicine',
        manufacturer: 'Micro Labs Ltd',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 15,
        currentStock: 450,
        lowStockThreshold: 100,
        isActive: true,
      );

      expect(med.conversionSummary, '1 strip = 15 tablets');
      expect(med.stockInPacksSummary, '30 strips');
      expect(med.isLowStock, false);

      final json = med.toJson();
      expect(json['id'], 'MED-000101');
      expect(json['brand_name'], 'Dolo 650');
      expect(json['units_per_pack'], 15);

      final fromJson = Medicine.fromJson(json);
      expect(fromJson.productId, 'MED-000101');
      expect(fromJson.name, 'Dolo 650');
      expect(fromJson.unitsPerPack, 15);
      expect(fromJson.isActive, true);
    });
  });

  group('CatalogueService Operations (Module 2)', () {
    late CatalogueService service;

    setUp(() {
      service = CatalogueService();
    });

    test('Initializes with default seed medicines', () {
      expect(service.medicines.isNotEmpty, true);
      expect(service.totalMedicines, greaterThanOrEqualTo(8));
      expect(service.activeMedicinesCount, greaterThanOrEqualTo(7));
    });

    test('Ranked search matches name, generic name, category, manufacturer, ID', () {
      // 1. Match by Brand Name
      final doloResults = service.search(query: 'Dolo');
      expect(doloResults.any((m) => m.name.contains('Dolo')), true);

      // 2. Match by Generic Name
      final paraResults = service.search(query: 'Paracetamol');
      expect(paraResults.any((m) => m.genericName.contains('Paracetamol')), true);

      // 3. Match by Product ID
      final idResults = service.search(query: 'MED-000101');
      expect(idResults.length, 1);
      expect(idResults.first.productId, 'MED-000101');

      // 4. Match by Manufacturer
      final alembicResults = service.search(query: 'Alembic');
      expect(alembicResults.any((m) => m.manufacturer.contains('Alembic')), true);
    });

    test('Duplicate active detection rule strictly checks (name, strength, form)', () {
      // Dolo 650 Tablet is an active seed item
      expect(
        service.hasDuplicateActive(
          name: 'Dolo 650',
          strength: '650 mg',
          form: 'Tablet',
        ),
        true,
      );

      // Same name but different strength is valid (not a duplicate)
      expect(
        service.hasDuplicateActive(
          name: 'Dolo 650',
          strength: '500 mg',
          form: 'Tablet',
        ),
        false,
      );

      // Same name but different form is valid (not a duplicate)
      expect(
        service.hasDuplicateActive(
          name: 'Dolo 650',
          strength: '650 mg',
          form: 'Syrup',
        ),
        false,
      );
    });

    test('Add medicine generates stable product ID and updates state', () async {
      final initialCount = service.totalMedicines;
      final newMed = await service.addMedicine(
        name: 'TestCillin 500',
        genericName: 'Testcillin Sodium',
        strength: '500 mg',
        form: 'Tablet',
        category: 'Medicine',
        manufacturer: 'Test Labs',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 10,
        initialStock: 100,
        lowStockThreshold: 20,
      );

      expect(newMed.productId.startsWith('MED-'), true);
      expect(service.totalMedicines, initialCount + 1);
      expect(service.getByProductId(newMed.productId), isNotNull);

      // Duplicate addition throws
      expect(
        () => service.addMedicine(
          name: 'TestCillin 500',
          genericName: 'Testcillin Sodium',
          strength: '500 mg',
          form: 'Tablet',
          category: 'Medicine',
          manufacturer: 'Test Labs',
          packUnit: 'strip',
          saleUnit: 'tablet',
          unitsPerPack: 10,
        ),
        throwsA(isA<Exception>()),
      );
    });

    test('Soft deactivation preserves history without deleting', () async {
      final med = service.medicines.firstWhere((m) => m.isActive);
      final pid = med.productId;

      await service.deactivateMedicine(pid);
      final updated = service.getByProductId(pid);
      expect(updated?.isActive, false);

      // Still retrievable
      expect(service.getByProductId(pid), isNotNull);

      // Reactivation works
      await service.reactivateMedicine(pid);
      expect(service.getByProductId(pid)?.isActive, true);
    });
  });

  group('UI & Widget Tests (Module 2)', () {
    testWidgets('PackUnitConverterCard renders and performs calculations', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PackUnitConverterCard(
              packUnit: 'strip',
              saleUnit: 'tablet',
              unitsPerPack: 10,
              samplePackPrice: 150.0,
              isInteractive: true,
            ),
          ),
        ),
      );

      expect(find.text('Pack & Unit Conversion Math'), findsOneWidget);
      expect(find.text('×10 Ratio'), findsOneWidget);
      expect(find.text('30 tablets'), findsOneWidget);
      expect(find.text('₹15.00 / tablet'), findsOneWidget);
    });

    testWidgets('CatalogueModuleScreen renders tabs, search bar, and FAB', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: CatalogueModuleScreen(),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Pharmacy Store'), findsOneWidget);
      expect(find.text('• Module 2'), findsOneWidget);
      expect(find.text('Unit Converter'), findsOneWidget);
      expect(find.text('Rules & Invariants'), findsOneWidget);
      expect(find.text('Add Medicine'), findsOneWidget);
    });

    testWidgets('PharmacyApp opens CatalogueModuleScreen directly in mobile view', (WidgetTester tester) async {
      await tester.pumpWidget(
        const PharmacyApp(),
      );

      await tester.pumpAndSettle();

      expect(find.text('Pharmacy Store'), findsOneWidget);
      expect(find.text('• Module 2'), findsOneWidget);
      expect(find.text('Unit Converter'), findsOneWidget);
      expect(find.text('Add Medicine'), findsOneWidget);
    });
  });
}
