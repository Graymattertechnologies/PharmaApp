import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/core/offline/offline_stock_count.dart';
import 'package:pharmacy_app/core/offline/offline_sync.dart';

const base = 'http://127.0.0.1:8000/api/v1/stores/shop-1/inventory/reconciliations';

/// A count of 250 batches (two full pages of 200), like the server's.
class _Server {
  bool up = true;
  String status = 'IN_PROGRESS';
  final steps = <String>[];
  bool started = false;
  late final List<Map<String, dynamic>> lines = [
    for (var i = 0; i < 250; i++)
      {
        'batch_id': 'B$i',
        'product_name': i == 7 ? 'Glycomet GP 2mg' : 'Medicine $i',
        'batch_number': 'BN$i',
        'expiry_date': null,
        'base_unit': 'TABLET',
        'system_base': 10,
        'counted_base': null,
      },
  ];

  Map<String, dynamic> summary() => {
        'id': 'R1',
        'status': status,
        'scope': 'FULL_STORE',
        'created_by': 'owner',
        'created_at': '2026-12-22T09:36:00Z',
        'lines_total': lines.length,
        'lines_counted': lines.where((l) => l['counted_base'] != null).length,
        'lines_with_variance':
            lines.where((l) => l['counted_base'] != null && l['counted_base'] != l['system_base']).length,
      };

  late final MockClient client = MockClient((request) async {
    if (!up) throw http.ClientException('Failed to fetch', request.url);
    final path = request.url.path;
    if (path == '/health') return http.Response('{}', 200);
    if (request.method == 'GET' && path.endsWith('/inventory/count-lines')) {
      return http.Response(jsonEncode({'lines': [for (final l in lines) {...l, 'counted_base': null}], 'total': lines.length}), 200);
    }
    if (request.method == 'GET' && path.endsWith('/inventory/reconciliations')) {
      return http.Response(jsonEncode({'items': started ? [summary()] : [], 'total': started ? 1 : 0}), 200);
    }
    if (request.method == 'POST' && path.endsWith('/inventory/reconciliations')) {
      steps.add('start');
      started = true;
      return http.Response(jsonEncode(summary()), 201);
    }
    if (request.method == 'GET' && path.endsWith('/reconciliations/R1')) {
      final q = request.url.queryParameters;
      final page = int.parse(q['page'] ?? '1');
      final size = int.parse(q['page_size'] ?? '50');
      final start = (page - 1) * size;
      return http.Response(
        jsonEncode({
          'recon': summary(),
          'lines': lines.sublist(start.clamp(0, lines.length), (start + size).clamp(0, lines.length)),
          'total': lines.length,
        }),
        200,
      );
    }
    if (request.method == 'PUT' && path.endsWith('/R1/counts')) {
      steps.add('counts');
      for (final c in (jsonDecode(request.body)['counts'] as List)) {
        lines.firstWhere((l) => l['batch_id'] == c['batch_id'])['counted_base'] = c['counted_base'];
      }
      return http.Response(jsonEncode(summary()), 200);
    }
    final step = RegExp(r'/R1/(submit|approve)$').firstMatch(path)?.group(1);
    if (request.method == 'POST' && step != null) {
      steps.add(step);
      if (step == 'submit' && status != 'IN_PROGRESS') return http.Response('{"detail":"Only IN_PROGRESS"}', 400);
      status = step == 'submit' ? 'PENDING_APPROVAL' : 'APPROVED';
      return http.Response(jsonEncode(summary()), 200);
    }
    return http.Response('{}', 404);
  });
}

