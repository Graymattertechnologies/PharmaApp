import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_api_service.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';

void main() {
  final invoice = InvoiceFileItem(
    fileName: 'invoice.pdf',
    fileSizeBytes: 8,
    extension: '.pdf',
    bytes: Uint8List.fromList('%PDF-1.4'.codeUnits),
    sourceType: InvoiceSourceType.pdfDocument,
  );

  test('reports an upload as successful only after server creation', () async {
    final service = InvoiceApiService(
      baseUrl: 'https://pharmacy.test',
      storeId: 'store-1',
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/api/v1/stores/store-1/purchase-invoices/upload',
        );
        return http.Response(
          jsonEncode({
            'invoice_id': 'invoice-1',
            'store_id': 'store-1',
            'file_name': 'invoice.pdf',
            'file_size_bytes': 8,
            'content_type': 'application/pdf',
            'file_hash': 'abc',
            'status': 'UPLOADED',
            'preview_url': '/invoice-1/file',
            'is_duplicate': false,
            'created_at': '2026-10-16T00:00:00Z',
          }),
          201,
        );
      }),
    );

    final result = await service.uploadInvoiceFile(invoice);
    service.close();

    expect(result.success, isTrue);
    expect(result.invoiceId, 'invoice-1');
    expect(result.statusCode, 201);
  });

  test('saves a manually entered invoice as a server-created draft', () async {
    final service = InvoiceApiService(
      baseUrl: 'https://pharmacy.test',
      storeId: 'store-1',
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/api/v1/stores/store-1/purchase-invoices/manual',
        );
        expect(
          jsonDecode(request.body),
          containsPair('supplier_name', 'Entered supplier'),
        );
        return http.Response(
          jsonEncode({
            'id': 'manual-invoice-1',
            'store_id': 'store-1',
            'status': 'REVIEW_REQUIRED',
          }),
          201,
        );
      }),
    );

    final result = await service.createManualDraft({
      'supplier_name': 'Entered supplier',
      'invoice_number': 'USER-001',
      'items': <Map<String, Object>>[],
    });
    service.close();

    expect(result.success, isTrue);
    expect(result.invoiceId, 'manual-invoice-1');
    expect(result.invoiceStatus, 'REVIEW_REQUIRED');
  });

  test(
    'sends selected image and PDF bytes with their original filenames',
    () async {
      final files = [
        InvoiceFileItem(
          fileName: 'supplier-invoice.png',
          fileSizeBytes: 8,
          extension: '.png',
          bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]),
          sourceType: InvoiceSourceType.gallery,
        ),
        invoice,
      ];

      for (final file in files) {
        var receivedMultipart = false;
        final service = InvoiceApiService(
          baseUrl: 'https://pharmacy.test',
          storeId: 'store-1',
          client: MockClient((request) async {
            expect(request.method, 'POST');
            expect(
              request.headers['content-type'],
              startsWith('multipart/form-data;'),
            );
            final body = request.bodyBytes;
            final bodyText = utf8.decode(body, allowMalformed: true);
            expect(bodyText, contains('filename="${file.fileName}"'));
            expect(_containsSubsequence(body, file.bytes!), isTrue);
            receivedMultipart = true;
            return http.Response(
              jsonEncode({
                'invoice_id': 'invoice-1',
                'store_id': 'store-1',
                'file_name': file.fileName,
                'file_size_bytes': file.fileSizeBytes,
                'content_type': file.extension == '.pdf'
                    ? 'application/pdf'
                    : 'image/png',
                'file_hash': 'abc',
                'status': 'UPLOADED',
                'preview_url': '/invoice-1/file',
                'is_duplicate': false,
                'created_at': '2026-10-16T00:00:00Z',
              }),
              201,
            );
          }),
        );

        final result = await service.uploadInvoiceFile(file);
        service.close();

        expect(result.success, isTrue);
        expect(receivedMultipart, isTrue);
      }
    },
  );

  test('reports duplicate upload conflicts without claiming success', () async {
    final service = InvoiceApiService(
      baseUrl: 'https://pharmacy.test',
      storeId: 'store-1',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'detail': {
              'code': 'DUPLICATE_INVOICE_FILE',
              'message':
                  'An identical invoice document has already been uploaded',
              'invoice_id': 'invoice-existing',
            },
          }),
          409,
        ),
      ),
    );

    final result = await service.uploadInvoiceFile(invoice);
    service.close();

    expect(result.success, isFalse);
    expect(result.isDuplicate, isTrue);
    expect(result.invoiceId, 'invoice-existing');
    expect(result.statusCode, 409);
  });

  test(
    'does not treat an unconfirmed 201 response as an uploaded draft',
    () async {
      final service = InvoiceApiService(
        baseUrl: 'https://pharmacy.test',
        storeId: 'store-1',
        client: MockClient(
          (_) async => http.Response(jsonEncode({'status': 'PROCESSING'}), 201),
        ),
      );

      final result = await service.uploadInvoiceFile(invoice);
      service.close();

      expect(result.success, isFalse);
      expect(result.invoiceId, isNull);
      expect(result.invoiceStatus, isNull);
      expect(result.errorMessage, contains('did not confirm'));
    },
  );

  test(
    'reports network failures instead of fabricating a local upload',
    () async {
      final service = InvoiceApiService(
        baseUrl: 'https://pharmacy.test',
        storeId: 'store-1',
        client: MockClient((_) async => throw http.ClientException('offline')),
      );

      final result = await service.uploadInvoiceFile(invoice);
      service.close();

      expect(result.success, isFalse);
      expect(result.invoiceId, isNull);
      expect(result.warning, isNull);
      expect(result.statusCode, 0);
      expect(result.errorMessage, contains('Check your connection'));
    },
  );
}

bool _containsSubsequence(List<int> source, List<int> sought) {
  for (var start = 0; start <= source.length - sought.length; start++) {
    var matches = true;
    for (var offset = 0; offset < sought.length; offset++) {
      if (source[start + offset] != sought[offset]) {
        matches = false;
        break;
      }
    }
    if (matches) return true;
  }
  return false;
}
