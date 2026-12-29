import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/screens/shop_list_screen.dart';

void main() {
  testWidgets('shops list: count, status chips, city and status pill', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ApiSession.accessToken = 'test';
    ApiSession.user = {'_id': 'a1', 'role': 'SUPER_ADMIN'};
    addTearDown(() {
      ApiSession.accessToken = null;
      ApiSession.user = {};
    });

    final queries = <Map<String, String>>[];
    final client = MockClient((request) async {
      if (request.url.path == '/api/admin/shops') {
        queries.add(request.url.queryParameters);
        return http.Response(
          jsonEncode({
            'items': [
              {
                '_id': '2e18a1b2-7aaa-4df1-800a-74f000000000',
                'shopName': 'Test Pharmacy',
                'status': 'PENDING',
                'address': {'city': 'Hyderabad'},
                'phoneE164': '+919800000000',
              },
              {
                '_id': '96cb8432-fbc8-4824-bc14-e80000000000',
                'shopName': 'MediShop Demo Pharmacy',
                'status': 'ACTIVE',
              },
            ],
            'total': 2,
            'pageSize': 20,
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: ShopListScreen()));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('2 shops'), findsOneWidget);
      expect(find.text('Hyderabad · +919800000000'), findsOneWidget);
      // No address or phone: the short ID instead of the full one.
      expect(find.text('ID 96cb8432'), findsOneWidget);
      expect(find.text('Pending'), findsWidgets);
      expect(find.text('Active'), findsWidgets);
      // One page only: no pager.
      expect(find.textContaining('Page 1 of'), findsNothing);

      final suspended = find.byKey(const ValueKey('shops_status_SUSPENDED'));
      await tester.ensureVisible(suspended);
      await tester.pump();
      await tester.tap(suspended);
      await tester.pump(const Duration(seconds: 1));
      expect(queries.last['status'], 'SUSPENDED');
      await tester.pumpWidget(const SizedBox());
    }, () => client);
  });
}
