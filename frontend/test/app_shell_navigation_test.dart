import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/widgets/app_shell.dart';

Future<void> _pumpShell(WidgetTester tester, {int tab = AppTab.home}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: AppShell(selectedTab: tab, body: const Text('page body')),
      routes: {
        '/stock': (_) => const Scaffold(body: Text('stock hub')),
        '/new-bill': (_) => const Scaffold(body: Text('new bill screen')),
      },
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('owner bar: Home, Stock, Record, Purchases, Customers',
      (tester) async {
    await _pumpShell(tester);
    for (final label in ['Home', 'Stock', 'Record', 'Purchases', 'Customers']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Settings moved to the profile button in the top bar.
    expect(find.text('Settings'), findsNothing);
    expect(find.byKey(const Key('header_profile')), findsOneWidget);
    expect(find.byKey(const Key('header_sync')), findsOneWidget);
    // The old floating New Bill bar is gone.
    expect(find.text('New Bill'), findsNothing);
  });

  testWidgets('＋ opens the record sheet with three counter actions', (tester) async {
    await _pumpShell(tester);
    await tester.tap(find.byKey(const Key('nav_record')));
    await tester.pumpAndSettle();
    expect(find.text('Record something'), findsOneWidget);
    for (final key in [
      'record_new_bill',
      'record_scan_supplier_bill',
      'record_scan_sales_register',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: key);
    }
    expect(find.byKey(const Key('record_adjust_stock')), findsNothing);
    expect(find.text('Add or adjust stock'), findsNothing);
    await tester.tap(find.byKey(const Key('record_new_bill')));
    await tester.pumpAndSettle();
    expect(find.text('new bill screen'), findsOneWidget);
  });

  testWidgets('Stock tab opens the stock hub', (tester) async {
    await _pumpShell(tester);
    await tester.tap(find.text('Stock'));
    await tester.pumpAndSettle();
    expect(find.text('stock hub'), findsOneWidget);
  });
}
