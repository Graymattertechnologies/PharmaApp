import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/services/mock_data_service.dart';
import 'package:pharmacy_app/features/manual_transaction/screens/manual_transaction_screen.dart';

void main() {
  testWidgets('one box for an item counted one by one, two for tablets', (tester) async {
    tester.view.physicalSize = const Size(500, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final all = MockDataService().medicines;
    final single = all.firstWhere((m) => m.unitsPerPack == 1 && m.currentStock > 0);
    final tablets = all.firstWhere((m) => m.saleUnit == 'tablet' && m.currentStock > 0);

    await tester.pumpWidget(const MaterialApp(home: ManualTransactionScreen()));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.textContaining(single.name).first);
    await tester.pump();
    await tester.tap(find.textContaining(tablets.name).first);
    await tester.pump();
    await tester.tap(find.textContaining(RegExp('Quantities|Review Transaction|Next|Continue')).last);
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Pieces'), findsOneWidget);
    expect(find.text('Packs'), findsNothing);
    expect(find.text('Total: 1 piece'), findsOneWidget);
    expect(find.text('Strips'), findsOneWidget);
    expect(find.text('Tablets'), findsOneWidget);
  });
}
