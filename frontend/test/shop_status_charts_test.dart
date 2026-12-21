import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/screens/dashboard_screen.dart';
import 'package:pharmacy_app/widgets/shop_status_charts.dart';

void main() {
  test('the scale counts in whole shops at any size', () {
    expect([0, 2, 4].map(shopAxisStep), everyElement(1));
    expect(shopAxisStep(7), 2);
    expect(shopAxisStep(18), 5);
    expect(shopAxisStep(264), 100);
    for (var max = 0; max < 3000; max++) {
      expect(max / shopAxisStep(max), lessThanOrEqualTo(4));
    }
  });

  Future<void> show(WidgetTester tester, Map<String, dynamic> stats, {ValueChanged<String>? onOpen}) async {
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ShopStatusCharts(stats: stats, onOpenStatus: onOpen ?? (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String center(WidgetTester t) => t.widget<Text>(find.byKey(const Key('shop_charts_center'))).data!;
  List<double> bars(WidgetTester t) => [
    for (final g in t.widget<BarChart>(find.byType(BarChart)).data.barGroups) g.barRods.first.toY,
  ];

  testWidgets('both charts follow the numbers', (tester) async {
    await show(tester, {'active': 3, 'pending': 1, 'suspended': 0});
    expect(center(tester), '4');
    expect(bars(tester), [3, 1, 0]);
    expect(find.text('75%'), findsOneWidget);
    await show(tester, {'active': 120, 'pending': 60, 'suspended': 20});
    expect(center(tester), '200');
    expect(bars(tester), [120, 60, 20]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no shops is shown as none', (tester) async {
    await show(tester, {});
    expect(center(tester), '0');
    expect(find.text('No shops yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a column selects its status and a row opens its shops', (tester) async {
    String? opened;
    await show(tester, {'active': 3, 'pending': 1, 'suspended': 0}, onOpen: (s) => opened = s);
    final box = tester.getRect(find.byType(BarChart));
    final labelX = tester.getCenter(find.descendant(of: find.byType(BarChart), matching: find.text('Active'))).dx;
    await tester.tapAt(Offset(labelX, box.bottom - 50));
    await tester.pumpAndSettle();
    expect(center(tester), '75%');
    // Clicking with a mouse, which points at the column first, keeps it too.
    await tester.tapAt(Offset(labelX, box.bottom - 50));
    await tester.pumpAndSettle();
    expect(center(tester), '4');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(Offset(labelX, box.bottom - 50));
    await tester.pumpAndSettle();
    expect(center(tester), '75%');
    await mouse.down(Offset(labelX, box.bottom - 50));
    await mouse.up();
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(center(tester), '75%');
    await tester.tap(find.byKey(const Key('shop_status_pending')));
    expect(opened, 'PENDING');
  });

  testWidgets('Home updates by itself and keeps the numbers if that fails', (tester) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ApiSession.accessToken = 't';
    ApiSession.user = {'_id': 'u', 'role': 'SUPER_ADMIN'};
    addTearDown(ApiSession.clear);
    var active = 2;
    var fail = false;
    final client = MockClient((r) async {
      if (fail) return http.Response('{}', 500);
      if (r.url.path.endsWith('/stats')) {
        return http.Response(
          jsonEncode({'active': active, 'pending': 0, 'suspended': 0, 'total': active}),
          200,
        );
      }
      return http.Response('{"items": []}', 200);
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(home: DashboardScreen(userRole: 'SUPER_ADMIN', userName: 'A')),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(center(tester), '2');
      active = 5;
      await tester.pump(const Duration(seconds: 21));
      await tester.pump(const Duration(seconds: 1));
      expect(center(tester), '5');
      fail = true;
      await tester.pump(const Duration(seconds: 21));
      await tester.pump(const Duration(seconds: 1));
      expect(center(tester), '5');
      await tester.pumpWidget(const SizedBox());
    }, () => client);
  });
}
