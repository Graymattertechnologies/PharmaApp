import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/main.dart';
import 'package:pharmacy_app/screens/dashboard_screen.dart';
import 'package:pharmacy_app/screens/login_screen.dart';
import 'package:pharmacy_app/screens/settings_screen.dart';
import 'package:pharmacy_app/screens/welcome_screen.dart';

/// Which pages are open after a reload at an address (bugs 01, 02 and 05).
void main() {
  Future<void> openAt(WidgetTester tester, String address, {required bool signedIn}) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.defaultRouteNameTestValue = address;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    addTearDown(ApiSession.clear);
    if (signedIn) {
      ApiSession.accessToken = 't';
      ApiSession.user = {'_id': 'u1', 'role': 'SHOP_OWNER', 'fullName': 'Asha'};
    }
    await http.runWithClient(() async {
      await tester.pumpWidget(const PharmacyApp());
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }, () => MockClient((_) async => http.Response('{}', 200)));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    ApiSession.clear();
    await tester.pump(const Duration(minutes: 1));
  }

  Finder anywhere(Type page) => find.byType(page, skipOffstage: false);

  for (final address in ['/dashboard', '/bills', '/settings', '/nonsense']) {
    testWidgets('signed out at $address: the sign-in page', (tester) async {
      await openAt(tester, address, signedIn: false);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(anywhere(DashboardScreen), findsNothing);
      await close(tester);
    });
  }

  testWidgets('signed out at the plain address: the welcome page', (tester) async {
    await openAt(tester, '/', signedIn: false);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await close(tester);
  });

  for (final address in ['/', '/dashboard', '/login', '/nonsense']) {
    testWidgets('signed in at $address: Home, once', (tester) async {
      await openAt(tester, address, signedIn: true);
      expect(anywhere(DashboardScreen), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      await close(tester);
    });
  }

  testWidgets('signed in at a page: that page, with Home behind it, and no New Bill in Settings', (tester) async {
    await openAt(tester, '/settings', signedIn: true);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(anywhere(DashboardScreen), findsOneWidget);
    expect(find.text('New Bill (Customer & Medicines)', skipOffstage: false), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_alert_kinds')),
      300,
      scrollable: find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first,
    );
    expect(find.text('New Bill (Customer & Medicines)'), findsNothing);
    await close(tester);
  });
}
