import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/api/models.dart';

import '../customer_order_scope.dart';
import '../data/special_order_models.dart';
import '../widgets/order_widgets.dart';
import 'create_special_order_screen.dart';
import 'special_order_detail_screen.dart';

/// List of customer special orders with a status filter and a "New order" button.
class SpecialOrdersListScreen extends StatefulWidget {
  const SpecialOrdersListScreen({super.key});

  @override
  State<SpecialOrdersListScreen> createState() => _SpecialOrdersListScreenState();
}

class _SpecialOrdersListScreenState extends State<SpecialOrdersListScreen> {
  String? _status; // null = all
  bool _loading = true;
  String? _error;
  List<SpecialOrder> _orders = const [];
  Map<String, CustomerListItem> _customers = const {};
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final scope = context.orderScope;
    final appApi = context.appApi;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final orders = await scope.orders.listOrders(scope.storeId, status: _status);
      Map<String, CustomerListItem> customers = _customers;
      try {
        final result = await appApi.listCustomers(scope.storeId);
        customers = {for (final c in result.items) c.id: c};
      } catch (_) {
        // Names are a convenience; the list still works without them.
      }
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _customers = customers;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _openCreate() async {
    final created = await pushOrderScreen<SpecialOrder>(context, const CreateSpecialOrderScreen());
    if (created != null && mounted) {
      await _load();
      if (!mounted) return;
      await pushOrderScreen<void>(context, SpecialOrderDetailScreen(orderId: created.id));
      if (mounted) await _load();
    }
  }

  Future<void> _openDetail(SpecialOrder order) async {
    await pushOrderScreen<void>(context, SpecialOrderDetailScreen(orderId: order.id));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    return Scaffold(
      appBar: AppBar(title: Text(tx(s.moduleTitle))),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('special_orders_new_button'),
        onPressed: _openCreate,
        icon: const Icon(Icons.add_rounded),
        label: Text(tx(s.newOrder)),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            _filters(context),
            const SizedBox(height: 16),
            ..._body(context),
          ],
        ),
      ),
    );
  }

  Widget _filters(BuildContext context) {
    final s = context.orderStrings;
    final options = <String?>[null, ...orderStatuses];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final status in options) ...[
            ChoiceChip(
              label: Text(tx(status == null ? s.all : s.orderStatusLabel(status))),
              selected: _status == status,
              onSelected: (_) {
                setState(() => _status = status);
                _load();
              },
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    final s = context.orderStrings;
    if (_loading) {
      return const [SkeletonCard(), SizedBox(height: 12), SkeletonCard(), SizedBox(height: 12), SkeletonCard()];
    }
    if (_error != null) {
      return [
        StateMessage(
          icon: Icons.cloud_off_rounded,
          title: s.loadError,
          body: _error!,
          actionLabel: s.retry,
          onAction: _load,
        ),
      ];
    }
    if (_orders.isEmpty) {
      return [
        StateMessage(
          icon: Icons.local_shipping_outlined,
          title: _status == null ? s.noOrdersTitle : s.noOrdersForFilter,
          body: _status == null ? s.noOrdersBody : '',
        ),
      ];
    }
    return [
      for (final order in _orders) ...[
        _OrderCard(order: order, customer: _customers[order.customerId], onTap: () => _openDetail(order)),
        const SizedBox(height: 12),
      ],
    ];
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.customer, required this.onTap});

  final SpecialOrder order;
  final CustomerListItem? customer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final names = order.items.map((item) => item.medicineName).join(', ');
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('special_order_card_${order.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx(customer?.name ?? order.customerId),
                      style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  StatusPill(label: s.orderStatusLabel(order.status), tone: StatusPill.forOrder(order.status)),
                ],
              ),
              const SizedBox(height: 6),
              Text(tx(names), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
              const SizedBox(height: 6),
              Text(
                tx([
                  s.itemCount(order.items.length),
                  if (order.poRef != null) s.poLabel(order.poRef!),
                  if (order.lastMessageKind != null) s.kindLabel(order.lastMessageKind!),
                ].join(' · ')),
                style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
