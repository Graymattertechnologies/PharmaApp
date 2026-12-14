import 'package:flutter/material.dart';

import '../app_config.dart';
import '../app_scope.dart';
import '../core/models/purchase_order.dart';
import '../core/services/mock_data_service.dart';
import '../modules/customer_order_notifications/data/special_orders_api.dart';
import '../l10n/catalog.dart';

/// Home "Needs attention": one card per thing the owner should act on today.
/// Low stock and expiry counts come from the parent (already loaded for the
/// stat tiles); the rest are fetched here so a slow source never blocks Home.
class NeedsAttentionSection extends StatefulWidget {
  const NeedsAttentionSection({
    super.key,
    required this.lowStock,
    required this.expiring,
  });

  final int lowStock;
  final int expiring;

  @override
  State<NeedsAttentionSection> createState() => _NeedsAttentionSectionState();
}

class _NeedsAttentionSectionState extends State<NeedsAttentionSection> {
  int? _refillsDue;
  int? _ordersReady;
  int? _posAwaiting;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope is only reachable once the widget is in the tree.
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    if (scope != null) {
      final api = scope.api;
      api
          .listDueRefills(AppConfig.storeId)
          .then((r) => _set(() => _refillsDue = r.length))
          .catchError((Object e) => debugPrint(tx('Refills due: $e')));
      SpecialOrdersApi.fromApiClient(api)
          .listOrders(AppConfig.storeId, status: 'ready')
          .then((o) => _set(() => _ordersReady = o.length))
          .catchError((Object e) => debugPrint(tx('Special orders: $e')));
    }
    final service = MockDataService();
    await service
        .syncPurchaseOrdersFromBackend()
        .catchError((Object e) => debugPrint(tx('Purchase orders: $e')));
    final awaiting = service.purchaseOrders
        .where(
          (po) =>
              po.status == POStatus.sent ||
              po.status == POStatus.partiallyReceived,
        )
        .length;
    _set(() => _posAwaiting = awaiting);
  }

  void _set(VoidCallback update) {
    if (mounted) setState(update);
  }

  Future<void> _open(String route) async {
    await Navigator.of(context).pushNamed(route);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cards = [
      _Attention(
        key: const Key('attention_low_stock'),
        icon: Icons.trending_down_rounded,
        label: tx('Low stock items'),
        count: widget.lowStock,
        color: const Color(0xFFDC2626),
        onTap: () => _open('/low-stock'),
      ),
      _Attention(
        key: const Key('attention_expiring'),
        icon: Icons.event_busy_rounded,
        label: tx('Expiring in 30 days'),
        count: widget.expiring,
        color: const Color(0xFFD97706),
        onTap: () => _open('/expiry'),
      ),
      _Attention(
        key: const Key('attention_refills'),
        icon: Icons.medication_liquid_outlined,
        label: tx('Refills due today'),
        count: _refillsDue,
        color: const Color(0xFF15803D),
        onTap: () => _open('/whatsapp-notifications'),
      ),
      _Attention(
        key: const Key('attention_orders_ready'),
        icon: Icons.shopping_basket_outlined,
        label: tx('Special orders ready'),
        count: _ordersReady,
        color: const Color(0xFF1D4ED8),
        onTap: () => _open('/customer-orders'),
      ),
      _Attention(
        key: const Key('attention_pos'),
        icon: Icons.local_shipping_outlined,
        label: tx('Orders awaiting delivery'),
        count: _posAwaiting,
        color: const Color(0xFF6D28D9),
        onTap: () => _open('/purchases'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tx('Needs attention'),
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Card(
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 56),
                cards[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Attention extends StatelessWidget {
  const _Attention({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;

  /// Null while still loading.
  final int? count;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final busy = count != null && count! > 0;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: busy ? 0.14 : 0.06),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 20,
                color: busy ? color : color.withValues(alpha: 0.45),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                tx(label),
                style: TextStyle(
                  fontWeight: busy ? FontWeight.w600 : FontWeight.w400,
                  color: busy ? null : Colors.black54,
                ),
              ),
            ),
            if (count == null)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Text(
                tx(busy ? '$count' : 'All clear'),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: busy ? 16 : 12,
                  color: busy ? color : Colors.black38,
                ),
              ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right, size: 18, color: Colors.black38),
          ],
        ),
      ),
    );
  }
}
