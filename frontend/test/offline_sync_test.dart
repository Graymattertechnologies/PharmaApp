import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/core/offline/offline_sync.dart';

/// A fake server that can be switched off to simulate losing the connection.
class _FakeServer {
  bool up = true;
  int stock = 10;
  final List<String> bills = [];

  late final MockClient client = MockClient((request) async {
    if (!up) throw http.ClientException('Failed to fetch', request.url);
    if (request.url.path == '/health') return http.Response('{"status":"ok"}', 200);
    if (request.method == 'GET' && request.url.path == '/api/inventory/items') {
      return http.Response(jsonEncode({'items': [{'medicineName': 'Dolo', 'quantity': stock}]}), 200);
    }
    if (request.method == 'POST' && request.url.path == '/api/dispense') {
      // Pretend an earlier send already got through.
      return http.Response(jsonEncode({'detail': {'message': "Dispense with idempotency key 'K1' already executed"}}), 409);
    }
    if (request.method == 'POST' && request.url.path == '/api/bills') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final qty = (body['items'] as List).first['quantity'] as int;
      if (qty > stock) {
        return http.Response(jsonEncode({'message': 'Only $stock left of Dolo'}), 400);
      }
      stock -= qty;
      bills.add(request.headers['Idempotency-Key'] ?? 'no-key');
      return http.Response(jsonEncode({'bill': {'id': 'b${bills.length}'}}), 201);
    }
    return http.Response('{}', 404);
  });
}

void main() {
  late _FakeServer server;
  late OfflineSync sync;
  late http.Client app;

  setUp(() {
    server = _FakeServer();
    sync = OfflineSync.forTest(server.client);
    app = OfflineAwareClient(server.client, sync);
  });

  Future<http.Response> sell(int qty) => app.post(
        Uri.parse('http://127.0.0.1:8000/api/bills'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'customerName': 'Walk-in', 'items': [{'quantity': qty, 'unitPrice': 30}]}),
      );

  test('screens keep their last data while offline', () async {
    final url = Uri.parse('http://127.0.0.1:8000/api/inventory/items');
    expect((await app.get(url)).statusCode, 200);
    server.up = false;
    final offline = await app.get(url);
    expect(offline.statusCode, 200);
    expect(offline.headers['x-offline-cache'], isNotNull);
    expect(jsonDecode(offline.body)['items'][0]['quantity'], 10);
    expect(sync.isOnline, isFalse);
  });

  test('offline searches are answered from the saved full list', () async {
    await app.get(Uri.parse('http://127.0.0.1:8000/api/inventory/items'));
    server.up = false;
    final hit = await app.get(Uri.parse('http://127.0.0.1:8000/api/inventory/items?search=dol'));
    expect(jsonDecode(hit.body)['items'], hasLength(1));
    final miss = await app.get(Uri.parse('http://127.0.0.1:8000/api/inventory/items?search=zzz'));
    expect(jsonDecode(miss.body)['items'], isEmpty);
  });

  test('a bill made offline is queued, then synced once the server is back', () async {
    server.up = false;
    final response = await sell(3);
    expect(response.statusCode, 202);
    expect(jsonDecode(response.body)['queued'], isTrue);
    expect(sync.pendingCount, 1);
    expect(sync.pending.single.label, contains('New bill'));

    // A second bill while still offline queues behind the first.
    await sell(2);
    expect(sync.pendingCount, 2);

    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(server.bills.length, 2);
    expect(server.stock, 5);
    expect(sync.isOnline, isTrue);
    // Each resend carries its own replay id so the server can drop duplicates.
    expect(server.bills.every((k) => k.startsWith('offline-')), isTrue);
  });

  test('nothing is sent while the server is still unreachable', () async {
    server.up = false;
    await sell(1);
    await sync.syncNow();
    expect(sync.pendingCount, 1);
    expect(server.bills, isEmpty);
  });

  test('an action the server refuses is kept with its reason', () async {
    server.up = false;
    await sell(50);
    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(sync.failed.single.error, 'Only 10 left of Dolo');

    await sync.discard(sync.failed.single);
    expect(sync.failed, isEmpty);
  });

  test('an action the server already has counts as synced, not failed', () async {
    server.up = false;
    await app.post(Uri.parse('http://127.0.0.1:8000/api/dispense'), body: '{"idempotency_key":"K1"}');
    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(sync.failed, isEmpty);
  });
}
