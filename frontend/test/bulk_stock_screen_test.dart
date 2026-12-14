import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/features/stock_import/screens/bulk_stock_screen.dart';
import 'package:pharmacy_app/features/stock_import/services/stock_import_api.dart';

const List<Map<String, dynamic>> _fields = <Map<String, dynamic>>[
  {'key': 'medicineName', 'label': 'Medicine name', 'required': true},
  {'key': 'barcode', 'label': 'Barcode', 'required': false},
  {'key': 'batchNumber', 'label': 'Batch number', 'required': true},
  {'key': 'expiryDate', 'label': 'Expiry date', 'required': true},
  {'key': 'quantity', 'label': 'Quantity', 'required': true},
  {'key': 'sellingPrice', 'label': 'Selling price / MRP', 'required': true},
  {'key': 'purchaseRate', 'label': 'Purchase rate', 'required': false},
  {'key': 'reorderLevel', 'label': 'Reorder level', 'required': false},
];

Map<String, dynamic> _job({
  required String status,
  required int errors,
  List<Map<String, dynamic>> rows = const [],
  Map<String, dynamic>? result,
}) {
  final ready = rows.where((r) => r['status'] == 'READY').length;
  return <String, dynamic>{
    'id': 'job-1',
    'fileName': 'old-stock.csv',
    'fileType': 'csv',
    'status': status,
    'headers': <String>['Item Name', 'Batch No', 'Exp', 'Qty', 'MRP'],
    'columnMap': <String, dynamic>{
      'medicineName': 'Item Name',
      'barcode': null,
      'batchNumber': 'Batch No',
      'expiryDate': 'Exp',
      'quantity': 'Qty',
      'sellingPrice': 'MRP',
      'purchaseRate': null,
      'reorderLevel': null,
    },
    'missingColumns': <String>[],
    'fields': _fields,
    'totalRows': rows.length,
    'result': result,
    'summary': <String, dynamic>{
      'totalRows': rows.length,
      'counts': {'READY': ready, 'WARNING': 0, 'ERROR': errors, 'SKIPPED': 0},
      'rowsToImport': ready,
      'newBatches': ready,
      'addToExisting': 0,
      'notInCatalogue': ready,
      'expiredBatches': 0,
      'totalQuantity': ready * 20,
      'stockValue': ready * 600.0,
      'purchaseValue': 0,
      'canConfirm': errors == 0 && ready > 0,
    },
    'rows': rows,
    'page': 1,
    'pageSize': 50,
    'matchingRows': rows.length,
  };
}

Map<String, dynamic> _row(int rowNo, String name, {String? error}) {
  return <String, dynamic>{
    'rowNo': rowNo,
    'status': error == null ? 'READY' : 'ERROR',
    'raw': {'Item Name': name, 'Batch No': 'B$rowNo', 'Exp': '08/28', 'Qty': 20, 'MRP': 30},
    'edits': <String, dynamic>{},
    'skipped': false,
    'addToExisting': false,
    'values': {
      'medicineName': name,
      'batchNumber': 'B$rowNo',
      'expiryDate': '2028-08-31',
      'quantity': 20,
      'sellingPrice': 30.0,
    },
    'errors': error == null ? [] : [{'field': 'expiryDate', 'message': error}],
    'warnings': [],
    'skipReason': null,
    'catalog': null,
    'existing': null,
  };
}

/// A fake server: [recent] is what GET /stock-imports lists, [current] is
/// what the import endpoints return, and [calls] records every request.
class _FakeServer {
  _FakeServer({required this.recent, required this.current});

  List<Map<String, dynamic>> recent;
  Map<String, dynamic> current;
  Map<String, dynamic>? afterConfirm;
  final List<String> calls = <String>[];

