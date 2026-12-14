import 'package:flutter/material.dart';

import '../../../api/api_client.dart' as group3_api;
import '../../../api_session.dart';
import '../../../app_config.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/models/purchase_order.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/entity_card.dart';
import '../../../core/ui/status_chip.dart';
import '../../../core/ui/money_text.dart';
import '../../../core/ui/search_field.dart';
import '../../../core/ui/filter_chips_row.dart';
import '../../../core/ui/empty_state.dart';
import '../../../modules/customer_order_notifications/customer_order_scope.dart';
import '../../../modules/customer_order_notifications/data/special_order_models.dart';
import '../../../modules/customer_order_notifications/data/special_orders_api.dart';
import '../../../modules/customer_order_notifications/screens/special_order_detail_screen.dart';
import '../../../modules/customer_order_notifications/theme.dart';
import '../../../reminders/reminder_helpers.dart';
import 'create_po_screen.dart';
import 'po_detail_screen.dart';
import '../../../l10n/catalog.dart';

enum POFilter { all, pending, draft, received, cancelled }

enum POSort { dateDesc, dateAsc, amountDesc, amountAsc }

class _SpecialOrderEntry {
  final SpecialOrder order;
  final String storeId;
  final String customerName;

  const _SpecialOrderEntry({
    required this.order,
    required this.storeId,
    required this.customerName,
  });
}

/// S4: PURCHASE ORDER LIST SCREEN (Purchasing > Orders) - Section 10.4.3
class POListScreen extends StatefulWidget {
  const POListScreen({super.key});

  @override
  State<POListScreen> createState() => _POListScreenState();
}

class _POListScreenState extends State<POListScreen> {
  String _searchQuery = '';
  POFilter _currentFilter = POFilter.all;
  POSort _currentSort = POSort.dateDesc;
  List<_SpecialOrderEntry> _specialOrders = const [];

  @override
  void initState() {
    super.initState();
    _syncAllOrders();
  }

  group3_api.ApiClient _buildGroup3Api() {
    return group3_api.ApiClient(
      baseUrl: AppConfig.baseUrl,
      headers: {
        ...ApiSession.headers,
        'X-User-Id': AppConfig.userId,
        'X-Store-Id': AppConfig.storeId,
        'X-Store-Role': AppConfig.storeRole,
        'X-Store-Name': AppConfig.storeName,
      },
    );
  }

  Future<void> _syncAllOrders() async {
    await Future.wait([
      MockDataService().syncPurchaseOrdersFromBackend(),
      _loadSpecialOrdersFromBackend(),
    ]);
  }

  Future<void> _loadSpecialOrdersFromBackend() async {
    try {
      final ownerStore = (ApiSession.user['ownerStoreId'] ??
              ApiSession.user['storeId'] ??
              '')
          .toString()
          .trim();
      final stores = <String>{
        if (AppConfig.storeId.trim().isNotEmpty) AppConfig.storeId.trim(),
        's1',
        if (ownerStore.isNotEmpty) ownerStore,
      }.toList(growable: false);

      final api = _buildGroup3Api();
      final soApi = SpecialOrdersApi.fromApiClient(api);

      final customerNames = <String, String>{};
      await Future.wait(
        stores.map((sid) async {
          try {
            final res = await api.listCustomers(sid, filter: 'all');
            for (final c in res.items) {
              customerNames[c.id] = c.name;
            }
          } catch (_) {}
        }),
      );

      final seenIds = <String>{};
      final entries = <_SpecialOrderEntry>[];
      final lists = await Future.wait(
        stores.map(
          (sid) => soApi
              .listOrders(sid)
              .then((list) => MapEntry(sid, list))
              .catchError((_) => MapEntry(sid, const <SpecialOrder>[])),
        ),
      );
      for (final pair in lists) {
        for (final o in pair.value) {
          if (seenIds.add(o.id)) {
            entries.add(
              _SpecialOrderEntry(
                order: o,
                storeId: pair.key,
                customerName: customerNames[o.customerId] ?? 'Customer',
              ),
            );
          }
        }
      }
      entries.sort((a, b) => b.order.createdAt.compareTo(a.order.createdAt));
      if (mounted) {
        setState(() {
          _specialOrders = entries;
        });
      }
    } catch (_) {}
  }

