import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api/api_client.dart';

void main() {
  test('prescription upload and view use the selected customer ID', () async {
    final requests = <http.Request>[];
    final api = ApiClient(
      baseUrl: 'http://test/api/v1',
      headers: const {'X-Store-Role': 'owner'},
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'id': 'prescription-1',
              'customer_id': 'customer-42',
              'notes': null,
              'photo_ref': 'opaque.jpg',
              'photo_upload_enabled': true,
              'status': 'uploaded',
              'created_at': '2026-10-23T00:00:00Z',
              'updated_at': '2026-10-23T00:00:00Z',
            }),
            200,
          );
        }
        return http.Response.bytes([0xff, 0xd8, 0xff, 0x01], 200);
      }),
    );

    final result = await api.uploadCustomerPrescription(
      's1',
      'customer-42',
      filename: 'selected.jpg',
      bytes: [0xff, 0xd8, 0xff, 0x01],
    );
    expect(result.customerId, 'customer-42');
    expect(
      requests.single.url.path,
      '/api/v1/stores/s1/customers/customer-42/prescriptions/photo',
    );
    expect(
      requests.single.headers['content-type'],
      startsWith('multipart/form-data;'),
    );
    expect(
      requests.single.bodyBytes,
      containsAllInOrder([0xff, 0xd8, 0xff, 0x01]),
    );

    final bytes = await api.getCustomerPrescriptionPhoto('s1', 'customer-42');
    expect(bytes, [0xff, 0xd8, 0xff, 0x01]);
    expect(
      requests.last.url.path,
      '/api/v1/stores/s1/customers/customer-42/prescriptions/photo',
    );
  });
}
