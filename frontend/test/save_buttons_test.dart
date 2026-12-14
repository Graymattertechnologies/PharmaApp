import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/screens/add_customer_screen.dart';
import 'package:pharmacy_app/screens/setup_refill_screen.dart';
import 'package:pharmacy_app/widgets/pharmacy_bottom_navigation.dart';

Widget _host(ApiClient api, Widget screen) => AppScope(
  api: api,
  strings: AppStrings('en'),
  onLanguageChanged: (_) {},
  child: MaterialApp(home: screen),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('pharmacy_app/reminder_queue'), (_) async => null);

  testWidgets('Add customer validates details and contains no medicine fields', (tester) async {
    final api = ApiClient(baseUrl: 'http://test/api/v1', headers: const {}, client: MockClient((request) async {
      if (request.url.path.endsWith('/customers')) {
        return http.Response('{"items":[],"counts":{"all":0,"refill_due":0,"owes":0}}', 200);
      }
      throw StateError('unexpected request');
    }));
    await tester.pumpWidget(_host(api, const AddCustomerScreen()));

    expect(find.byType(PharmacyBottomNavigation), findsOneWidget);
    expect(find.text('Name *'), findsOneWidget);
    expect(find.text('WhatsApp number *'), findsOneWidget);
    expect(find.text('Test on WhatsApp'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('save-customer'))).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('customer-name')), 'Ravi');
    await tester.enterText(find.byKey(const Key('customer-phone')), '9876543210');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('save-customer'))).onPressed, isNotNull);

    await tester.scrollUntilVisible(find.byKey(const Key('reminder-language')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('English'), findsOneWidget);
    // The dropdown lists every language from Settings.
    await tester.tap(find.byKey(const Key('reminder-language')));
    await tester.pumpAndSettle();
    for (final name in ['Hindi (हिन्दी)', 'Tamil (தமிழ்)', 'Telugu (తెలుగు)', 'Malayalam (മലയാളം)', 'Kannada (ಕನ್ನಡ)']) {
      expect(find.text(name), findsWidgets);
    }
    await tester.tap(find.text('Telugu (తెలుగు)').last);
    await tester.pumpAndSettle();
    expect(find.text('Telugu (తెలుగు)'), findsOneWidget);
    expect(find.text('Customer agrees to WhatsApp reminders'), findsOneWidget);
    expect(find.byKey(const Key('medicine-dropdown')), findsNothing);
    expect(find.text('+ Add this medicine'), findsNothing);
  });

  testWidgets('Add refill exposes medicine dropdown and disabled Save until selection', (tester) async {
    final api = ApiClient(baseUrl: 'http://test/api/v1', headers: const {}, client: MockClient((_) async => throw StateError('offline')));
    await tester.pumpWidget(_host(api, const SetupRefillScreen(customerId: 'c1', customerName: 'Ravi', honorific: true)));
    await tester.pumpAndSettle();

    expect(find.text('Add refill'), findsOneWidget);
    expect(find.byKey(const Key('medicine-dropdown')), findsOneWidget);
    expect(find.text('Select medicine'), findsOneWidget);
    expect(find.byKey(const Key('save-refill')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('save-refill'))).onPressed, isNull);
    final refillScaffold = tester.widget<Scaffold>(find.ancestor(
      of: find.byKey(const Key('save-refill')),
      matching: find.byType(Scaffold),
    ).first);
    expect(refillScaffold.bottomNavigationBar, isA<Column>());
    expect(find.byType(PharmacyBottomNavigation), findsOneWidget);
  });
}
