import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/core/offline/offline_sync.dart';
import 'package:pharmacy_app/widgets/offline_banner.dart';

const api = 'http://127.0.0.1:8000';
const shop = 'shop-1';

/// A fake server that can be switched off to simulate losing the connection.
class _Server {
  bool up = true;
  bool signedOut = false;
  final stock = <Map<String, dynamic>>[
    {'_id': 'L1', 'id': 'L1', 'medicineName': 'Dolo 650', 'quantity': 10},
    {'_id': 'L2', 'id': 'L2', 'medicineName': 'Pan 40', 'quantity': 4},
  ];
  final suppliers = <Map<String, dynamic>>[
    {'id': 'S1', 'name': 'Old Supplier'},
  ];
  final requests = <String>[];
  final uploads = <String>[];

  late final MockClient client = MockClient((request) async {
    if (!up) throw http.ClientException('Failed to fetch', request.url);
    final path = request.url.path;
    requests.add('${request.method} ${request.url}');
    if (path == '/health') return http.Response('{"status":"ok"}', 200);
    if (signedOut) return http.Response('{"message":"Not signed in"}', 401);
    if (request.method == 'GET' && path == '/api/inventory/items') {
      return http.Response(jsonEncode({'items': stock}), 200);
    }
    if (request.method == 'GET' && path == '/api/v1/stores/$shop/suppliers') {
      return http.Response(jsonEncode(suppliers), 200);
    }
    if (request.method == 'GET' && path == '/api/v1/stores/$shop/inventory') {
      return http.Response(jsonEncode({
        'items': [
          {'product_id': 'P1', 'product_name': 'Dolo 650', 'total_quantity': 30},
          {'product_id': 'P2', 'product_name': 'Pan 40', 'total_quantity': 4},
        ],
        'total': 2,
        'skip': 0,
        'limit': 100,
      }), 200);
    }
    if (request.method == 'GET' && path == '/api/v1/stores/$shop/products/P1/batches') {
      return http.Response(jsonEncode([
        {'id': 'L1', 'product_id': 'P1', 'batch_number': 'B-LATE', 'expiry_date': '2028-01-01', 'current_quantity': 10, 'is_expired': false},
        {'id': 'L3', 'product_id': 'P1', 'batch_number': 'B-SOON', 'expiry_date': '2027-02-01', 'current_quantity': 20, 'is_expired': false},
      ]), 200);
    }
    if (request.method == 'POST' && path.endsWith('/prescriptions/photo')) {
      uploads.add(request.headers['content-type'] ?? '');
      return http.Response(jsonEncode({'id': 'RX1', 'customer_id': 'C1', 'status': 'pending'}), 201);
    }
    if (request.method == 'GET' && path == '/api/bills') {
      return http.Response(jsonEncode({'items': [], 'total': 0}), 200);
    }
    if (request.method == 'POST' && path == '/api/v1/stores/$shop/suppliers') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final created = {...body, 'id': 'S${suppliers.length + 1}'};
      suppliers.add(created);
      return http.Response(jsonEncode(created), 201);
    }
    final patch = RegExp(r'^/api/v1/stores/shop-1/suppliers/([^/]+)$').firstMatch(path);
    if (request.method == 'PATCH' && patch != null) {
      final id = patch.group(1);
      final found = suppliers.where((s) => s['id'] == id).toList();
      if (found.isEmpty) return http.Response('{"message":"Supplier not found"}', 404);
      found.first.addAll(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(jsonEncode(found.first), 200);
    }
    if (request.method == 'POST' && path == '/api/bills') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      for (final line in body['items'] as List) {
        final item = stock.firstWhere((s) => s['_id'] == line['inventoryItemId']);
        item['quantity'] = (item['quantity'] as int) - (line['quantity'] as int);
      }
      return http.Response(jsonEncode({'bill': {'id': 'B1'}}), 201);
    }
    return http.Response('{}', 404);
  });
}

