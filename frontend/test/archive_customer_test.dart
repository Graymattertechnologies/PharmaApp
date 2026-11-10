import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/screens/customer_profile_screen.dart';
import 'package:pharmacy_app/widgets/notification_bell.dart';
import 'package:pharmacy_app/widgets/pharmacy_bottom_navigation.dart';

Map<String, dynamic> _customerJson(String id, String name, {bool archived = false}) => {
      'id': id,
      'name': name,
      'honorific': true,
      'mobile_masked': '98******10',
      'whatsapp_same': true,
      'reminder_language': 'te',
      'whatsapp_consent': false,
      'delivers_to_home': false,
      'address': null,
      'landmark': null,
      'notes': null,
      'opening_udhaar_balance': 0.0,
      'outstanding_balance': 0.0,
      'archived': archived,
      'created_at': '2026-10-15T00:00:00+00:00',
      'updated_at': '2026-10-15T00:00:00+00:00',
    };

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Widget _host(ApiClient api, Widget Function(BuildContext) builder) {
  return AppScope(
    api: api,
    strings: AppStrings('en'),
    onLanguageChanged: (_) {},
    child: MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<bool>(builder: builder),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('Profile shows zero-refill state, call/chat, and next-release book', (tester) async {
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/customers/c1/refills')) return _json(const []);
      if (request.url.path.endsWith('/customers/c1')) return _json(_customerJson('c1', 'Test Customer'));
      return http.Response('{}', 404);
    });
    final api = ApiClient(baseUrl: 'http://test/api/v1', headers: const {}, client: mock);
    await tester.pumpWidget(_host(api, (_) => const CustomerProfileScreen(customerId: 'c1', initialName: 'Test Customer')));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('No refills yet.'), findsOneWidget);
    expect(find.text('Customers'), findsOneWidget);
    expect(find.byType(PharmacyBottomNavigation), findsOneWidget);
    expect(find.byType(NotificationBell), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Open book'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Open book'), findsOneWidget);
    expect(find.text('Message ready to send'), findsNothing);
  });

  testWidgets('Archive from profile overflow posts to /archive and pops', (tester) async {
    final requests = <http.Request>[];
    final mock = MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/customers/c1/refills')) {
        return _json(const []);
      }
      if (request.method == 'GET' && path.endsWith('/customers/c1')) {
        return _json(_customerJson('c1', 'Test Customer'));
      }
      if (request.method == 'POST' && path.endsWith('/customers/c1/archive')) {
        return _json(_customerJson('c1', 'Test Customer', archived: true));
      }
      return http.Response('{}', 404);
    });
    final api = ApiClient(baseUrl: 'http://test/api/v1', headers: const {}, client: mock);

    await tester.pumpWidget(_host(
      api,
      (_) => const CustomerProfileScreen(customerId: 'c1', initialName: 'Test Customer'),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('customer-overflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive-action')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('confirm-archive')));
    await tester.pumpAndSettle();

    final posts = requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/archive'));
    expect(posts, isNotEmpty, reason: 'Archive must POST to /customers/{id}/archive');
    expect(find.byType(CustomerProfileScreen), findsNothing,
        reason: 'profile should pop after archiving');
  });

  testWidgets('Archived customer offers Restore instead of Archive', (tester) async {
    final mock = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/customers/c1/refills')) {
        return _json(const []);
      }
      if (request.method == 'GET' && path.endsWith('/customers/c1')) {
        return _json(_customerJson('c1', 'Test Customer', archived: true));
      }
      return http.Response('{}', 404);
    });
    final api = ApiClient(baseUrl: 'http://test/api/v1', headers: const {}, client: mock);

    await tester.pumpWidget(_host(
      api,
      (_) => const CustomerProfileScreen(customerId: 'c1', initialName: 'Test Customer'),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Archived'), findsOneWidget, reason: 'archived banner should show');

    await tester.tap(find.byKey(const Key('customer-overflow')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('restore-action')), findsOneWidget);
    expect(find.byKey(const Key('archive-action')), findsNothing);
  });
}
