import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/ui/empty_state.dart';
import '../../../core/ui/search_field.dart';
import '../models/purchase_order.dart';
import '../providers/supplier_po_provider.dart';
import '../widgets/po_status_badge.dart';
import 'create_po_screen.dart';
import 'po_detail_screen.dart';
import '../../../l10n/catalog.dart';

enum POFilterTab { all, pending, draft, received, cancelled }

class POListScreen extends StatefulWidget {
  const POListScreen({super.key});

  @override
  State<POListScreen> createState() => _POListScreenState();
}

class _POListScreenState extends State<POListScreen> {
  final SupplierPOProvider _provider = SupplierPOProvider();
  final TextEditingController _searchCtrl = TextEditingController();
  POFilterTab _currentTab = POFilterTab.all;

  @override
  void initState() {
    super.initState();
    _provider.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _provider.loadPurchaseOrders();
      }
    });
  }

  @override
  void dispose() {
    _provider.removeListener(_onStateChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  List<PurchaseOrder> _filteredOrders() {
    var list = _provider.purchaseOrders;
    switch (_currentTab) {
      case POFilterTab.all:
        break;
      case POFilterTab.pending:
        list = list.where((po) => po.status == POStatus.sent || po.status == POStatus.partiallyReceived).toList();
        break;
      case POFilterTab.draft:
        list = list.where((po) => po.status == POStatus.draft).toList();
        break;
      case POFilterTab.received:
        list = list.where((po) => po.status == POStatus.received).toList();
        break;
      case POFilterTab.cancelled:
        list = list.where((po) => po.status == POStatus.cancelled).toList();
        break;
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final orders = _filteredOrders();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: Column(
        children: [
          // Search & Filter Header
          Container(
            color: AppColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                SearchField(
                  hintText: tx('Search by PO number or supplier...'),
                  onChanged: (val) => _provider.setSearchQuery(val),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildFilterChip('All', POFilterTab.all),
                      _buildFilterChip('Pending', POFilterTab.pending),
                      _buildFilterChip('Draft', POFilterTab.draft),
                      _buildFilterChip('Received', POFilterTab.received),
                      _buildFilterChip('Cancelled', POFilterTab.cancelled),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Error banner if any
          if (_provider.hasError)
            Container(
              color: AppColors.crimson.withValues(alpha: 0.1),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, color: AppColors.crimson, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx(_provider.errorMessage ?? 'An error occurred'),
                      style: AppTypography.caption.copyWith(color: AppColors.crimson),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 16, color: AppColors.crimson),
                    onPressed: () => _provider.clearError(),
                  ),
                ],
              ),
            ),

          // Content area with Loading, Empty, or List state
          Expanded(
            child: _provider.isLoading && _provider.purchaseOrders.isEmpty
                ? const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep))
                : RefreshIndicator(
                    color: AppColors.matchaDeep,
                    onRefresh: () => _provider.loadPurchaseOrders(),
                    child: orders.isEmpty
                        ? EmptyState(
                            icon: Icons.shopping_bag_outlined,
                            title: tx('No purchase orders found'),
                            message: _searchCtrl.text.isNotEmpty
                                ? 'Try adjusting your search or filters.'
                                : 'Create your first purchase order to replenish stock.',
                            actionLabel: tx('New Purchase Order'),
                            onAction: () => _navigateToCreate(),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.all(16),
                            itemCount: orders.length,
                            itemBuilder: (context, index) {
                              final po = orders[index];
                              return _buildPOCard(po);
                            },
                          ),
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_shopping_cart_rounded),
        label: Text(tx('New PO')),
        onPressed: () => _navigateToCreate(),
      ),
    );
  }

  Widget _buildFilterChip(String label, POFilterTab tab) {
    final isSelected = _currentTab == tab;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        label: Text(tx(label)),
        selected: isSelected,
        selectedColor: AppColors.matchaDeep,
        backgroundColor: AppColors.canvas,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? Colors.white : AppColors.inkSoft,
        ),
        checkmarkColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: isSelected ? AppColors.matchaDeep : AppColors.outline,
          ),
        ),
        onSelected: (_) {
          setState(() => _currentTab = tab);
        },
      ),
    );
  }

  Widget _buildPOCard(PurchaseOrder po) {
    final dateStr = po.createdAt != null
        ? '${po.createdAt!.day.toString().padLeft(2, '0')}/${po.createdAt!.month.toString().padLeft(2, '0')}/${po.createdAt!.year}'
        : '';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.outline),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => PODetailScreen(poId: po.id)),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top row: PO Number & Status
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      tx(po.poNumber),
                      style: AppTypography.screenTitle.copyWith(fontSize: 16),
                    ),
                    POStatusBadge(status: po.status),
                  ],
                ),
                const SizedBox(height: 6),

                // Supplier & Date
                Row(
                  children: [
                    const Icon(Icons.storefront_rounded, size: 16, color: AppColors.matchaDeep),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tx(po.supplierName),
                        style: AppTypography.bodyStrong.copyWith(fontSize: 14),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (dateStr.isNotEmpty)
                      Text(
                        tx(dateStr),
                        style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                      ),
                  ],
                ),
                const SizedBox(height: 12),

                // Progress Bar (if active/received)
                if (po.totalOrderedUnits > 0) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        tx('Items: ${po.items.length} (${po.totalOrderedUnits} units)'),
                        style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                      ),
                      Text(
                        tx('Received: ${po.totalReceivedUnits}/${po.totalOrderedUnits}'),
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: po.isFulfilled ? AppColors.matchaDeep : AppColors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: po.progressPercentage,
                      backgroundColor: AppColors.outline,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        po.isFulfilled ? AppColors.matchaDeep : Colors.blue.shade600,
                      ),
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],

                // Bottom row: Estimated Total & Chevron
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Text(tx('Est. Total: '), style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                        Text(
                          '₹${po.estimatedTotalRupees.toStringAsFixed(2)}',
                          style: AppTypography.bodyStrong.copyWith(
                            color: AppColors.matchaDeep,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text(tx('Details'), style: TextStyle(fontSize: 12, color: AppColors.matchaDeep, fontWeight: FontWeight.w600)),
                        SizedBox(width: 4),
                        Icon(Icons.arrow_forward_ios_rounded, size: 12, color: AppColors.matchaDeep),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _navigateToCreate() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CreatePOScreen()),
    );
  }
}
