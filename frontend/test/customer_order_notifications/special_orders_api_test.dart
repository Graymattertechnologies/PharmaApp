import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/modules/customer_order_notifications/data/special_order_models.dart';
import 'package:pharmacy_app/modules/customer_order_notifications/data/special_orders_api.dart';

http.Response _json(int status, Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _order({String status = 'ordered'}) => {
  'id': 'o1',
  'store_id': 's1',
  'customer_id': 'c1',
  'status': status,
  'po_ref': 'PO-1',
  'note': null,
  'created_by': 'pharmacist-1',
  'created_at': '2026-11-11T10:00:00Z',
  'updated_at': '2026-11-11T10:00:00Z',
  'items': [
    {
      'id': 'i1',
      'medicine_id': null,
      'medicine_name': 'Dolo 650',
      'quantity': 2,
      'unit': 'strip',
      'status': 'ordered',
      'eta_days': 3,
      'expected_date': '2026-11-14',
      'delay_note': null,
    },
  ],
  'last_message_kind': 'order_placed',
  'last_message_at': '2026-11-11T10:05:00Z',
};

void main() {
  test('createOrder sends app headers, idempotency key and trimmed body', () async {
    late http.Request captured;
    final api = SpecialOrdersApi(
      baseUrl: 'http://api.test/api/v1',
      headers: {'X-Store-Role': 'owner', 'X-User-Id': 'pharmacist-1'},
      client: MockClient((request) async {
        captured = request;
        return _json(201, _order());
      }),
    );

    final order = await api.createOrder(
      's1',
      customerId: 'c1',
      items: [SpecialOrderItemDraft(medicineName: 'Dolo 650', quantity: 2)],
      poRef: '  PO-1 ',
      note: '   ',
      idempotencyKey: 'key-1',
    );

    expect(captured.method, 'POST');
    expect(captured.url.toString(), 'http://api.test/api/v1/stores/s1/special-orders');
    expect(captured.headers['Idempotency-Key'], 'key-1');
    expect(captured.headers['X-Store-Role'], 'owner');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['po_ref'], 'PO-1');
    expect(body.containsKey('note'), isFalse);
    expect(body['items'], [
      {'medicine_name': 'Dolo 650', 'quantity': 2, 'unit': 'strip'},
    ]);
    expect(order.items.single.etaDays, 3);
    expect(order.lastMessageKind, MessageKind.orderPlaced);
  });

  test('backend error envelope becomes ApiException with the backend code', () async {
    final api = SpecialOrdersApi(
      baseUrl: 'http://api.test',
      headers: const {},
      client: MockClient(
        (_) async => _json(409, {'detail': 'Set an ETA on at least one medicine first', 'code': 'NO_ETA_SET'}),
      ),
    );
    await expectLater(
      api.recordMessage('s1', 'o1', kind: MessageKind.etaUpdate, language: 'en', text: 'x', idempotencyKey: 'k'),
      throwsA(isA<ApiException>()
          .having((e) => e.code, 'code', 'NO_ETA_SET')
          .having((e) => e.statusCode, 'statusCode', 409)),
    );
  });

  test('validation errors map to field errors', () async {
    final api = SpecialOrdersApi(
      baseUrl: 'http://api.test',
      headers: const {},
      client: MockClient(
        (_) async => _json(422, {
          'detail': [
            {'loc': ['body', 'items'], 'msg': 'List should have at least 1 item', 'type': 'too_short'},
          ],
        }),
      ),
    );
    await expectLater(
      api.createOrder('s1', customerId: 'c1', items: const [], idempotencyKey: 'k'),
      throwsA(isA<ApiException>()
          .having((e) => e.fieldErrors['items'], 'items error', 'List should have at least 1 item')
          .having((e) => e.isValidation, 'isValidation', isTrue)),
    );
  });

  test('preview and item update hit the right paths and parse Telugu text', () async {
    final paths = <String>[];
    final api = SpecialOrdersApi(
      baseUrl: 'http://api.test',
      headers: const {},
      client: MockClient((request) async {
        paths.add('${request.method} ${request.url.path}?${request.url.query}');
        if (request.method == 'PATCH') {
          expect(jsonDecode(request.body), {'eta_days': null});
          return _json(200, (_order()['items'] as List).first as Map<String, dynamic>);
        }
        return _json(200, {
          'kind': 'eta_update',
          'language': 'te',
          'text': 'నమస్తే Lakshmi గారు,',
          'recipient_mobile': '9876543210',
          'can_send': false,
          'blocked_reason': 'NO_ETA_SET',
        });
      }),
    );

    final preview = await api.previewMessage('s1', 'o1', MessageKind.etaUpdate, language: 'te');
    expect(preview.text, startsWith('నమస్తే'));
    expect(preview.canSend, isFalse);
    expect(preview.blockedReason, 'NO_ETA_SET');
    await api.updateItem('s1', 'o1', 'i1', {'eta_days': null});
    expect(paths, [
      'GET /stores/s1/special-orders/o1/messages/eta_update/preview?language=te',
      'PATCH /stores/s1/special-orders/o1/items/i1?',
    ]);
  });

  test('new idempotency keys are unique', () {
    final api = SpecialOrdersApi(baseUrl: 'x', headers: const {});
    expect(api.newIdempotencyKey('a'), isNot(api.newIdempotencyKey('a')));
  });
}