void main() {
  late _Server server;
  late OfflineSync sync;
  late http.Client app;

  setUp(() {
    server = _Server();
    sync = OfflineSync.forTest(server.client);
    OfflineStockCount(sync).install();
    app = OfflineAwareClient(server.client, sync);
    ApiSession.accessToken = 't';
    ApiSession.user = {'_id': 'owner-1', 'role': 'SHOP_OWNER', 'ownerStoreId': 'shop-1'};
  });

  tearDown(ApiSession.clear);

  Future<Map<String, dynamic>> page(String query) async =>
      jsonDecode((await app.get(Uri.parse('$base/R1?$query'))).body) as Map<String, dynamic>;

  test('a whole stock count can be counted, submitted and approved offline', () async {
    // Opened online: page 1 of 50, and the whole list is saved behind it.
    await page('view=all&page=1&page_size=50');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    server.up = false;
    // Pages never opened online still load.
    final page3 = await page('view=all&page=3&page_size=50');
    expect((page3['lines'] as List).first['batch_id'], 'B100');

    // Counts entered offline.
    await app.put(Uri.parse('$base/R1/counts'),
        body: jsonEncode({'counts': [{'batch_id': 'B7', 'counted_base': 50}, {'batch_id': 'B8', 'counted_base': 10}]}));
    final variance = await page('view=variance&page=1&page_size=50');
    expect((variance['lines'] as List).single['product_name'], 'Glycomet GP 2mg');
    expect(variance['recon']['lines_counted'], 2);
    expect(variance['recon']['lines_with_variance'], 1);
    expect((await page('view=uncounted&page=1&page_size=1'))['total'], 248);
    expect(((await page('view=all&q=glycomet&page=1&page_size=50'))['lines'] as List), hasLength(1));

    // Submit and approve offline: the count shows as approved at once.
    final submitted = await app.post(Uri.parse('$base/R1/submit'));
    expect(OfflineSync.wasQueued(submitted), isTrue);
    await app.post(Uri.parse('$base/R1/approve'));
    final after = await page('view=all&page=1&page_size=1');
    expect(after['recon']['status'], 'APPROVED');
    expect(after['recon']['pendingSync'], isTrue);

    // Back online: everything reaches the server, in order.
    server.up = true;
    await sync.syncNow();
    expect(sync.pendingCount, 0);
    expect(sync.failed, isEmpty);
    expect(server.steps, ['counts', 'submit', 'approve']);
    expect(server.status, 'APPROVED');
  });

  test('a count can be started offline, done, and synced under its real id', () async {
    final countLines = Uri.parse('http://127.0.0.1:8000/api/v1/stores/shop-1/inventory/count-lines');
    final listUrl = Uri.parse('$base?page=1&page_size=20');
    await app.get(countLines); // downloaded for offline use
    await app.get(listUrl);
    server.up = false;

    final started = await app.post(Uri.parse(base), body: jsonEncode({'note': 'evening count'}));
    final tempId = jsonDecode(started.body)['id'] as String;
    final first = jsonDecode((await app.get(Uri.parse('$base/$tempId?view=all&page=2&page_size=50'))).body);
    expect(first['total'], 250);
    expect((first['lines'] as List).first['batch_id'], 'B50');
    expect(first['recon']['note'], 'evening count');

    final list = jsonDecode((await app.get(listUrl)).body);
    expect((list['items'] as List).first['id'], tempId);
    expect((list['items'] as List).first['status'], 'IN_PROGRESS');

    await app.put(Uri.parse('$base/$tempId/counts'),
        body: jsonEncode({'counts': [{'batch_id': 'B7', 'counted_base': 50}]}));
    await app.post(Uri.parse('$base/$tempId/submit'));
    await app.post(Uri.parse('$base/$tempId/approve'));
    final done = jsonDecode((await app.get(Uri.parse('$base/$tempId?view=variance&page=1&page_size=50'))).body);
    expect(done['recon']['status'], 'APPROVED');
    expect((done['lines'] as List).single['batch_id'], 'B7');

    server.up = true;
    await sync.syncNow();
    expect(sync.failed, isEmpty);
    expect(server.steps, ['start', 'counts', 'submit', 'approve']);
    expect(server.status, 'APPROVED');
    expect(server.lines.firstWhere((l) => l['batch_id'] == 'B7')['counted_base'], 50);
  });
}
