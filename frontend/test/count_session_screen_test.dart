import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pharmacy_app/core/api_client.dart';
import 'package:pharmacy_app/data/reconciliation_repository.dart';
import 'package:pharmacy_app/models/reconciliation.dart';
import 'package:pharmacy_app/screens/count_session_screen.dart';
import 'package:pharmacy_app/screens/reconciliation_screen.dart';

/// Acts like the server: remembers saved counts and works out the totals.
class _FakeRepo extends ReconciliationRepository {
  _FakeRepo() : super(ApiClient());

  final Map<String, double?> saved = {};
  final systemQty = {'b1': 15.0, 'b2': 22.0};
  int submits = 0;
  int approves = 0;

  Reconciliation get _recon {
    final counted = saved.entries.where((e) => e.value != null).toList();
    return Reconciliation(
      id: 's1',
      status: ReconStatus.inProgress,
      scope: 'ALL',
      createdBy: 'user_owner',
      createdAt: DateTime(2026, 12, 16, 15, 51),
      linesTotal: systemQty.length,
      linesCounted: counted.length,
      linesWithVariance: counted.where((e) => e.value != systemQty[e.key]).length,
    );
  }

  @override
  Future<ReconPage> list({int page = 1, int pageSize = 20}) async => ReconPage(
        items: [
          for (final status in [
            ReconStatus.approved,
            ReconStatus.cancelled,
            ReconStatus.approved,
          ])
            Reconciliation(
              id: status.name,
              status: status,
              scope: 'ALL',
              createdBy: 'user_owner',
              createdAt: DateTime(2026, 12, 18, 11, 5),
              linesTotal: 83,
              linesCounted: 1,
              linesWithVariance: 1,
              note: 'Monthly count of the front shelf and the fridge',
            ),
        ],
        total: 3,
      );

  @override
  Future<ReconDetail> detail(String id,
      {String view = 'all', String query = '', int page = 1, int pageSize = 50}) async {
    return ReconDetail(
      recon: _recon,
      lines: [
        for (final e in systemQty.entries)
          ReconLine(
            batchId: e.key,
            productName: 'Glycomet GP 2mg',
            batchNumber: 'GL${e.key}',
            expiryDate: DateTime(2027, 2),
            baseUnit: 'tablet',
            systemBase: e.value,
            countedBase: saved[e.key],
          ),
      ],
      total: systemQty.length,
    );
  }

  @override
  Future<void> saveCounts(String id, Map<String, double?> counts) async => saved.addAll(counts);

  @override
  Future<Reconciliation> submit(String id) async {
    submits++;
    return _recon;
  }

  @override
  Future<Reconciliation> approve(String id) async {
    approves++;
    return _recon;
  }
}

Future<_FakeRepo> _open(WidgetTester tester) async {
  final repo = _FakeRepo();
  await tester.pumpWidget(
    Provider<ReconciliationRepository>.value(
      value: repo,
      child: const MaterialApp(home: CountSessionScreen(sessionId: 's1')),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('Update stock works after the count was auto-saved', (tester) async {
    final repo = await _open(tester);
    expect(find.text('0 of 2 counted · 0 with differences'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), '11');
    // Wait past the auto-save delay, so nothing is left unsaved.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(repo.saved['b1'], 11);
    expect(find.text('1 of 2 counted · 1 with differences'), findsOneWidget);

    await tester.tap(find.byKey(const Key('count_primary_action')));
    await tester.pumpAndSettle();

    expect(find.text('Enter at least one counted quantity first.'), findsNothing);
    expect(find.text('Update stock to your count?'), findsOneWidget);
    expect(find.textContaining('1 of the 1 counted batches'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Update stock').last);
    await tester.pumpAndSettle();
    expect(repo.submits, 1);
    expect(repo.approves, 1);
  });

  testWidgets('Update stock still asks for a count when none was entered', (tester) async {
    final repo = await _open(tester);
    await tester.tap(find.byKey(const Key('count_primary_action')));
    await tester.pumpAndSettle();
    expect(find.text('Enter at least one counted quantity first.'), findsOneWidget);
    expect(find.text('Update stock to your count?'), findsNothing);
    expect(repo.submits, 0);
  });

  testWidgets('list, start popup and count fit a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Provider<ReconciliationRepository>.value(
        value: _FakeRepo(),
        child: const MaterialApp(home: ReconciliationScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ReconStatusBadge), findsAtLeastNWidgets(2));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Start new stock count'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final cancel = tester.getRect(find.widgetWithText(OutlinedButton, 'Cancel'));
    final start = tester.getRect(find.widgetWithText(FilledButton, 'Start'));
    expect(cancel.size, start.size);
    expect(cancel.top, start.top);

    await _open(tester);
    expect(tester.takeException(), isNull);
  });
}
