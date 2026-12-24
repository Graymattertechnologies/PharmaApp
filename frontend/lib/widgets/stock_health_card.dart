import 'package:flutter/material.dart';
import '../l10n/catalog.dart';

/// Health groups, worst first. Each medicine counts in only its worst group.
enum StockHealth { expired, outOfStock, low, expiringSoon, healthy }

extension StockHealthInfo on StockHealth {
  String get label => switch (this) {
        StockHealth.expired => 'Expired',
        StockHealth.outOfStock => 'Out of stock',
        StockHealth.low => 'Low stock',
        StockHealth.expiringSoon => 'Expiring in 30 days',
        StockHealth.healthy => 'Healthy',
      };

  String get hint => switch (this) {
        StockHealth.expired => 'Remove from the shelf and return to the supplier',
        StockHealth.outOfStock => 'Nothing left to sell - reorder now',
        StockHealth.low => 'At or below the reorder level',
        StockHealth.expiringSoon => 'Sell first or return before expiry',
        StockHealth.healthy => 'Enough stock and not expiring soon',
      };

  Color get color => switch (this) {
        StockHealth.expired => const Color(0xFF7F1D1D),
        StockHealth.outOfStock => const Color(0xFFDC2626),
        StockHealth.low => const Color(0xFFEA580C),
        StockHealth.expiringSoon => const Color(0xFFD97706),
        StockHealth.healthy => const Color(0xFF059669),
      };

  IconData get icon => switch (this) {
        StockHealth.expired => Icons.event_busy_rounded,
        StockHealth.outOfStock => Icons.remove_shopping_cart_outlined,
        StockHealth.low => Icons.trending_down_rounded,
        StockHealth.expiringSoon => Icons.schedule_rounded,
        StockHealth.healthy => Icons.check_circle_outline_rounded,
      };
}

/// One stock line from `/api/inventory/items`, reduced to what the card needs.
class StockHealthItem {
  StockHealthItem({
    this.productId,
    required this.name,
    required this.batch,
    required this.quantity,
    required this.reorderLevel,
    required this.expiry,
    required this.price,
  });

  factory StockHealthItem.fromJson(Map<String, dynamic> json) {
    num? n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');
    return StockHealthItem(
      productId: json['productId']?.toString(),
      name: (json['medicineName'] ?? json['name'] ?? 'Medicine').toString(),
      batch: json['batchNumber']?.toString(),
      quantity: n(json['quantity'])?.toInt() ?? 0,
      reorderLevel: n(json['reorderLevel'])?.toInt() ?? 0,
      expiry: DateTime.tryParse(json['expiryDate']?.toString() ?? ''),
      // Stock value uses the batch's own MRP, the same rule as Reports and
      // Stock & batches (the medicine's selling price can be per pack).
      price: n(json['mrp'])?.toDouble() ?? 0,
    );
  }

  /// The medicine this batch belongs to (several batches share one).
  final String? productId;
  final String name;
  final String? batch;
  final int quantity;
  final int reorderLevel;
  final DateTime? expiry;
  final double price;

  double get value => quantity > 0 ? quantity * price : 0;

  /// Batches with stock that are expired or expire within 30 days: the same
  /// rule as the Expiry page (Expired + Critical). Judged on the date alone,
  /// so a batch that is also low on stock still counts here.
  static int expiringBatchCount(Iterable<StockHealthItem> items, DateTime now) {
    final cutoff = now.add(const Duration(days: 30));
    return items
        .where((i) => i.quantity > 0 && i.expiry != null && i.expiry!.isBefore(cutoff))
        .length;
  }

  /// Medicines (not batches) whose sellable, unexpired stock is at or below
  /// their reorder level: the same rule as the Low stock page.
  static int lowStockMedicineCount(Iterable<StockHealthItem> items, DateTime now) {
    final sellable = <String, int>{};
    final reorder = <String, int>{};
    for (final item in items) {
      final key = item.productId ?? item.name.toLowerCase();
      final fresh = item.expiry == null || !item.expiry!.isBefore(now);
      sellable[key] = (sellable[key] ?? 0) + (fresh && item.quantity > 0 ? item.quantity : 0);
      reorder[key] = item.reorderLevel > (reorder[key] ?? 0) ? item.reorderLevel : (reorder[key] ?? 0);
    }
    return sellable.keys.where((k) => sellable[k]! <= reorder[k]!).length;
  }

  /// An expired batch with nothing left (disposed of, or sold out before it
  /// expired) is finished: there is no stock to act on, so it is not shown.
  bool isFinishedAt(DateTime now) =>
      quantity <= 0 && expiry != null && expiry!.isBefore(now);

