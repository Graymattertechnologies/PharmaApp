import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/screens/dashboard_screen.dart';
import 'package:pharmacy_app/widgets/support_alerts.dart';

void main() {
  testWidgets('admin home shows counts and does not repeat the shop list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ApiSession.accessToken = 'test';
    ApiSession.user = {'_id': 'a1', 'role': 'SUPER_ADMIN'};
    addTearDown(() {
      ApiSession.accessToken = null;
      ApiSession.user = {};
      SupportAlerts.needsReply.value = -1;
    });

    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/api/admin/stats') {
        return http.Response(
          jsonEncode({'total': 7, 'active': 4, 'pending': 2, 'suspended': 1}),
          200,
        );
      }
      if (request.url.path == '/api/notifications/action-required') {
        return http.Response(
          jsonEncode({
            'items': [
              {'key': 'open_issues', 'count': 2},
              {'key': 'pending_first_login', 'count': 1},
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        const MaterialApp(
          home: DashboardScreen(userRole: 'SUPER_ADMIN', userName: 'Admin'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('7'), findsWidgets);
      // Support tickets lead Home, with the shops waiting on a reply.
      expect(find.text('Support tickets'), findsOneWidget);
      expect(find.text('2 tickets need your reply'), findsOneWidget);
      // The bottom bar has its own Support tab carrying the count; Settings
      // only counts the other steps.
      expect(find.text('Support'), findsOneWidget);
      final badge = tester.widget<Badge>(find.byKey(const Key('nav_support_badge')));
      expect(badge.isLabelVisible, isTrue);
      expect(find.byKey(const Key('support_ticket_popup')), findsNothing);

      // Another shop writes in: a pop-up says so.
      SupportAlerts.needsReply.value = 3;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('3 shops are waiting for your reply'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Shops'), findsOneWidget);
      expect(find.text('Recently created shops'), findsNothing);
      expect(paths, contains('/api/admin/stats'));
      expect(paths, isNot(contains('/api/admin/shops')));
      await tester.pumpWidget(const SizedBox());
    }, () => client);
  });
}
