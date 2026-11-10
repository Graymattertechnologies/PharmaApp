import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';

void main() {
  test('request timeout is reported separately from offline status', () async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000/api/v1',
      headers: const {},
      client: MockClient((_) async => throw TimeoutException('timed out')),
    );

    await expectLater(
      api.listUdhaar('s1'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.code, 'code', 'TIMEOUT')
            .having((error) => error.isOffline, 'isOffline', isFalse),
      ),
    );
  });

  test('backend connection failure includes configured backend URL', () async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000/api/v1',
      headers: const {},
      client: MockClient((_) async => throw http.ClientException('connection refused')),
    );

    await expectLater(
      api.listUdhaar('s1'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.code, 'code', 'BACKEND_UNAVAILABLE')
            .having((error) => error.message, 'message', contains('127.0.0.1:8000')),
      ),
    );
  });

  test('unexpected client exceptions are not mislabeled as offline', () async {
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:8000/api/v1',
      headers: const {},
      client: MockClient((_) async => throw StateError('response processing failed')),
    );

    await expectLater(
      api.listUdhaar('s1'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.code, 'code', 'REQUEST_FAILED')
            .having((error) => error.message, 'message', contains('response processing failed'))
            .having((error) => error.isOffline, 'isOffline', isFalse),
      ),
    );
  });

  for (final status in [400, 404, 409, 422, 500]) {
    test('HTTP $status remains an API response error', () async {
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:8000/api/v1',
        headers: const {},
        client: MockClient((_) async => http.Response(
              '{"detail":"api rejected request"}',
              status,
              headers: const {'content-type': 'application/json'},
            )),
      );

      await expectLater(
        api.listUdhaar('s1'),
        throwsA(
          isA<ApiException>()
              .having((error) => error.statusCode, 'statusCode', status)
              .having((error) => error.message, 'message', 'api rejected request')
              .having((error) => error.isOffline, 'isOffline', isFalse),
        ),
      );
    });
  }
}