void main() {
  late _Server server;
  late OfflineSync sync;
  late http.Client app;

  void signIn(String userId) {
    ApiSession.accessToken = 'token-$userId';
    ApiSession.user = {'_id': userId, 'role': 'SHOP_OWNER', 'ownerStoreId': shop};
  }

  setUp(() {
    server = _Server();
    sync = OfflineSync.forTest(server.client);
    app = OfflineAwareClient(server.client, sync);
    signIn('owner-1');
  });

  tearDown(ApiSession.clear);

  Future<List> stockShown() async {
    final res = await app.get(Uri.parse('$api/api/inventory/items'));
    return (jsonDecode(res.body) as Map)['items'] as List;
  }

  num qty(List items, String id) => (items.firstWhere((i) => i['_id'] == id) as Map)['quantity'] as num;

  test('an offline bill lowers the stock shown at once, and syncs later', () async {
    await stockShown();
    server.up = false;
    final res = await app.post(
      Uri.parse('$api/api/bills'),
      body: jsonEncode({
        'items': [
          {'inventoryItemId': 'L1', 'quantity': 3, 'unitPrice': 30},
        ],
      }),
    );
    expect(res.statusCode, 202);
    expect(OfflineSync.wasQueued(res), isTrue);
    final shown = await stockShown();
    expect(qty(shown, 'L1'), 7);
    expect((shown.first as Map)['pendingSync'], isTrue);
    expect(qty(shown, 'L2'), 4);

    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    // Back online: the server's own figure, and no double deduction.
    expect(qty(await stockShown(), 'L1'), 7);
  });

  test('offline stock in/out and a new stock line show on the stock list', () async {
    await stockShown();
    server.up = false;
    await app.post(Uri.parse('$api/api/inventory/items/L2/adjust'),
        body: jsonEncode({'type': 'IN', 'quantity': 6}));
    await app.post(Uri.parse('$api/api/inventory/items/L1/adjust'),
        body: jsonEncode({'type': 'OUT', 'quantity': 20}));
    await app.post(Uri.parse('$api/api/inventory/items'),
        body: jsonEncode({'medicineName': 'Azee 500', 'quantity': 5}));
    final shown = await stockShown();
    expect(qty(shown, 'L2'), 10);
    expect(qty(shown, 'L1'), 0, reason: 'never below zero');
    expect(shown.map((i) => i['medicineName']), contains('Azee 500'));
    // A search offline also sees the new line.
    final search = await app.get(Uri.parse('$api/api/inventory/items?search=azee'));
    expect((jsonDecode(search.body)['items'] as List).single['quantity'], 5);
  });

  test('a supplier added offline is listed, and later edits use its real id', () async {
    final url = Uri.parse('$api/api/v1/stores/$shop/suppliers');
    await app.get(url);
    server.up = false;
    final created = await app.post(url, body: jsonEncode({'name': 'New Agencies'}));
    final tempId = jsonDecode(created.body)['id'] as String;
    expect(tempId, startsWith('offline-'));
    final list = jsonDecode((await app.get(url)).body) as List;
    expect(list.map((s) => s['name']), contains('New Agencies'));

    // Edited again before the connection is back, by its temporary id.
    await app.patch(Uri.parse('$api/api/v1/stores/$shop/suppliers/$tempId'),
        body: jsonEncode({'phone': '9000000000'}));
    expect(sync.pendingCount, 2);

    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(sync.failed, isEmpty);
    final saved = server.suppliers.firstWhere((s) => s['name'] == 'New Agencies');
    expect(saved['phone'], '9000000000');
    expect(server.requests.any((r) => r.contains('/suppliers/S2')), isTrue);
  });

  test('an expired sign-in keeps actions waiting instead of failing them', () async {
    server.up = false;
    await app.post(Uri.parse('$api/api/bills'),
        body: jsonEncode({'items': [{'inventoryItemId': 'L1', 'quantity': 1, 'unitPrice': 30}]}));
    server
      ..up = true
      ..signedOut = true;
    await sync.syncNow();
    expect(sync.pendingCount, 1);
    expect(sync.failed, isEmpty);
    expect(sync.pending.single.error, 'Sign in again to sync');

    server.signedOut = false;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(qty(server.stock, 'L1'), 9);
  });

  test("one person's offline actions are never sent with another person's sign-in", () async {
    server.up = false;
    await app.post(Uri.parse('$api/api/bills'),
        body: jsonEncode({'items': [{'inventoryItemId': 'L1', 'quantity': 2, 'unitPrice': 30}]}));
    expect(sync.pendingCount, 1);

    signIn('staff-2');
    expect(sync.pendingCount, 0, reason: 'not shown to someone else');
    server.up = true;
    await sync.syncNow();
    expect(qty(server.stock, 'L1'), 10, reason: 'nothing sent');

    signIn('owner-1');
    expect(sync.pendingCount, 1);
    await sync.syncNow();
    expect(qty(server.stock, 'L1'), 8);
  });

  test('saved pages belong to the person and shop that loaded them', () async {
    await stockShown();
    server.up = false;
    signIn('staff-2');
    await expectLater(app.get(Uri.parse('$api/api/inventory/items')), throwsA(isA<http.ClientException>()));
  });

  test('questions to the server (FEFO preview) are not queued offline', () async {
    server.up = false;
    await expectLater(
      app.post(Uri.parse('$api/api/v1/stores/$shop/inventory/fefo-preview'), body: '{}'),
      throwsA(isA<http.ClientException>()),
    );
    expect(sync.pendingCount, 0);
  });

  test('download for offline saves screens never opened, for offline use', () async {
    sync.downloadAddresses = () => [
          Uri.parse('$api/api/inventory/items'),
          Uri.parse('$api/api/v1/stores/$shop/suppliers'),
        ];
    var stepRan = false;
    sync.downloadSteps.add(() async => stepRan = true);
    expect(sync.offlineDataAt, isNull);
    await sync.downloadForOffline();
    expect(sync.offlineDataAt, isNotNull);
    expect(stepRan, isTrue);

    server.up = false;
    expect(qty(await stockShown(), 'L2'), 4);
    final suppliers = await app.get(Uri.parse('$api/api/v1/stores/$shop/suppliers'));
    expect(jsonDecode(suppliers.body), hasLength(1));
  });

  test('Stock & batches shows offline sales and new batches, also after a reload', () async {
    final summaryUrl = Uri.parse('$api/api/v1/stores/$shop/inventory');
    final batchesUrl = Uri.parse('$api/api/v1/stores/$shop/products/P1/batches');
    await app.get(summaryUrl);
    await app.get(batchesUrl);
    server.up = false;
    // A New Bill sale from batch L1, a FEFO sale of 25 and a new batch.
    await app.post(Uri.parse('$api/api/bills'),
        body: jsonEncode({'items': [{'inventoryItemId': 'L1', 'quantity': 2, 'unitPrice': 30}]}));
    await app.post(Uri.parse('$api/api/v1/stores/$shop/inventory/fefo-dispense'),
        body: jsonEncode({'product_id': 'P1', 'quantity': 25, 'idempotency_key': 'k1', 'source_document': {}}));
    await app.post(Uri.parse('$api/api/v1/stores/$shop/batches'),
        body: jsonEncode({'product_id': 'P1', 'batch_number': 'B-NEW', 'expiry_date': '2029-01-01', 'initial_quantity': 50}));

    // A reload: a fresh copy of the offline layer reads the same saved pages.
    final batches = jsonDecode((await app.get(batchesUrl)).body) as List;
    num of(String number) => (batches.firstWhere((b) => b['batch_number'] == number) as Map)['current_quantity'] as num;
    expect(of('B-SOON'), 0, reason: 'FEFO takes the soonest expiry first');
    expect(of('B-LATE'), 3, reason: '10 - 2 (bill) - 5 (rest of FEFO)');
    expect(of('B-NEW'), 50);

    final summary = jsonDecode((await app.get(summaryUrl)).body)['items'] as List;
    final p1 = summary.firstWhere((i) => i['product_id'] == 'P1') as Map;
    expect(p1['total_quantity'], 30 - 2 - 25 + 50);
    expect(p1['pendingSync'], isTrue);
  });

  test('bills made offline are listed first and open Sync status', () async {
    final url = Uri.parse('$api/api/bills?limit=30&offset=0');
    await app.get(url);
    server.up = false;
    await app.post(Uri.parse('$api/api/bills'),
        body: jsonEncode({
          'customerName': 'Ravi',
          'items': [{'inventoryItemId': 'L1', 'medicineName': 'Dolo 650', 'quantity': 2, 'unitPrice': 50}],
          'discount': 10,
          'taxPercent': 0,
          'paymentStatus': 'PARTIAL',
          'paidAmount': 40,
        }));
    final page = jsonDecode((await app.get(url)).body) as Map;
    final row = (page['items'] as List).single as Map;
    expect(row['customerName'], 'Ravi');
    expect(row['total'], 90);
    expect(row['dueAmount'], 50);
    expect(row['pendingSync'], isTrue);
    expect(page['total'], 1);
    // Not on later pages, and not under another status filter.
    List rows(String query) => (jsonDecode(utf8.decode(sync.applyPending(
          Uri.parse('$api/api/bills?$query'),
          utf8.encode(jsonEncode({'items': [], 'total': 0})),
        )))['items'] as List);
    expect(rows('limit=30&offset=30'), isEmpty);
    expect(rows('limit=30&offset=0&status=PAID'), isEmpty);
    expect(rows('limit=30&offset=0&status=PARTIAL'), hasLength(1));
    expect(rows('limit=30&offset=0&search=ravi'), hasLength(1));
    expect(rows('limit=30&offset=0&search=zzz'), isEmpty);
  });

  test('a prescription photo taken offline is kept and uploaded later', () async {
    server.up = false;
    final upload = http.MultipartRequest('POST', Uri.parse('$api/api/v1/stores/$shop/customers/C1/prescriptions/photo'))
      ..files.add(http.MultipartFile.fromBytes('file', List.filled(2048, 7), filename: 'rx.jpg'));
    final res = await http.Response.fromStream(await app.send(upload));
    expect(res.statusCode, 202);
    expect(sync.pending.single.label, 'Prescription photo');

    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(server.uploads.single, startsWith('multipart/form-data; boundary='));
  });

  testWidgets('the offline bar says what is shown and what is waiting', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: OfflineBanner(sync: sync, child: const Scaffold(body: Text('screen'))),
    ));
    expect(find.byKey(const Key('offline_banner')), findsNothing);

    await stockShown();
    server.up = false;
    await tester.runAsync(() async {
      await app.post(Uri.parse('$api/api/bills'),
          body: jsonEncode({'items': [{'inventoryItemId': 'L1', 'quantity': 1, 'unitPrice': 30}]}));
    });
    await tester.pump();
    expect(find.byKey(const Key('offline_banner')), findsOneWidget);
    expect(find.textContaining('Offline. Showing data saved on this device.'), findsOneWidget);
    expect(find.textContaining('1 action waiting to sync.'), findsOneWidget);
    expect(find.text('screen'), findsOneWidget);
  });
}
