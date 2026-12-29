import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/models/medicine.dart';
import 'package:pharmacy_app/core/utils/sale_units.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/models/sales_report.dart';
import 'package:pharmacy_app/modules/outward_sales_report_scanning/widgets/sales_line_card.dart';

SalesLineItem _line(String name, String saleUnit, String unit, {int qty = 1, int perPack = 1}) => SalesLineItem(
      id: name,
      originalOcrText: name,
      matchedProductId: 'P-$name',
      matchedProductName: name,
      genericName: name,
      confidenceScore: 1,
      quantity: qty,
      unit: unit,
      saleUnit: saleUnit,
      unitsPerPack: perPack,
      shopStock: 27,
      shopStockProductId: 'P-$name',
    );

Medicine _medicine(String name, String saleUnit, String packUnit, int perPack) => Medicine(
      productId: name,
      name: name,
      genericName: name,
      strength: '',
      form: '',
      category: '',
      manufacturer: '',
      packUnit: packUnit,
      saleUnit: saleUnit,
      unitsPerPack: perPack,
    );

void main() {
  Future<void> show(WidgetTester tester, SalesLineItem line, [ValueChanged<String>? onUnit]) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SalesLineCard(
                line: line,
                onSelectCatalogue: () {},
                onEditNameManually: () {},
                onDelete: () {},
                onQuantityChanged: (_) {},
                onUnitChanged: onUnit ?? (_) {},
              ),
            ),
          ),
        ),
      );

  test('the saved unit wins; the name decides only when it says tablet', () {
    expect(SaleUnits.resolve('BOTTLE', 'Benadryl Cough Syrup 150ml'), 'bottle');
    expect(SaleUnits.resolve('PIECE', 'Accu-Chek Active Test Strips'), 'piece');
    expect(SaleUnits.resolve('TABLET', 'Panthor Syrup'), 'bottle');
    expect(SaleUnits.resolve('TABLET', 'PANKAJKASTURI SYP'), 'bottle');
    expect(SaleUnits.resolve('TABLET', 'ANOVATE OIN'), 'tube');
    expect(SaleUnits.resolve('TABLET', 'SUFRATE LA CREAM'), 'tube');
    expect(SaleUnits.resolve('TABLET', 'ECOSPRIN AV 75 CAP'), 'capsule');
    expect(SaleUnits.resolve(null, 'Dispovan Syringe 5ml'), 'piece');
    expect(SaleUnits.resolve('tablets', 'CTD M-6.25/25 TAB'), 'tablet');
    expect(SaleUnits.resolve('TABLET', 'Crocin Advance 500'), 'tablet');
  });

  test('counts read naturally', () {
    expect(SaleUnits.count(1, 'BOTTLE'), '1 bottle');
    expect(SaleUnits.count(27, 'bottle'), '27 bottles');
    expect(SaleUnits.count(5, 'ml'), '5 ml');
  });

  test('the unit on the register is fitted to the medicine', () {
    expect(SalesLineItem.fitUnit('tablets', 'bottle'), 'bottle');
    expect(SalesLineItem.fitUnit('strip', 'piece'), 'piece');
    expect(SalesLineItem.fitUnit('unknown', 'tube'), 'tube');
    expect(SalesLineItem.fitUnit('strips', 'tablet'), 'strip');
    expect(SalesLineItem.fitUnit('tablets', 'capsule'), 'capsule');
    // Only the shopkeeper can tell how many these are.
    expect(SalesLineItem.fitUnit('box', 'piece', packUnit: 'box', unitsPerPack: 100), 'unknown');
    expect(SalesLineItem.fitUnit('bottle', 'tablet'), 'unknown');
  });

  test('only tablets and capsules are multiplied by the strip size', () {
    expect(_line('Dolo', 'tablet', 'strip', qty: 2, perPack: 15).deductionText, '30 tablets');
    expect(_line('Becosules', 'capsule', 'strip', qty: 1, perPack: 20).deductionText, '20 capsules');
    expect(_line('Dispovan', 'piece', 'strip', qty: 10, perPack: 100).deductionText, '10 pieces');
  });

  test('changing the matched medicine changes the unit', () {
    final line = _line('Dolo', 'tablet', 'strip', qty: 2, perPack: 15);
    line.useUnitsOf(_medicine('Benadryl', 'bottle', 'bottle', 1));
    expect(line.unit, 'bottle');
    expect(line.deductionText, '2 bottles');
  });

  testWidgets('a syrup shows Bottle only', (tester) async {
    await show(tester, _line('Benadryl', 'bottle', 'bottle'));
    expect(find.text('Bottle'), findsOneWidget);
    expect(find.text('Strip'), findsNothing);
    expect(find.text('Tablet'), findsNothing);
    expect(find.text('Available: 27 bottles'), findsOneWidget);
    expect(find.text('-1 bottle to deduct'), findsOneWidget);
  });

  testWidgets('a capsule offers Strip and Capsule', (tester) async {
    String? picked;
    await show(tester, _line('Becosules', 'capsule', 'strip', perPack: 20), (u) => picked = u);
    expect(find.text('(1 strip × 20 capsules)'), findsOneWidget);
    await tester.tap(find.text('Capsule'));
    expect(picked, 'capsule');
  });

  test('a strip is not counted until its size is known', () {
    final line = _line('Crocin', 'tablet', 'strip', qty: 2, perPack: 10)..stripSizeKnown = false;
    expect(line.needsStripSize, isTrue);
    expect(line.needsResolution, isTrue);
    expect(line.deductionText, '2 strips');

    line.setStripSize(15);
    expect(line.needsStripSize, isFalse);
    expect(line.deductionText, '30 tablets');

    line.setStripSize(null);
    expect(line.needsStripSize, isTrue);

    // Loose tablets never need it.
    line.unit = 'tablet';
    expect(line.needsStripSize, isFalse);
    expect(line.deductionText, '2 tablets');
  });

  testWidgets('the strip size can be typed on the card', (tester) async {
    final line = _line('Crocin', 'tablet', 'strip', qty: 2, perPack: 10)..stripSizeKnown = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: SalesLineCard(
                line: line,
                onSelectCatalogue: () {},
                onEditNameManually: () {},
                onDelete: () {},
                onQuantityChanged: (_) {},
                onUnitChanged: (u) => setState(() => line.unit = u),
                onStripSizeChanged: (n) => setState(() => line.setStripSize(n)),
              ),
            ),
          ),
        ),
      ),
    );
    final box = find.byKey(const Key('strip-size'));
    expect(find.textContaining('How many are in 1 strip?'), findsOneWidget);
    await tester.enterText(box, '15');
    await tester.pump();
    expect(find.textContaining('How many are in 1 strip?'), findsNothing);
    expect(find.text('-30 tablets to deduct'), findsOneWidget);
    await tester.enterText(box, '');
    await tester.pump();
    expect(find.text('-2 strips to deduct'), findsOneWidget);
    await tester.tap(find.text('Tablet'));
    await tester.pump();
    expect(box, findsNothing);
  });
}
