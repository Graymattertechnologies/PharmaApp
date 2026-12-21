import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/models/purchase_order.dart';
import 'package:pharmacy_app/core/models/supplier.dart';
import 'package:pharmacy_app/features/purchase_orders/screens/po_review_screen.dart';

void main() {
  testWidgets('Review Purchase Order buttons show readable one-line labels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        // Same seed colour as the app, whose default button text is teal.
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF0F766E),
            primary: const Color(0xFF0F766E),
          ),
        ),
        home: POReviewScreen(
          supplier: const Supplier(
            id: 'sup-002',
            supplierCode: 'SUP-000002',
            name: 'Sri Venkateswara Pharma Distributors',
            phone: '',
          ),
          items: const [
            POLineItem(
              lineId: 'l1',
              productId: 'MED-1',
              productName: 'Dolo 650 Tablet',
              unitOfPurchase: 'strip',
              orderedQuantity: 10,
              expectedUnitRate: 50,
            ),
          ],
          orderDate: DateTime(2026, 12, 18),
        ),
      ),
    );
    await tester.pump();

    // A long supplier name fits (no overflow) and a blank phone is hidden.
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Phone:'), findsNothing);

    final place = find.text('Confirm & Place Order');
    expect(place, findsOneWidget);
    final button = tester.widget<ElevatedButton>(
      find.ancestor(of: place, matching: find.byType(ElevatedButton)),
    );
    final states = <WidgetState>{};
    final fg = button.style!.foregroundColor!.resolve(states);
    final bg = button.style!.backgroundColor!.resolve(states);
    expect(fg, Colors.white);
    expect(fg, isNot(bg));

    // "Save as Draft" stays on one line, as tall as the main button.
    final draft = find.text('Save as Draft');
    expect(tester.getSize(draft).height, lessThan(30));
    final draftButton = find.ancestor(of: draft, matching: find.byType(OutlinedButton));
    expect(tester.getSize(draftButton).height, 48);
  });
}