  StockHealth healthAt(DateTime now) {
    if (expiry != null && expiry!.isBefore(now)) return StockHealth.expired;
    if (quantity <= 0) return StockHealth.outOfStock;
    if (quantity <= reorderLevel) return StockHealth.low;
    if (expiry != null && expiry!.isBefore(now.add(const Duration(days: 30)))) {
      return StockHealth.expiringSoon;
    }
    return StockHealth.healthy;
  }
}

/// The card's groups, counted the same way as the stock pages:
/// * Expired and Expiring in 30 days: batches that still hold stock, as on
///   the Expiry page (Expired, and Critical: 0-30 days left).
/// * Out of stock and Low stock: medicines (not batches), by their sellable
///   (unexpired) stock across all batches against the reorder level, as on
///   the Low stock page. A medicine with an empty batch but stock in another
///   batch is not out of stock.
/// * Healthy: medicines in none of the groups above.
class StockHealthGroups {
  StockHealthGroups._(this.groups, this.medicineCount, this.needAttention);

  final Map<StockHealth, List<StockHealthItem>> groups;

  /// Medicines in stock (with at least one batch listed).
  final int medicineCount;

  /// Medicines in at least one of the groups other than Healthy.
  final int needAttention;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  factory StockHealthGroups.of(Iterable<StockHealthItem> items, DateTime now) {
    final today = _day(now);
    final soon = today.add(const Duration(days: 30));
    final groups = {for (final h in StockHealth.values) h: <StockHealthItem>[]};
    final byMedicine = <String, List<StockHealthItem>>{};
    for (final item in items) {
      byMedicine.putIfAbsent(item.productId ?? item.name.toLowerCase(), () => []).add(item);
      if (item.quantity <= 0 || item.expiry == null) continue;
      final day = _day(item.expiry!);
      if (day.isBefore(today)) {
        groups[StockHealth.expired]!.add(item);
      } else if (!day.isAfter(soon)) {
        groups[StockHealth.expiringSoon]!.add(item);
      }
    }
    var needAttention = 0;
    for (final batches in byMedicine.values) {
      // Sellable: not expiring today or earlier (same as the server).
      final sellable = [
        for (final b in batches)
          if (b.quantity > 0 && (b.expiry == null || _day(b.expiry!).isAfter(today))) b,
      ];
      final quantity = sellable.fold<int>(0, (sum, b) => sum + b.quantity);
      final reorder = batches.fold<int>(0, (m, b) => b.reorderLevel > m ? b.reorderLevel : m);
      final value = sellable.fold<double>(0, (sum, b) => sum + b.value);
      final medicine = StockHealthItem(
        productId: batches.first.productId,
        name: batches.first.name,
        batch: null,
        quantity: quantity,
        reorderLevel: reorder,
        expiry: null,
        price: quantity > 0 ? value / quantity : 0,
      );
      final dated = batches.any((b) =>
          b.quantity > 0 && b.expiry != null && !_day(b.expiry!).isAfter(soon));
      if (quantity <= 0) {
        groups[StockHealth.outOfStock]!.add(medicine);
      } else if (quantity <= reorder) {
        groups[StockHealth.low]!.add(medicine);
      } else if (!dated) {
        groups[StockHealth.healthy]!.add(medicine);
      }
      if (quantity <= reorder || dated) needAttention++;
    }
    return StockHealthGroups._(groups, byMedicine.length, needAttention);
  }
}

/// Owner home card: one coloured bar split by health group, tappable groups
/// that list their medicines, and how much stock value is at risk.
class StockHealthCard extends StatelessWidget {
  const StockHealthCard({
    super.key,
    required this.items,
    required this.onAddStock,
    this.now,
    this.embedded = false,
  });

  final List<StockHealthItem> items;
  final VoidCallback onAddStock;

  /// Drawn inside another card (Home's "Needs attention"): no card of its own.
  final bool embedded;

  /// Fixed "today" for tests; defaults to the current time.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final today = now ?? DateTime.now();
    final items = [
      for (final i in this.items)
        if (!i.isFinishedAt(today)) i,
    ];
    if (items.isEmpty) return _EmptyStock(onAddStock: onAddStock, embedded: embedded);

    final counted = StockHealthGroups.of(items, today);
    final groups = counted.groups;
    final totalValue = items.fold<double>(0, (sum, i) => sum + i.value);
    // Money tied up in stock that is expired or expires within 30 days, even
    // when that medicine is grouped as low or out of stock.
    final riskCutoff = today.add(const Duration(days: 30));
    final atRisk = items
        .where((i) => i.expiry != null && i.expiry!.isBefore(riskCutoff))
        .fold<double>(0, (sum, i) => sum + i.value);
    final needAttention = counted.needAttention;
    final medicines = counted.medicineCount;

