import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/l10n/strings.dart';
import 'package:pharmacy_app/widgets/record_action_sheet.dart';

void main() {
  tearDown(() => AppLanguage.current = 'en');

  for (final lang in ['en', 'te', 'hi', 'kn', 'ml', 'ta']) {
    testWidgets('three equal full-width options on a small phone in $lang', (
      tester,
    ) async {
      AppLanguage.current = lang;
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => RecordActionSheet.show(context),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final key in [
        'record_new_bill',
        'record_scan_supplier_bill',
        'record_scan_sales_register',
      ]) {
        expect(tester.getSize(find.byKey(Key(key))).width, 288);
      }
    });
  }
}
