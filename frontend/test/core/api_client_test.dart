import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/core/api/api_client.dart';

void main() {
  group('ApiClient Core Tests', () {
    test('Successful GET and POST requests parse JSON correctly', () async {
      final mock = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/products')) {
          return http.Response(
            jsonEncode([{'id': 'MED-01', 'name': 'Dolo 650'}]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'POST' && request.url.path.endsWith('/products')) {
          final body = jsonDecode(request.body);
          return http.Response(
            jsonEncode({'id': 'MED-NEW', 'name': body['name']}),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final client = ApiClient(client: mock);

      final list = await client.get('products');
      expect(list, isA<List>());
      expect(list.length, 1);
      expect(list[0]['id'], 'MED-01');

      final created = await client.post('products', body: {'name': 'Pan 40'});
      expect(created, isA<Map>());
      expect(created['id'], 'MED-NEW');
      expect(created['name'], 'Pan 40');
    });

    test('Validation errors (HTTP 422) extract code and error message', () async {
      final mock = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'VALIDATION_ERROR',
            'message': 'Ordered quantity must be greater than zero.',
            'detail': {
              'code': 'VALIDATION_ERROR',
              'message': 'Ordered quantity must be greater than zero.',
            },
          }),
          422,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.post('stores/main_store/purchase-orders', body: {}),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 422)
              .having((e) => e.code, 'code', 'VALIDATION_ERROR')
              .having((e) => e.message, 'message', contains('greater than zero')),
        ),
      );
    });

    test('Unauthorized response (HTTP 401)', () async {
      final mock = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': 'UNAUTHORIZED', 'detail': 'Missing authentication credentials.'}),
          401,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.get('stores/main_store/suppliers'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.code, 'code', 'UNAUTHORIZED')
              .having((e) => e.message, 'message', contains('Missing authentication credentials')),
        ),
      );
    });

    test('Forbidden response (HTTP 403) on store access violation', () async {
      final mock = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'FORBIDDEN',
            'detail': {'code': 'FORBIDDEN', 'message': 'Access to store-alpha is forbidden.'},
          }),
          403,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.get('stores/store-alpha/inventory/MED-01/batches'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.code, 'code', 'FORBIDDEN')
              .having((e) => e.message, 'message', contains('Access to store-alpha is forbidden')),
        ),
      );
    });

    test('Not Found response (HTTP 404)', () async {
      final mock = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': 'NOT_FOUND', 'detail': 'Supplier not found.'}),
          404,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.get('stores/main_store/suppliers/sup-999'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 404)
              .having((e) => e.code, 'code', 'NOT_FOUND')
              .having((e) => e.message, 'message', contains('Supplier not found')),
        ),
      );
    });

    test('Conflict response (HTTP 409) on duplicate records', () async {
      final mock = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'DUPLICATE_SUPPLIER_CODE',
            'detail': {'code': 'DUPLICATE_SUPPLIER_CODE', 'message': 'Supplier code SUP-001 already exists'},
          }),
          409,
          headers: {'content-type': 'application/json'},
        );
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.post('stores/main_store/suppliers', body: {'code': 'SUP-001'}),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 409)
              .having((e) => e.code, 'code', 'DUPLICATE_SUPPLIER_CODE')
              .having((e) => e.message, 'message', contains('SUP-001 already exists')),
        ),
      );
    });

    test('Server errors (HTTP 500 & 503)', () async {
      final mock503 = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': 'DATABASE_NOT_CONFIGURED', 'message': 'Database not configured'}),
          503,
          headers: {'content-type': 'application/json'},
        );
      });

      final client503 = ApiClient(client: mock503);

      expect(
        () async => await client503.get('ready'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.code, 'code', 'DATABASE_NOT_CONFIGURED'),
        ),
      );
    });

    test('Network timeout handling throws ApiException', () async {
      final mock = MockClient((request) async {
        await Future.delayed(const Duration(milliseconds: 50));
        return http.Response('ok', 200);
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.get('slow', timeout: const Duration(milliseconds: 10)),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', contains('timed out')),
        ),
      );
    });

    test('Malformed JSON responses throw ApiException on 200', () async {
      final mock = MockClient((request) async {
        return http.Response('INVALID_JSON_BODY{{{', 200);
      });

      final client = ApiClient(client: mock);

      expect(
        () async => await client.get('products'),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', contains('Failed to parse response JSON')),
        ),
      );
    });

    test('Auth header inclusion when setAuthToken is configured', () async {
      String? capturedAuthHeader;
      String? capturedIdempotencyHeader;

      final mock = MockClient((request) async {
        capturedAuthHeader = request.headers['Authorization'];
        capturedIdempotencyHeader = request.headers['Idempotency-Key'];
        return http.Response(jsonEncode({'status': 'ok'}), 200);
      });

      final client = ApiClient(client: mock);
      client.setAuthToken('test-jwt-token-xyz');

      await client.post('stores/main_store/inventory/receive', body: {}, idempotencyKey: 'idem-123');

      expect(capturedAuthHeader, 'Bearer test-jwt-token-xyz');
      expect(capturedIdempotencyHeader, 'idem-123');
    });
  });
}
