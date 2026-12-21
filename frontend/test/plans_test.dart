import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/l10n/strings.dart';
import 'package:pharmacy_app/screens/create_shop_screen.dart';
import 'package:pharmacy_app/screens/plans_screen.dart';
import 'package:pharmacy_app/screens/settings_screen.dart';
import 'package:pharmacy_app/screens/shop_details_screen.dart';

const _trial = {
  'id': 'TRIAL', 'name': 'Free trial', 'priceInr': 0, 'durationDays': 30, //
  'features': ['Billing'], 'maxMedicines': null, 'active': true, 'shopCount': 2,
};
const _basic = {
  'id': 'BASIC', 'name': 'Basic', 'priceInr': 199, 'durationDays': 30, //
  'features': ['Billing', 'Reports'], 'maxMedicines': 200, 'active': true, 'shopCount': 0,
};
const _onBasic = {
  'plan': _basic, 'expiresAt': '2099-01-15T18:29:59.000Z', //
  'expired': false, 'medicinesUsed': 37,
};

void main() {
  late List<http.Request> sent;

  Map<String, dynamic> body(String method, String path) => jsonDecode(
    sent.lastWhere((r) => r.method == method && r.url.path == path).body,
  ) as Map<String, dynamic>;

  Future<void> run(
    WidgetTester tester,
    Widget screen,
    Future<void> Function() check, {
    String role = 'SUPER_ADMIN',
    double width = 360,
  }) async {
    tester.view.physicalSize = Size(width, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ApiSession.accessToken = 'test';
    ApiSession.user = {'_id': 'u1', 'role': role, 'fullName': 'Test'};
    addTearDown(() {
      ApiSession.accessToken = null;
      ApiSession.user = {};
      AppLanguage.current = 'en';
    });
    sent = [];
    final client = MockClient((request) async {
      sent.add(request);
      final path = request.url.path;
      final reply = switch (path) {
        '/api/admin/plans' => {'plans': [_trial, _basic]},
        '/api/plans' => {'plans': [_trial, _basic], 'current': _onBasic},
        '/api/admin/shops/s1' => {
          'shop': {'_id': 's1', 'shopName': 'City', 'status': 'ACTIVE'},
          'owner': {'fullName': 'Ravi', 'language': 'te'},
          'plan': _onBasic,
        },
        _ => <String, dynamic>{},
      };
      return http.Response(
        jsonEncode(reply),
        request.method == 'POST' ? 201 : 200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pumpAndSettle();
      await check();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }, () => client);
  }

  testWidgets('a new shop is sent with its plan and language', (tester) async {
    await run(tester, const CreateShopScreen(), () async {
      await tester.tap(find.byKey(const ValueKey('shop_plan_TRIAL')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Basic (').last);
      await tester.pumpAndSettle();
      expect(find.text('Up to 200 medicines'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shop_language_en')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Telugu').last);
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      for (var i = 0; i < fields.evaluate().length; i++) {
        await tester.enterText(fields.at(i), '500001');
      }
      await tester.tap(find.text('Create Shop').last);
      await tester.pumpAndSettle();
      final made = body('POST', '/api/admin/shops');
      expect(made['plan'], 'BASIC');
      expect(made['preferredLanguage'], 'te');
    });
  });

  testWidgets('the admin changes a plan', (tester) async {
    await run(tester, const PlansScreen(), () async {
      expect(find.text('₹199 · 1 month'), findsOneWidget);
      expect(find.text('Used by 2 shops'), findsOneWidget);
      await tester.tap(find.byKey(const Key('plan_BASIC')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('plan_price')), '249');
      await tester.enterText(find.byKey(const Key('plan_limit')), '0');
      await tester.enterText(
        find.byKey(const Key('plan_features')),
        'Billing\n\n WhatsApp reminders ',
      );
      await tester.tap(find.byKey(const Key('save_plan')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a number from 1 to 1000000'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('plan_limit')), '300');
      await tester.tap(find.byKey(const Key('save_plan')));
      await tester.pumpAndSettle();
      expect(body('PUT', '/api/admin/plans/BASIC'), {
        'name': 'Basic', 'priceInr': 249, 'durationDays': 30, //
        'maxMedicines': 300, 'features': ['Billing', 'WhatsApp reminders'],
        'active': true,
      });
      expect(find.text('Plans'), findsOneWidget);
    });
  });

  testWidgets('the admin moves a shop to another plan', (tester) async {
    await run(tester, const ShopDetailsScreen(storeId: 's1'), () async {
      expect(find.text('37 / 200'), findsOneWidget);
      expect(find.text('Telugu (తెలుగు)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('change_shop_plan')));
      await tester.pumpAndSettle();
      // Renewing the same plan adds a month to the time left.
      expect(find.textContaining(' Feb 2099'), findsOneWidget);
      await tester.tap(find.byKey(const Key('shop_plan_choice')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Free trial (').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_shop_plan')));
      await tester.pumpAndSettle();
      final ends = DateTime.now().add(const Duration(days: 30));
      final sentPlan = body('PUT', '/api/admin/shops/s1/plan');
      expect(sentPlan['plan'], 'TRIAL');
      expect(sentPlan['lastDay'], ends.toIso8601String().substring(0, 10));
    });
  });

  testWidgets('an owner sees the plan but cannot change it', (tester) async {
    await run(tester, const SettingsScreen(), role: 'SHOP_OWNER', width: 430, () async {
      expect(find.text('Plan: Basic'), findsOneWidget);
      expect(find.textContaining('Valid until 1'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('settings_my_plan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Plan: Basic'));
      await tester.pumpAndSettle();
      expect(find.text('Medicines used: 37 of 200'), findsOneWidget);
      expect(find.text('Contact support to change plan'), findsOneWidget);
      expect(find.byKey(const Key('settings_plans')), findsNothing);
    });
  });

  testWidgets('the admin opens Plans from Settings', (tester) async {
    await run(tester, const SettingsScreen(), () async {
      await tester.tap(find.byKey(const Key('settings_plans')));
      await tester.pumpAndSettle();
      expect(find.byType(PlansScreen), findsOneWidget);
    });
  });

  // Longer words must not run off a small phone.
  for (final lang in ['hi', 'ta', 'te', 'ml', 'kn']) {
    testWidgets('plan screens fit in $lang', (tester) async {
      for (final screen in [
        const CreateShopScreen(),
        const PlansScreen(),
        const PlanEditScreen(plan: _basic),
        const ShopDetailsScreen(storeId: 's1'),
      ]) {
        AppLanguage.current = lang;
        await run(tester, screen, width: 340, () async {
          expect(tester.takeException(), isNull);
        });
      }
    });
  }
}
