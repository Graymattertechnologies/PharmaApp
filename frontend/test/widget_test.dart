import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/main.dart';

void main() {
  testWidgets('Pharmacy app mobile view smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const PharmacyApp());
    await tester.pumpAndSettle();

    // Verify that the title and module 2 elements are present.
    expect(find.text('Pharmacy Store'), findsOneWidget);
    expect(find.text('• Module 2'), findsOneWidget);
    expect(find.text('Unit Converter'), findsOneWidget);
  });
}