    return _frame(
      const Key('stock_health_card'),
      embedded,
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(needAttention == 0
                  ? tx('All $medicines medicines are healthy')
                  : tx('$needAttention of $medicines medicines need attention')),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 14,
                child: Row(
                  children: [
                    for (final h in StockHealth.values)
                      if (groups[h]!.isNotEmpty)
                        Expanded(
                          flex: groups[h]!.length,
                          child: Container(color: h.color),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Money(label: tx('Stock value'), amount: totalValue),
                ),
                Expanded(
                  child: _Money(
                    label: tx('Value at risk (expiry)'),
                    amount: atRisk,
                    color: atRisk > 0 ? StockHealth.expired.color : null,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            for (final h in StockHealth.values)
              _GroupRow(
                health: h,
                items: groups[h]!,
                today: today,
              ),
          ],
        ),
      ),
    );
  }
}

String _rupees(double amount) {
  final whole = amount.round().toString();
  // Indian grouping: 12,34,567
  if (whole.length <= 3) return '₹$whole';
  final last3 = whole.substring(whole.length - 3);
  var rest = whole.substring(0, whole.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '₹${parts.join(',')},$last3';
}

class _Money extends StatelessWidget {
  const _Money({required this.label, required this.amount, this.color});

  final String label;
  final double amount;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tx(label), style: const TextStyle(fontSize: 12, color: Colors.black54)),
        Text(
          tx(_rupees(amount)),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.health,
    required this.items,
    required this.today,
  });

  final StockHealth health;
  final List<StockHealthItem> items;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final count = items.length;
    return InkWell(
      key: Key('stock_health_${health.name}'),
      borderRadius: BorderRadius.circular(8),
      onTap: count == 0 ? null : () => _showItems(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(health.icon, size: 20, color: health.color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                tx(health.label),
                style: TextStyle(
                  color: count == 0 ? Colors.black38 : null,
                  fontWeight: count == 0 ? FontWeight.w400 : FontWeight.w600,
                ),
              ),
            ),
            Text(
              '$count',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: count == 0 ? Colors.black38 : health.color,
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: count == 0 ? Colors.transparent : Colors.black45,
            ),
          ],
        ),
      ),
    );
  }

  void _showItems(BuildContext context) {
    final sorted = [...items]..sort((a, b) {
        final ea = a.expiry ?? DateTime(9999);
        final eb = b.expiry ?? DateTime(9999);
        final byExpiry = ea.compareTo(eb);
        return byExpiry != 0 ? byExpiry : a.quantity.compareTo(b.quantity);
      });
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Row(
              children: [
                Icon(health.icon, color: health.color),
                const SizedBox(width: 8),
                Text(
                  '${health.label} (${items.length})',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(tx(health.hint), style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 8),
            for (final item in sorted)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  tx(item.name),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  tx([
                    if (item.batch != null && item.batch!.isNotEmpty)
                      tx('Batch ${item.batch}'),
                    if (item.expiry != null) tx('Exp ${_date(item.expiry!)}'),
                    tx('Reorder at ${item.reorderLevel}'),
                  ].join(' · ')),
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      tx('Qty ${item.quantity}'),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: health.color,
                      ),
                    ),
                    if (item.value > 0)
                      Text(
                        tx(_rupees(item.value)),
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _date(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }
}

/// The card around the stock summary, or none when it sits inside another card.
Widget _frame(Key key, bool embedded, Widget child) => embedded
    ? KeyedSubtree(key: key, child: child)
    : Card(
        key: key,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: child,
      );

class _EmptyStock extends StatelessWidget {
  const _EmptyStock({required this.onAddStock, this.embedded = false});

  final VoidCallback onAddStock;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    return _frame(
      const Key('stock_health_empty'),
      embedded,
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
        child: Column(
          children: [
            const Icon(
              Icons.inventory_2_outlined,
              size: 40,
              color: Color(0xFF0B4F3A),
            ),
            const SizedBox(height: 12),
            Text(
              tx('No medicines in stock yet'),
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            const SizedBox(height: 4),
            const Text(
              'Add your medicines to see what is low, out of stock or '
              'expiring - and how much money is at risk.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('stock_health_add_stock'),
              onPressed: onAddStock,
              icon: const Icon(Icons.add_rounded),
              label: Text(tx('Add stock')),
            ),
          ],
        ),
      ),
    );
  }
}
