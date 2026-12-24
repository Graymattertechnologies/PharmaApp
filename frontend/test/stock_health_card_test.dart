import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/widgets/stock_health_card.dart';

final _today = DateTime(2026, 12, 2);

StockHealthItem _item(
  String name, {
  int qty = 50,
  int reorder = 10,
  DateTime? expiry,
  double price = 10,
  String batch = 'B1',
}) =>
    StockHealthItem(
      productId: name,
      name: name,
      batch: batch,
      quantity: qty,
      reorderLevel: reorder,
      expiry: expiry ?? DateTime(2027, 12, 1),
      price: price,
    );

Future<void> _pump(WidgetTester tester, List<StockHealthItem> items,
    {VoidCallback? onAddStock}) {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: StockHealthCard(
            items: items,
            onAddStock: onAddStock ?? () {},
            now: _today,
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('each medicine lands in its worst group', () {
    expect(_item('a', expiry: DateTime(2026, 11, 1), qty: 0).healthAt(_today),
        StockHealth.expired);
    expect(_item('b', qty: 0).healthAt(_today), StockHealth.outOfStock);
    expect(_item('c', qty: 10).healthAt(_today), StockHealth.low);
    expect(_item('d', expiry: DateTime(2026, 12, 20)).healthAt(_today),
        StockHealth.expiringSoon);
    expect(_item('e').healthAt(_today), StockHealth.healthy);
  });

  test('reads the inventory API fields', () {
    final item = StockHealthItem.fromJson({
      'medicineName': 'Dolo 650',
      'batchNumber': 'DL-9',
      'quantity': 3,
      'reorderLevel': '5',
      'expiryDate': '2027-03-01T00:00:00Z',
      'mrp': 32.5,
      'sellingPrice': 450,
    });
    expect(item.name, 'Dolo 650');
    expect(item.reorderLevel, 5);
    expect(item.value, 97.5);
    expect(item.healthAt(_today), StockHealth.low);
  });

  testWidgets('shows counts, stock value and value at risk', (tester) async {
    await _pump(tester, [
      _item('Expired syrup', expiry: DateTime(2026, 11, 1), qty: 4, price: 50),
      _item('Telma 40', qty: 0),
      _item('Dolo 650', qty: 5),
      _item('Azee 500', expiry: DateTime(2026, 12, 20), qty: 10, price: 100),
      _item('Pan 40', qty: 100, price: 2),
    ]);
    expect(find.text('4 of 5 medicines need attention'), findsOneWidget);
    // 4*50 + 0 + 5*10 + 10*100 + 100*2 = 1,450; at risk = 200 + 1,000.
    expect(find.text('₹1,450'), findsOneWidget);
    expect(find.text('₹1,200'), findsOneWidget);
    expect(find.text('Out of stock'), findsOneWidget);
  });

  testWidgets('tapping a group lists its medicines', (tester) async {
    await _pump(tester, [
      _item('Telma 40', qty: 0),
      _item('Pan 40'),
    ]);
    await tester.tap(find.byKey(const Key('stock_health_outOfStock')));
    await tester.pumpAndSettle();
    expect(find.text('Out of stock (1)'), findsOneWidget);
    expect(find.text('Telma 40'), findsOneWidget);
    expect(find.text('Pan 40'), findsNothing);
  });

  testWidgets('a disposed expired batch is no longer shown', (tester) async {
    await _pump(tester, [
      // Disposed: expired and nothing left.
      _item('ORS Powder', expiry: DateTime(2025, 2, 28), qty: 0),
      _item('Expired syrup', expiry: DateTime(2026, 11, 1), qty: 4),
      _item('Pan 40'),
    ]);
    expect(find.text('1 of 2 medicines need attention'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stock_health_expired')));
    await tester.pumpAndSettle();
    expect(find.text('Expired syrup'), findsOneWidget);
    expect(find.text('ORS Powder'), findsNothing);
  });

  testWidgets('counts match the Low stock and Expiry pages', (tester) async {
    await _pump(tester, [
      // Has stock in another batch: neither out of stock nor low.
      _item('Glycomet', qty: 0, batch: 'G1'),
      _item('Glycomet', qty: 40, batch: 'G2'),
      // Low across two batches (3 + 4 <= 10): one medicine, not two.
      _item('Dolo 650', qty: 3, batch: 'D1'),
      _item('Dolo 650', qty: 4, batch: 'D2'),
      // Low and expiring: counted in both, like the two pages.
      _item('Azee 500', qty: 5, expiry: DateTime(2026, 12, 20)),
      // Every batch empty: out of stock.
      _item('Telma 40', qty: 0),
      _item('Pan 40'),
    ]);
    String count(String key) =>
        (tester.widget<Text>(find.descendant(of: find.byKey(Key('stock_health_$key')), matching: find.byType(Text)).at(1))).data!;
    expect(count('outOfStock'), '1');
    expect(count('low'), '2');
    expect(count('expiringSoon'), '1');
    expect(count('expired'), '0');
    expect(count('healthy'), '2');
    expect(find.text('3 of 5 medicines need attention'), findsOneWidget);
  });

  testWidgets('empty stock offers Add stock', (tester) async {
    var tapped = false;
    await _pump(tester, const [], onAddStock: () => tapped = true);
    expect(find.text('No medicines in stock yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stock_health_add_stock')));
    expect(tapped, isTrue);
  });

  test('expiring count goes by date, even for a batch that is also low', () {
    final count = StockHealthItem.expiringBatchCount([
      _item('expired', expiry: DateTime(2026, 11, 20), qty: 10),
      _item('azithral', expiry: DateTime(2026, 12, 22), qty: 9, reorder: 10),
      _item('ors', expiry: DateTime(2026, 12, 28), qty: 60),
      _item('empty', expiry: DateTime(2026, 12, 10), qty: 0), // nothing left -> not shown on Expiry
      _item('fine', expiry: DateTime(2027, 6, 1)),
    ], _today);
    expect(count, 3);
  });

  test('low stock counts medicines by their unexpired stock', () {
    StockHealthItem line(String pid, int qty, int reorder, DateTime expiry) => StockHealthItem(
          productId: pid,
          name: pid,
          batch: 'B',
          quantity: qty,
          reorderLevel: reorder,
          expiry: expiry,
          price: 1,
        );
    final soon = DateTime(2027, 6, 1);
    final count = StockHealthItem.lowStockMedicineCount([
      line('syrup', 6, 5, DateTime(2026, 11, 1)), // only batch expired -> 0 sellable -> low
      line('telma', 0, 30, soon), // out of stock -> low
      line('pan', 100, 20, soon), // two batches, plenty in total -> fine
      line('pan', 5, 20, soon),
      line('dolo', 12, 50, soon), // below reorder -> low
    ], _today);
    expect(count, 3);
  });
}
