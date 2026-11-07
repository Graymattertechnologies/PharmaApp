import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/main.dart';
import 'package:pharmacy_app/screens/add_customer_screen.dart';
import 'package:pharmacy_app/screens/customers_list_screen.dart';

ApiClient _api() => ApiClient(
  baseUrl: 'http://test/api/v1',
  headers: const {},
  client: MockClient((request) async {
    if (request.url.path.endsWith('/refills/due')) return http.Response('[]', 200);
    if (request.url.path.endsWith('/customers')) {
      return http.Response(jsonEncode({'items': [], 'counts': {'all': 0}}), 200);
    }
    return http.Response('{}', 404);
  }),
);

Widget _host(Widget screen) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('pharmacy_app/reminder_queue'), (_) async => null);
  return AppScope(
    api: _api(),
    strings: AppStrings('en'),
    onLanguageChanged: (_) {},
    child: MaterialApp(home: MobileViewWrapper(child: screen)),
  );
}

void main() {
  testWidgets('Customers screen shows empty state and fixed add action', (tester) async {
    await tester.pumpWidget(_host(const CustomersListScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Customers \u00B7 Telugu'), findsOneWidget);
    expect(find.byKey(const Key('customer-search')), findsOneWidget);
    expect(find.text('No customers yet'), findsOneWidget);
    expect(find.text('+ Add customer'), findsOneWidget);
  });

  testWidgets('Add customer remains phone width on desktop', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(const AddCustomerScreen()));
    await tester.pumpAndSettle();
    final width = tester.getSize(find.byType(AddCustomerScreen)).width;
    expect(width, lessThanOrEqualTo(kMobileFrameWidth));
    expect(width, greaterThan(kMobileFrameWidth - 6));
    expect(find.byKey(const Key('save-customer')), findsOneWidget);
  });
}