  void _clearFilters() {
    setState(() {
      _searchQuery = '';
      _currentFilter = POFilter.all;
      _currentSort = POSort.dateDesc;
    });
  }

  bool _matchesSpecialOrderFilter(SpecialOrder o) {
    switch (_currentFilter) {
      case POFilter.all:
        return true;
      case POFilter.pending:
        return o.status == 'ordered' ||
            o.status == 'eta_shared' ||
            o.status == 'ready';
      case POFilter.draft:
        return false;
      case POFilter.received:
        return o.status == 'collected';
      case POFilter.cancelled:
        return o.status == 'cancelled';
    }
  }

  StatusType _mapSpecialOrderStatus(String status) {
    switch (status) {
      case 'collected':
        return StatusType.received;
      case 'cancelled':
        return StatusType.cancelled;
      case 'ready':
        return StatusType.active;
      default:
        return StatusType.pending;
    }
  }

  String _formatSpecialOrderStatus(String status) {
    switch (status) {
      case 'eta_shared':
        return 'ETA Shared';
      case 'ready':
        return 'Ready';
      case 'collected':
        return 'Collected';
      case 'cancelled':
        return 'Cancelled';
      case 'ordered':
      default:
        return 'Ordered';
    }
  }

  Future<void> _openSpecialOrder(_SpecialOrderEntry entry) async {
    final api = _buildGroup3Api();
    final soApi = SpecialOrdersApi.fromApiClient(api);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CustomerOrderScope(
          orders: soApi,
          storeId: entry.storeId,
          openWhatsApp: openUdhaarWhatsAppReminder,
          child: OrderThemed(
            child: SpecialOrderDetailScreen(orderId: entry.order.id),
          ),
        ),
      ),
    );
    if (mounted) {
      _syncAllOrders();
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final service = MockDataService();
    final newPoButtonLabel =
        strings.newPurchaseOrder.replaceFirst(RegExp(r'^\+\s*'), '');

    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final pos = service.purchaseOrders.where((po) {
          // Status filter
          if (_currentFilter == POFilter.pending &&
              !(po.status == POStatus.sent ||
                  po.status == POStatus.partiallyReceived)) {
            return false;
          }
          if (_currentFilter == POFilter.draft && po.status != POStatus.draft) {
            return false;
          }
          if (_currentFilter == POFilter.received &&
              po.status != POStatus.received) {
            return false;
          }
          if (_currentFilter == POFilter.cancelled &&
              po.status != POStatus.cancelled) {
            return false;
          }

          // Search query
          if (_searchQuery.isEmpty) return true;
          final q = _searchQuery.toLowerCase();
          return po.purchaseOrderNumber.toLowerCase().contains(q) ||
              po.supplierName.toLowerCase().contains(q);
        }).toList();

        // Apply sorting
        pos.sort((a, b) {
          switch (_currentSort) {
            case POSort.dateDesc:
              return b.orderDate.compareTo(a.orderDate);
            case POSort.dateAsc:
              return a.orderDate.compareTo(b.orderDate);
            case POSort.amountDesc:
              return b.totalAmount.compareTo(a.totalAmount);
            case POSort.amountAsc:
              return a.totalAmount.compareTo(b.totalAmount);
          }
        });

        final filteredSpecial = _specialOrders.where((entry) {
          if (!_matchesSpecialOrderFilter(entry.order)) return false;
          if (_searchQuery.isEmpty) return true;
          final q = _searchQuery.toLowerCase();
          final poRef = (entry.order.poRef ?? '').toLowerCase();
          final cname = entry.customerName.toLowerCase();
          final meds = entry.order.items
              .map((i) => i.medicineName.toLowerCase())
              .join(' ');
          return poRef.contains(q) || cname.contains(q) || meds.contains(q);
        }).toList();

        final totalVisibleOrders = pos.length + filteredSpecial.length;

        return Scaffold(
          backgroundColor: AppColors.canvas,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 600;

              return RefreshIndicator(
                onRefresh: _syncAllOrders,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14.0,
                    vertical: 12.0,
                  ),
                  children: [
                    SearchField(
                      hintText: tx('Search by PO number, supplier, or customer…'),
                      onChanged: (q) => setState(() => _searchQuery = q),
                    ),
                    const SizedBox(height: 10),
                    if (isNarrow) ...[
                      FilterChipsRow<POFilter>(
                        items: POFilter.values,
                        selectedItem: _currentFilter,
                        labelBuilder: (f) {
                          switch (f) {
                            case POFilter.all:
                              return strings.all;
                            case POFilter.pending:
                              return 'Pending';
                            case POFilter.draft:
                              return strings.statusDraft;
                            case POFilter.received:
                              return strings.statusReceived;
                            case POFilter.cancelled:
                              return strings.statusCancelled;
                          }
                        },
                        onSelected: (filter) =>
                            setState(() => _currentFilter = filter),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.matchaDeep,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            minimumSize: const Size(0, 40),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          icon: const Icon(Icons.add, size: 18),
                          label: Text(
                            tx(newPoButtonLabel),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const CreatePOScreen(),
                              ),
                            );
                            if (mounted) _syncAllOrders();
                          },
                        ),
                      ),
                    ] else ...[
                      Row(
                        children: [
                          Expanded(
                            child: FilterChipsRow<POFilter>(
                              items: POFilter.values,
                              selectedItem: _currentFilter,
                              labelBuilder: (f) {
                                switch (f) {
                                  case POFilter.all:
                                    return strings.all;
                                  case POFilter.pending:
                                    return 'Pending';
                                  case POFilter.draft:
                                    return strings.statusDraft;
                                  case POFilter.received:
                                    return strings.statusReceived;
                                  case POFilter.cancelled:
                                    return strings.statusCancelled;
                                }
                              },
                              onSelected: (filter) =>
                                  setState(() => _currentFilter = filter),
                            ),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.matchaDeep,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              minimumSize: const Size(0, 40),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(Icons.add, size: 18),
                            label: Text(
                              tx(newPoButtonLabel),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            onPressed: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const CreatePOScreen(),
                                ),
                              );
                              if (mounted) _syncAllOrders();
                            },
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        PopupMenuButton<POSort>(
                          initialValue: _currentSort,
                          onSelected: (sort) =>
                              setState(() => _currentSort = sort),
                          color: AppColors.surface,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: AppColors.outline,
                                width: 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.sort_rounded,
                                  size: 16,
                                  color: AppColors.matchaDeep,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  tx(_getSortLabel(_currentSort)),
                                  style: AppTypography.caption.copyWith(
                                    color: AppColors.ink,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const Icon(
                                  Icons.arrow_drop_down,
                                  size: 16,
                                  color: AppColors.inkSoft,
                                ),
                              ],
                            ),
                          ),
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: POSort.dateDesc,
                              child: Text(tx('Date: Newest first')),
                            ),
                            PopupMenuItem(
                              value: POSort.dateAsc,
                              child: Text(tx('Date: Oldest first')),
                            ),
                            PopupMenuItem(
                              value: POSort.amountDesc,
                              child: Text(tx('Amount: High to Low')),
                            ),
                            PopupMenuItem(
                              value: POSort.amountAsc,
                              child: Text(tx('Amount: Low to High')),
                            ),
                          ],
                        ),
                        if (_currentFilter != POFilter.all ||
                            _searchQuery.isNotEmpty)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(
                              Icons.filter_alt_off_outlined,
                              size: 14,
                              color: AppColors.inkSoft,
                            ),
                            label: Text(
                              tx(strings.clearFilters),
                              style: AppTypography.caption.copyWith(
                                color: AppColors.matchaDeep,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onPressed: _clearFilters,
                          )
                        else
                          Text(
                            tx('$totalVisibleOrders orders'),
                            style: AppTypography.caption.copyWith(
                              color: AppColors.inkSoft,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (pos.isEmpty && filteredSpecial.isEmpty)
                      EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: (_searchQuery.isNotEmpty ||
                                _currentFilter != POFilter.all)
                            ? 'No matching orders found'
                            : 'No purchase orders found',
                        subtitle: (_searchQuery.isNotEmpty ||
                                _currentFilter != POFilter.all)
                            ? 'Try adjusting your search query or status filter.'
                            : null,
                        actionLabel: (_searchQuery.isNotEmpty ||
                                _currentFilter != POFilter.all)
                            ? strings.clearFilters
                            : strings.newPurchaseOrder,
                        onAction: () {
                          if (_searchQuery.isNotEmpty ||
                              _currentFilter != POFilter.all) {
                            _clearFilters();
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const CreatePOScreen(),
                              ),
                            );
                          }
                        },
                      )
                    else ...[
                      for (final po in pos) ...[
                        Builder(
                          builder: (context) {
                            final isPending = po.status == POStatus.sent ||
                                po.status == POStatus.partiallyReceived;
                            return EntityCard(
                              title: po.purchaseOrderNumber,
                              leadingIcon: Icons.receipt_outlined,
                              leftAccentColor: isPending ? AppColors.chai : null,
                              subtitle1: po.supplierName,
                              subtitle2: isPending
                                  ? tx('Awaiting delivery • Outstanding: ${po.totalRemainingQuantity} units')
                                  : tx('${po.orderDate.day}/${po.orderDate.month}/${po.orderDate.year} • ${po.items.length} lines'),
                              trailing: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 130),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    MoneyText(amountInRupees: po.totalAmount),
                                    const SizedBox(height: 4),
                                    StatusChip(status: _mapPOStatus(po.status)),
                                  ],
                                ),
                              ),
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => PODetailScreen(poId: po.id),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (filteredSpecial.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 6),
                          child: Text(
                            tx('Customer Special Orders (${filteredSpecial.length})'),
                            style: AppTypography.bodyStrong.copyWith(
                              fontSize: 13,
                            ),
                          ),
                        ),
                        for (final entry in filteredSpecial) ...[
                          Builder(
                            builder: (context) {
                              final so = entry.order;
                              final medSummary = so.items
                                  .map(
                                    (i) =>
                                        '${i.medicineName} × ${i.quantity} ${i.unit}',
                                  )
                                  .join(', ');
                              final poRefStr =
                                  (so.poRef != null && so.poRef!.trim().isNotEmpty)
                                      ? 'PO #${so.poRef!.trim()}'
                                      : 'Special Order';
                              final dateStr = so.createdAt.split('T').first;
                              return EntityCard(
                                title: '$poRefStr • ${entry.customerName}',
                                leadingIcon: Icons.local_pharmacy_outlined,
                                leftAccentColor: AppColors.matchaDeep,
                                subtitle1: medSummary.isNotEmpty
                                    ? medSummary
                                    : 'Customer medicine order',
                                subtitle2: dateStr.isNotEmpty
                                    ? tx('Ordered $dateStr')
                                    : 'Tap to view & notify on WhatsApp',
                                trailing: StatusChip(
                                  status: _mapSpecialOrderStatus(so.status),
                                  customLabel: _formatSpecialOrderStatus(
                                    so.status,
                                  ),
                                ),
                                onTap: () => _openSpecialOrder(entry),
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  String _getSortLabel(POSort sort) {
    switch (sort) {
      case POSort.dateDesc:
        return 'Date: Newest';
      case POSort.dateAsc:
        return 'Date: Oldest';
      case POSort.amountDesc:
        return 'Amount: High → Low';
      case POSort.amountAsc:
        return 'Amount: Low → High';
    }
  }

  StatusType _mapPOStatus(POStatus status) {
    switch (status) {
      case POStatus.draft:
        return StatusType.draft;
      case POStatus.sent:
        return StatusType.sent;
      case POStatus.partiallyReceived:
        return StatusType.partiallyReceived;
      case POStatus.received:
        return StatusType.received;
      case POStatus.cancelled:
        return StatusType.cancelled;
    }
  }
}