  late final MockClient client = MockClient((http.Request request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    if (request.method == 'GET' && path == '/api/stock-imports') {
      return http.Response(jsonEncode({'imports': recent}), 200);
    }
    if (request.method == 'POST' && path.endsWith('/confirm')) {
      return http.Response(jsonEncode({'import': afterConfirm}), 200);
    }
    return http.Response(jsonEncode({'import': current}), 200);
  });

  StockImportApi get api => StockImportApi(client: client, baseUrl: 'http://test');
}

Future<void> _open(WidgetTester tester, StockImportApi api) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: BulkStockScreen(api: api)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => ApiSession.user = <String, dynamic>{'role': 'SHOP_OWNER'});
  tearDown(() => ApiSession.user = <String, dynamic>{});

  testWidgets('starts at the upload step, files only', (tester) async {
    final server = _FakeServer(recent: [], current: {});
    await _open(tester, server.api);

    expect(find.text('Upload stock file'), findsOneWidget);
    expect(find.text('Choose file'), findsOneWidget);
    expect(find.text('Excel template'), findsOneWidget);
    expect(find.text('CSV template'), findsOneWidget);
    // The old typed "Name | barcode | ..." entry is gone.
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('rows with errors keep Confirm disabled', (tester) async {
    final job = _job(
      status: 'REVIEW',
      errors: 1,
      rows: [_row(5, 'Dolo 650', error: "Expiry date 'soon' is not a date")],
    );
    final server = _FakeServer(recent: [job], current: job);
    await _open(tester, server.api);

    expect(find.text('You have an import waiting for review'), findsOneWidget);
    await tester.tap(find.text('Continue review'));
    await tester.pumpAndSettle();

    expect(find.text('Dolo 650'), findsOneWidget);
    expect(find.text("Expiry date 'soon' is not a date"), findsOneWidget);
    expect(find.text('Needs fixing'), findsOneWidget);
    expect(find.textContaining('need fixing or skipping'), findsOneWidget);
    final confirm = tester.widget<FilledButton>(
      find.ancestor(of: find.text('Confirm import'), matching: find.byWidgetPredicate((w) => w is FilledButton)),
    );
    expect(confirm.onPressed, isNull);
    expect(server.calls.where((c) => c.endsWith('/confirm')), isEmpty);
  });

  testWidgets('confirming adds the stock and shows the result', (tester) async {
    final job = _job(status: 'REVIEW', errors: 0, rows: [_row(2, 'Pan 40'), _row(3, 'Azee 500')]);
    final server = _FakeServer(recent: [job], current: job)
      ..afterConfirm = _job(
        status: 'CONFIRMED',
        errors: 0,
        result: {
          'created': 2,
          'addedToExisting': 0,
          'totalQuantity': 40,
          'summary': {
            'counts': {'SKIPPED': 1},
          },
        },
      );
    await _open(tester, server.api);
    await tester.tap(find.text('Continue review'));
    await tester.pumpAndSettle();

    expect(find.text('2 batch(es) · 40 units · ₹1200.00'), findsOneWidget);
    await tester.tap(find.text('Confirm import'));
    await tester.pumpAndSettle();
    expect(find.text('Add this stock?'), findsOneWidget);
    await tester.tap(find.text('Add to stock'));
    await tester.pumpAndSettle();

    expect(server.calls, contains('POST /api/stock-imports/job-1/confirm'));
    expect(find.text('Stock added'), findsOneWidget);
    expect(find.textContaining('2 new batch(es) added'), findsOneWidget);
    expect(find.textContaining('1 row(s) skipped'), findsOneWidget);
    expect(find.text('Open stock list'), findsOneWidget);
  });

  testWidgets('staff are told only the owner can import', (tester) async {
    ApiSession.user = <String, dynamic>{'role': 'STAFF'};
    final server = _FakeServer(recent: [], current: {});
    await _open(tester, server.api);

    expect(find.text('Only the owner can import stock'), findsOneWidget);
    expect(find.text('Choose file'), findsNothing);
    expect(server.calls, isEmpty);
  });
}
