import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/theme/brand_colors.dart';
import 'package:pharmacy_app/core/ui/app_top_bar.dart';

Color? _iconColour(WidgetTester tester, IconData icon) {
  final ctx = tester.element(find.byIcon(icon));
  final rich = tester.widget<RichText>(
    find.descendant(of: find.byIcon(icon), matching: find.byType(RichText)),
  );
  return rich.text.style?.color ?? IconTheme.of(ctx).color;
}

void main() {
  testWidgets('back button and actions passed by a screen are white', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          appBar: AppTopBar(
            title: 'Create Draft PO',
            showLanguageToggle: false,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () {},
            ),
            actions: [
              IconButton(icon: const Icon(Icons.refresh), onPressed: () {}),
            ],
          ),
        ),
      ),
    );
    expect(_iconColour(tester, Icons.arrow_back_rounded), BrandColors.onHeader);
    expect(_iconColour(tester, Icons.refresh), BrandColors.onHeader);
  });
}
