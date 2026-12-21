import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/app_config.dart';
import 'package:pharmacy_app/core/api/api_client.dart';
import 'package:pharmacy_app/core/offline/offline_sync.dart';
import 'package:pharmacy_app/core/server_address.dart';
import 'package:pharmacy_app/core/services/po_pdf_service.dart';
import 'package:pharmacy_app/core/stock_store.dart';
import 'package:pharmacy_app/core/widgets/module_drawer.dart';
import 'package:pharmacy_app/screens/dashboard_screen.dart';
import 'package:pharmacy_app/modules/suppliers_purchase_orders/services/supplier_po_service.dart';
import 'package:pharmacy_app/widgets/shop_in_use.dart';

void signIn(String role, {String? shop, String id = 'u1'}) {
  ApiSession.accessToken = 'token-$id';
  ApiSession.user = {'_id': id, 'role': role, 'ownerStoreId': ?shop};
}

void main() {
  tearDown(ApiSession.clear);

  test('a Super Admin has no shop until they open one', () {
    signIn('SUPER_ADMIN');
    expect(StockStore.id, 'no-shop-open');
    ApiSession.openShop('shop-a', 'Shop A');
    expect(StockStore.id, 'shop-a');
    expect(AppConfig.storeId, 'shop-a');
    expect(AppConfig.storeName, 'Shop A');
    expect(ApiSession.headers['X-Acting-Store'], 'shop-a');

    // A renewed sign-in keeps the open shop; another person does not get it.
    signIn('SUPER_ADMIN');
    expect(StockStore.id, 'shop-a');
    signIn('SUPER_ADMIN', id: 'u2');
    expect(StockStore.id, 'no-shop-open');
  });

  test('closing a shop and signing out forget it', () {
    signIn('SUPER_ADMIN');
    ApiSession.openShop('shop-a', 'Shop A');
    ApiSession.closeShop();
    expect(StockStore.id, 'no-shop-open');
    expect(ApiSession.headers.containsKey('X-Acting-Store'), isFalse);
    ApiSession.openShop('shop-a', 'Shop A');
    ApiSession.clear();
    expect(ApiSession.openShopId, isNull);
    expect(ApiSession.shopName, isNull);
  });

  test('a shop owner cannot open another shop', () {
    signIn('SHOP_OWNER', shop: 'mine');
    ApiSession.openShop('shop-a', 'Shop A');
    expect(StockStore.id, 'mine');
    expect(AppConfig.storeId, 'mine');
    expect(ApiSession.headers.containsKey('X-Acting-Store'), isFalse);
  });

  test('requests that forget the sign-in still carry it', () async {
    signIn('SUPER_ADMIN');
    ApiSession.openShop('shop-a', 'Shop A');
    final seen = <http.BaseRequest>[];
    final network = MockClient((r) async {
      seen.add(r);
      return http.Response('{}', 200);
    });
    final client = OfflineAwareClient(network, OfflineSync.forTest(network));
    await client.get(Uri.parse('http://127.0.0.1:8000/api/v1/stores/shop-a/inventory'));
    await client.get(Uri.parse('https://example.com/picture.png'));
    expect(seen[0].headers['Authorization'], 'Bearer token-u1');
    expect(seen[0].headers['X-Acting-Store'], 'shop-a');
    expect(seen[1].headers.containsKey('Authorization'), isFalse);
  });

  test('the server address can be given with or without its path', () {
    for (final given in ['https://api.x.com', 'https://api.x.com/', 'https://api.x.com/api', 'https://api.x.com/api/v1/']) {
      expect(ServerAddress.originOf(given), 'https://api.x.com');
    }
  });

  test('a rejected order is an error, never a pretend order', () async {
    signIn('SHOP_OWNER', shop: 'mine');
    final api = ApiClient(client: MockClient((_) async => http.Response('{"detail":"Rejected"}', 400)));
    final service = SupplierPOService(apiClient: api);
    await expectLater(service.getSuppliers(), throwsA(isA<ApiException>()));
    await expectLater(service.sendPurchaseOrder('po-sample-1'), throwsA(isA<ApiException>()));
  });

  test('a printed order names the shop in use, with its licence', () async {
    signIn('SUPER_ADMIN');
    final client = MockClient((r) async {
      final shop = r.headers['X-Acting-Store'] == 'shop-a' ? 'A' : 'B';
      return http.Response(
        jsonEncode({
          'shop': {'shopName': 'Shop $shop', 'licenceDetails': {'number': 'DL-$shop'}},
        }),
        200,
      );
    });
    await http.runWithClient(() async {
      for (final shop in ['A', 'B']) {
        ApiSession.openShop('shop-${shop.toLowerCase()}', 'Shop $shop');
        final profile = await PurchaseOrderPdfService().resolvePharmacyProfile();
        expect(profile.name, 'Shop $shop');
        expect(profile.drugLicenseNumber, 'DL-$shop');
      }
    }, () => client);
  });

  testWidgets('the modules menu is there only inside a shop', (tester) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((_) async => http.Response('{"items": []}', 200));
    await http.runWithClient(() async {
      signIn('SUPER_ADMIN');
      for (final inShop in [false, true]) {
        if (inShop) ApiSession.openShop('shop-a', 'Shop A');
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(inShop),
            home: const DashboardScreen(userRole: 'SUPER_ADMIN', userName: 'A'),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Add New Shop'), findsOneWidget);
        expect(find.byTooltip('All Modules'), inShop ? findsOneWidget : findsNothing);
      }
      await tester.tap(find.byTooltip('All Modules'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ModuleDrawer), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, () => client);
  });

  testWidgets('picking a shop shows which one is in use, and exit clears it', (tester) async {
    tester.view.physicalSize = const Size(430, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    signIn('SUPER_ADMIN');
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'items': [
            {'_id': 'shop-a', 'shopName': 'Shop A', 'status': 'ACTIVE'},
          ],
        }),
        200,
      ),
    );
    bool? opened;
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigatorKey,
          builder: (_, child) => ShopInUseBar(child: child!),
          routes: {
            '/dashboard': (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async => opened = await ensureShopOpen(context),
                    child: const Text('open'),
                  ),
                ),
          },
          initialRoute: '/dashboard',
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Shop A'));
      await tester.pumpAndSettle();
    }, () => client);
    expect(opened, isTrue);
    expect(find.byKey(const Key('shop_in_use_name')), findsOneWidget);
    await tester.tap(find.byKey(const Key('shop_in_use_exit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shop_in_use_name')), findsNothing);
    expect(StockStore.id, 'no-shop-open');
  });
}
