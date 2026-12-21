import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_preview_dialog.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import 'package:pharmacy_app/screens/new_bill_screen.dart';
import 'package:pharmacy_app/screens/settings_screen.dart';
import 'package:pharmacy_app/screens/sync_status_screen.dart';
import 'package:pharmacy_app/utils/expiry_check.dart';

Map<String, dynamic> _batch(String id, String expiry, int qty, {double price = 2.1}) => {
  '_id': id,
  'productId': 'P-DOLO',
  'medicineName': 'Dolo 650mg',
  'batchNumber': id,
  'expiryDate': expiry,
  'quantity': qty,
  'sellingPrice': price,
};

void main() {
  final bills = <Map<String, dynamic>>[];

  /// Runs the test against a stand-in server with two batches of Dolo.
  Future<void> withServer(WidgetTester tester, Widget screen, Future<void> Function() body) {
    bills.clear();
    tester.view.physicalSize = const Size(360 * 2, 1600 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    return http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump(const Duration(seconds: 1));
      await body();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }, () => MockClient((req) async {
      Object answer = {'items': <Object>[], 'count': 0};
      if (req.url.path.endsWith('/inventory/items')) {
        answer = {
          'items': [_batch('D-LATE', '2099-03-31', 2), _batch('D-SOON', '2098-08-31', 1)],
        };
      }
      if (req.method == 'POST' && req.url.path.endsWith('/bills')) {
        bills.add(jsonDecode(req.body) as Map<String, dynamic>);
      }
      return http.Response(jsonEncode(answer), 200, headers: {'content-type': 'application/json'});
    }));
  }

  Future<void> addDolo(WidgetTester tester) async {
    await tester.enterText(find.widgetWithText(TextField, 'Search stock or speak medicine name'), 'Dolo');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Add'), findsOneWidget); // bug 9: one entry, not one per batch
    expect(find.text('2 batches · Exp Aug 2098 · ₹2.1 · 3 left'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pump();
  }

  testWidgets('bugs 1, 7, 9: one entry, one line, never above stock', (tester) async {
    await withServer(tester, const NewBillScreen(), () async {
      await addDolo(tester);
      await addDolo(tester);
      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
      expect(find.text('₹4.20'), findsWidgets);

      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pump();
      expect(find.text('3'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pump();
      expect(find.text('Only 3 in stock'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await addDolo(tester);
      expect(find.text('3'), findsOneWidget);
    });
  });

  testWidgets('bug 8: the voice help heading fits a narrow phone', (tester) async {
    await withServer(tester, const NewBillScreen(), () async {
      await tester.tap(find.byIcon(Icons.record_voice_over_outlined));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Voice input and slash commands'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('bug 5: no sync button on the sync page', (tester) async {
    await withServer(tester, const SyncStatusScreen(), () async {
      expect(find.byKey(const Key('header_sync')), findsNothing);
      expect(find.byKey(const Key('header_profile')), findsOneWidget);
    });
  });

  testWidgets('bug 6: no profile button on the profile page', (tester) async {
    await withServer(tester, const SettingsScreen(), () async {
      expect(find.byKey(const Key('header_profile')), findsNothing);
      expect(find.byKey(const Key('header_sync')), findsOneWidget);
    });
  });

  testWidgets('bug 3: the upload preview is in one language', (tester) async {
    for (final source in InvoiceSourceType.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: InvoicePreviewDialog(
            key: ValueKey(source),
            item: InvoiceFileItem(fileName: 'bill.pdf', fileSizeBytes: 2048, extension: 'pdf', sourceType: source),
            onConfirmUpload: (_) {},
            onReselect: () {},
          ),
        ),
      );
      final telugu = RegExp('[\u0C00-\u0C7F]');
      expect(find.textContaining(telugu), findsNothing);
      expect(find.text('Document Preview'), findsOneWidget);
    }
  });

  test('batches with different prices stay apart', () {
    final out = groupedMedicines([
      _batch('A', '2099-01-31', 5),
      _batch('B', '2099-02-28', 5, price: 3),
      _batch('C', '2099-03-31', 5),
    ]);
    expect(out.map((e) => (e['_id'], e['quantity'], e['batchCount'])), [('A', 10, 2), ('B', 5, 1)]);
  });

  test('bug 4: expired stock is noticed in every accepted date form', () {
    final now = DateTime(2026, 12, 21);
    for (final typed in ['2004-11', '2026-11', '11/26', '11/2026', '20/12/2026', '2026-12-20']) {
      expect(expiryProblem(typed, now: now), 'Already expired', reason: typed);
    }
    for (final typed in ['2026-12', '12/26', '2026-12-21', '2028-10-31']) {
      expect(expiryProblem(typed, now: now), isNull, reason: typed);
    }
    expect(expiryProblem('2028-13', now: now), 'Enter expiry as YYYY-MM');
    expect(expiryProblem('soon', now: now), 'Enter expiry as YYYY-MM');
  });
}
