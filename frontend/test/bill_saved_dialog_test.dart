import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/l10n/strings.dart';
import 'package:pharmacy_app/widgets/bill_saved_dialog.dart';

void main() {
  tearDown(() => AppLanguage.current = 'en');

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    String status = 'PAID',
    double due = 0,
    String? upi,
    VoidCallback? onView,
    VoidCallback? onPdf,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => BillSavedDialog(
                bill: {
                  'invoiceNumber': 'INV-20261221-C5BF9C',
                  'total': 117,
                  'dueAmount': due,
                  'paymentStatus': status,
                  'paymentMethod': upi == null ? 'CASH' : 'ONLINE',
                },
                upiUri: upi,
                upiId: 'shop@upi',
                onViewBill: onView ?? () {},
                onInvoicePdf: onPdf ?? () {},
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('paid bill: amount, status and three working buttons', (
    tester,
  ) async {
    var viewed = 0, pdf = 0;
    await open(tester, onView: () => viewed++, onPdf: () => pdf++);
    expect(find.text('Bill saved'), findsOneWidget);
    expect(find.text('₹117.00'), findsOneWidget);
    expect(find.text('Paid · Cash'), findsOneWidget);
    expect(find.textContaining('To collect'), findsNothing);

    final view = tester.getRect(find.byKey(const Key('new_bill_view')));
    final invoice = tester.getRect(find.byKey(const Key('new_bill_pdf')));
    expect(view.size, invoice.size);
    expect(view.top, invoice.top);

    await tester.tap(find.byKey(const Key('new_bill_view')));
    await tester.tap(find.byKey(const Key('new_bill_pdf')));
    expect((viewed, pdf), (1, 1));
    await tester.tap(find.byKey(const Key('new_bill_done')));
    await tester.pumpAndSettle();
    expect(find.text('Bill saved'), findsNothing);
  });

  testWidgets('udhaar bill shows what is left to collect', (tester) async {
    await open(tester, status: 'CREDIT', due: 117);
    expect(find.text('Udhaar'), findsOneWidget);
    expect(find.text('To collect: ₹117.00'), findsOneWidget);
  });

  for (final lang in ['en', 'te', 'hi', 'kn', 'ml', 'ta']) {
    testWidgets('fits a small phone with the QR code in $lang', (tester) async {
      AppLanguage.current = lang;
      await open(
        tester,
        size: const Size(320, 480),
        status: 'PARTIAL',
        due: 60,
        upi: 'upi://pay?pa=shop@upi&am=60',
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('new_bill_done')).hitTestable(), findsOneWidget);
    });
  }
}
