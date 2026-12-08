import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/features/dashboard/screens/dashboard_frame.dart';
import 'package:pharmacy_app/widgets/today_reports_card.dart';

void main() {
  testWidgets('Home card opens the dashboard on the chosen tab', (tester) async {
    final opened = <Object?>[];
    await tester.pumpWidget(MaterialApp(
      home: const Scaffold(body: TodayReportsCard(shopName: 'MediShop')),
      onGenerateRoute: (settings) {
        opened.add(settings.arguments);
        return MaterialPageRoute(builder: (_) => const Scaffold(body: Text('dashboard')));
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text('Today & reports'), findsOneWidget);
    expect(find.text("Today's tasks"), findsOneWidget);
    expect(find.text('Daily summary'), findsOneWidget);
    expect(find.text('Purchases'), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_open_summary')));
    await tester.pumpAndSettle();
    expect(opened.last, DashboardTab.summary);
    expect(DashboardShop.name, 'MediShop');
  });
}
