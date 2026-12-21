import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/purchase_invoice_screen.dart';

const _glycometBill = 'GLYCOMET 850mgTab 58 30049099 US';

Map<String, dynamic> _suggestion(String name, String composition) =>
    {'id': name, 'name': name, 'manufacturer': 'USV Ltd', 'composition': composition, 'pack': ''};

/// A saved draft bill (reached through the duplicate-photo panel) with two
/// lines, and a catalogue that is unsure about one and sure about the other.
class _FakeServer {
  final List<String> calls = [];
  Map<String, dynamic>? savedDraft;

  late final http.Client client = MockClient((request) async {
    calls.add('${request.method} ${request.url.path}');
    final path = request.url.path;
    if (request.method == 'POST' && path.endsWith('/upload')) {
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
    if (request.method == 'GET' && path.endsWith('/purchase-invoices/PINV-1')) {
      return http.Response(
        jsonEncode({
          'id': 'PINV-1',
          'supplier_name': 'EXAMPLE AGENCIES',
          'invoice_number': 'S/50336',
          'invoice_date': '2026-10-31',
          'status': 'UPLOADED',
          'grand_total': 100.0,
          'items': [
            {'raw_medicine_name': _glycometBill, 'product_name': _glycometBill, 'quantity': 3, 'purchase_rate': 10},
            {'raw_medicine_name': 'DOLO 650 TAB', 'product_name': 'DOLO 650 TAB', 'quantity': 2, 'purchase_rate': 20},
            {'raw_medicine_name': 'MACVERT 24 (5+1)', 'product_name': 'MACVERT 24 (5+1)', 'quantity': 1, 'purchase_rate': 30},
          ],
        }),
        200,
      );
    }
    if (request.method == 'POST' && path.endsWith('/catalogue-matches')) {
      final names = (jsonDecode(request.body)['names'] as List).cast<String>();
      expect(names, [_glycometBill, 'DOLO 650 TAB', 'MACVERT 24 (5+1)']);
      return http.Response(
        jsonEncode({
          'matches': [
            {
              'input': _glycometBill,
              'autoSelect': false,
              'suggestions': [
                _suggestion('Glycomet 850 Tablet', 'Metformin 850mg'),
                _suggestion('Glycomet 850 SR Tablet', 'Metformin 850mg'),
              ],
            },
            {
              'input': 'DOLO 650 TAB',
              'autoSelect': true,
              'suggestions': [_suggestion('Dolo 650 Tablet', 'Paracetamol 650mg')],
            },
            {'input': 'MACVERT 24 (5+1)', 'autoSelect': false, 'suggestions': []},
          ],
        }),
        200,
      );
    }
    if (request.method == 'PUT' && path.endsWith('/purchase-invoices/PINV-1')) {
      savedDraft = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({'invoice_id': 'PINV-1', ...savedDraft!}), 200);
    }
    return http.Response('{}', 404);
  });
}

Future<void> _openDraftInReview(WidgetTester tester, _FakeServer server) async {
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
  await tester.tap(find.byKey(const Key('duplicate_open_button')));
  await tester.pumpAndSettle();
}

String _nameField(WidgetTester tester, int line) =>
    tester.widget<TextFormField>(find.byKey(Key('manual_line_${line}_medicine'))).controller!.text;

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(800, 2400);
    view.devicePixelRatio = 1.0;
  });
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  testWidgets('a clear match is filled in and a close call waits for the owner', (tester) async {
    final server = _FakeServer();
    await _openDraftInReview(tester, server);

    expect(server.calls, contains('POST /api/v1/stores/test_store/purchase-invoices/catalogue-matches'));
    // Dolo: one clear winner, so it is filled in and shown as a catalogue match.
    expect(_nameField(tester, 1), 'Dolo 650 Tablet');
    expect(find.byKey(const Key('catalogue_match_1')), findsOneWidget);
    // Glycomet: plain or SR cannot be told from the bill, so the owner chooses.
    expect(_nameField(tester, 0), _glycometBill);
    expect(find.byKey(const Key('catalogue_choices_0')), findsOneWidget);
    expect(find.text('Which medicine is this?'), findsOneWidget);
    expect(find.text('Glycomet 850 SR Tablet'), findsOneWidget);
    // Macvert is not in the catalogue: the bill text stays.
    expect(_nameField(tester, 2), 'MACVERT 24 (5+1)');
    expect(find.byKey(const Key('catalogue_none_2')), findsOneWidget);
  });

  testWidgets('choosing a catalogue medicine saves its name and keeps the bill text', (tester) async {
    final server = _FakeServer();
    await _openDraftInReview(tester, server);

    await tester.ensureVisible(find.byKey(const Key('catalogue_option_0_0')));
    await tester.tap(find.byKey(const Key('catalogue_option_0_0')));
    await tester.pumpAndSettle();

    expect(_nameField(tester, 0), 'Glycomet 850 Tablet');
    expect(find.byKey(const Key('catalogue_match_0')), findsOneWidget);
    expect(find.byKey(const Key('catalogue_choices_0')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('review_save_draft_button')));
    await tester.tap(find.byKey(const Key('review_save_draft_button')));
    await tester.pumpAndSettle();

    final items = (server.savedDraft!['items'] as List).cast<Map<String, dynamic>>();
    expect(items[0]['product_name'], 'Glycomet 850 Tablet');
    expect(items[0]['product_id'], 'Glycomet 850 Tablet');
    expect(items[0]['raw_medicine_name'], _glycometBill);
    expect(items[1]['product_name'], 'Dolo 650 Tablet');
    expect(items[2]['product_name'], 'MACVERT 24 (5+1)');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the owner can keep the bill text, and pick from the catalogue later', (tester) async {
    final server = _FakeServer();
    await _openDraftInReview(tester, server);

    await tester.ensureVisible(find.byKey(const Key('catalogue_keep_bill_text_0')));
    await tester.tap(find.byKey(const Key('catalogue_keep_bill_text_0')));
    await tester.pumpAndSettle();

    expect(_nameField(tester, 0), _glycometBill);
    expect(find.byKey(const Key('catalogue_choices_0')), findsNothing);
    expect(find.byKey(const Key('catalogue_pick_0')), findsOneWidget);

    await tester.tap(find.byKey(const Key('catalogue_pick_0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('catalogue_choices_0')), findsOneWidget);
  });
}
