import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/screens/dashboard_screen.dart';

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
      expect(find.text('Issue reports'), findsOneWidget);
      expect(find.text('Shops'), findsOneWidget);
      expect(find.text('Recently created shops'), findsNothing);
      expect(paths, contains('/api/admin/stats'));
      expect(paths, isNot(contains('/api/admin/shops')));
      await tester.pumpWidget(const SizedBox());
    }, () => client);
  });
}
