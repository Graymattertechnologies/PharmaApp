import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/purchase_invoice_screen.dart';

/// A server where the photo matches saved bill PINV-1 until that bill is deleted.
class _FakeServer {
  _FakeServer({required this.status, this.stockAdded = true});

  final String status;
  final bool stockAdded;
  bool deleted = false;
  int uploads = 0;
  final List<String> calls = [];

  late final http.Client client = MockClient((request) async {
    calls.add('${request.method} ${request.url.path}');
    final path = request.url.path;
    if (request.method == 'POST' && path.endsWith('/upload')) {
      uploads++;
      if (!deleted) {
        return http.Response(
          jsonEncode({
            'detail': {
              'code': 'DUPLICATE_INVOICE_FILE',
              'message': 'An identical invoice document has already been uploaded',
              'invoice_id': 'PINV-1',
            },
          }),
          409,
        );
      }
      return http.Response(
        jsonEncode({
          'invoice_id': 'PINV-2',
          'store_id': 'test_store',
          'file_name': 'bill.png',
          'file_size_bytes': 8,
          'content_type': 'image/png',
          'file_hash': 'h',
          'status': 'UPLOADED',
          'preview_url': '/f',
          'is_duplicate': false,
          'created_at': '2026-12-18T00:00:00Z',
        }),
        201,
      );
    }
    if (request.method == 'GET' && path.endsWith('/purchase-invoices/PINV-1')) {
      return http.Response(
        jsonEncode({
          'id': 'PINV-1',
          'store_id': 'test_store',
          'supplier_name': 'EXAMPLE DISTRIBUTORS',
          'invoice_number': 'L264',
          'invoice_date': '2026-12-10',
          'status': status,
          'grand_total': 450.0,
          'items': [],
        }),
        200,
      );
    }
    if (request.method == 'GET' && path.endsWith('/purchase-invoices/PINV-1/bill')) {
      final open = status != 'CONFIRMED' || !stockAdded;
      return http.Response(
        jsonEncode({
          'invoice_id': 'PINV-1',
          'status': open ? 'NEEDS_REVIEW' : 'APPROVED',
          'needs_scan': false,
          'is_saved': true,
          'is_confirmed': status == 'CONFIRMED',
          'form': {'supplier_name': 'EXAMPLE DISTRIBUTORS', 'invoice_number': 'L264', 'items': [], 'printed': {}},
          'scan_form': null,
          'notes': [],
          'pages': 0,
          'accepted': [],
          'check': {'result': 'NEEDS_REVIEW', 'flags': [], 'missing_counts': [], 'items': [], 'totals': {}},
        }),
        200,
      );
    }
    if (request.method == 'DELETE' && path.endsWith('/purchase-invoices/PINV-1')) {
      deleted = true;
      return http.Response(jsonEncode({'status': 'DELETED', 'invoice_id': 'PINV-1'}), 200);
    }
    return http.Response('{}', 404);
  });
}

Future<void> _uploadPhoto(WidgetTester tester, _FakeServer server) async {
  // A real 1x1 PNG, so the picker's image checks accept it.
  final bytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );
  await tester.pumpWidget(
    MaterialApp(
      home: PurchaseInvoiceScreen(
        storeId: 'test_store',
        apiBaseUrl: 'https://pharmacy.test',
        apiClient: server.client,
        initialView: 'upload',
        onPickImage: () async => InvoiceFileItem(
          fileName: 'bill.png',
          fileSizeBytes: bytes.length,
          extension: '.png',
          bytes: bytes,
          sourceType: InvoiceSourceType.gallery,
          status: InvoiceUploadStatus.previewReady,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.ensureVisible(find.byKey(const Key('action_gallery_upload')));
  await tester.tap(find.byKey(const Key('action_gallery_upload')));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('confirm_upload_button')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(800, 1600);
    view.devicePixelRatio = 1.0;
  });
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  testWidgets('a matching draft can be deleted and the photo goes up again', (tester) async {
    final server = _FakeServer(status: 'REVIEW_REQUIRED');
    await _uploadPhoto(tester, server);

    expect(find.byKey(const Key('duplicate_bill_panel')), findsOneWidget);
    expect(find.text('This bill is already saved as a draft'), findsOneWidget);
    expect(find.textContaining('EXAMPLE DISTRIBUTORS'), findsOneWidget);
    expect(find.byKey(const Key('duplicate_open_button')), findsOneWidget);
    // Retrying the same file can never work, so it is not offered.
    expect(find.byKey(const Key('retry_invoice_upload_button')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('duplicate_delete_button')));
    await tester.tap(find.byKey(const Key('duplicate_delete_button')));
    await tester.pumpAndSettle();
    expect(find.text('Delete this draft?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm_delete_draft_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(server.calls, contains('DELETE /api/v1/stores/test_store/purchase-invoices/PINV-1'));
    expect(server.uploads, 2);
    expect(find.byKey(const Key('duplicate_bill_panel')), findsNothing);
    expect(find.textContaining('Invoice uploaded successfully'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a matching draft opens in review with a delete option', (tester) async {
    final server = _FakeServer(status: 'REVIEW_REQUIRED');
    await _uploadPhoto(tester, server);

    await tester.tap(find.byKey(const Key('duplicate_open_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('approve_bill')), findsOneWidget);
    expect(find.byKey(const Key('review_delete_draft_button')), findsOneWidget);
    expect(find.text('L264'), findsOneWidget);
  });

  testWidgets('a confirmed bill can only be opened, never deleted', (tester) async {
    final server = _FakeServer(status: 'CONFIRMED');
    await _uploadPhoto(tester, server);

    expect(find.text('This bill is already saved and confirmed'), findsOneWidget);
    expect(find.byKey(const Key('duplicate_open_button')), findsOneWidget);
    expect(find.byKey(const Key('duplicate_delete_button')), findsNothing);
    expect(find.byKey(const Key('retry_invoice_upload_button')), findsNothing);
    expect(server.calls.where((c) => c.startsWith('DELETE')), isEmpty);
  });

  testWidgets('a confirmed bill without stock opens to be checked', (tester) async {
    final server = _FakeServer(status: 'CONFIRMED', stockAdded: false);
    await _uploadPhoto(tester, server);

    expect(find.textContaining('Its stock was not added yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('duplicate_open_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('approve_bill')), findsOneWidget);
    // Confirmed bills are never deleted.
    expect(find.byKey(const Key('review_delete_draft_button')), findsNothing);
  });
}
