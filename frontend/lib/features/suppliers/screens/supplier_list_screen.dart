import 'package:flutter/material.dart';

import '../../../core/api/api_client.dart';
import '../../../core/theme/colors.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/entity_card.dart';
import '../../../core/ui/status_chip.dart';
import '../../../core/ui/search_field.dart';
import '../../../core/ui/filter_chips_row.dart';
import '../../../core/ui/empty_state.dart';
import '../../../core/ui/confirm_sheet.dart';
import '../../../utils/money.dart';
import '../../supplier_ledger/models/supplier_ledger_models.dart';
import '../../supplier_ledger/screens/central_supplier_ledger_screen.dart';
import '../../supplier_ledger/services/supplier_ledger_api.dart';
import 'supplier_form_screen.dart';
import 'supplier_detail_screen.dart';
import '../../../l10n/catalog.dart';

enum SupplierFilter { all, active, inactive }

/// S1: SUPPLIER LIST SCREEN (Purchasing > Suppliers) - Section 10.4.3
class SupplierListScreen extends StatefulWidget {
  const SupplierListScreen({super.key});

  @override
  State<SupplierListScreen> createState() => _SupplierListScreenState();
}

class _SupplierListScreenState extends State<SupplierListScreen> {
  String _searchQuery = '';
  SupplierFilter _currentFilter = SupplierFilter.all;

  /// Shop-wide supplier balances (what the shop owes each supplier).
  CentralSupplierLedgerModel? _ledger;

  @override
  void initState() {
    super.initState();
    MockDataService().syncSuppliersFromBackend();
    _loadLedger();
  }

  Future<void> _loadLedger() async {
    try {
      final ledger = await SupplierLedgerApi().fetchCentralLedger();
      if (mounted) setState(() => _ledger = ledger);
    } catch (_) {
      // The list still works without balances (offline, or no permission).
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      MockDataService().syncSuppliersFromBackend(),
      _loadLedger(),
    ]);
  }

  SupplierLedgerSummaryModel? _balanceOf(String supplierId) {
    for (final s in _ledger?.suppliers ?? const <SupplierLedgerSummaryModel>[]) {
      if (s.supplierId == supplierId) return s;
    }
    return null;
  }

  Future<void> _openLedger({String? supplierId, String? supplierName}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => supplierId == null
            ? const CentralSupplierLedgerScreen()
            : SupplierLedgerScreen(
                supplierId: supplierId,
                supplierName: supplierName ?? 'Supplier',
              ),
      ),
    );
    _loadLedger(); // payments made there change the balances shown here
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final service = MockDataService();

    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final suppliers = service.suppliers.where((s) {
          // Status filter
          if (_currentFilter == SupplierFilter.active && !s.isActive)
            return false;
          if (_currentFilter == SupplierFilter.inactive && s.isActive)
            return false;

          // Search query
          if (_searchQuery.isEmpty) return true;
          final q = _searchQuery.toLowerCase();
          return s.name.toLowerCase().contains(q) ||
              s.supplierCode.toLowerCase().contains(q) ||
              s.phone.contains(q) ||
              (s.contactPerson?.toLowerCase().contains(q) ?? false);
        }).toList();

        return Scaffold(
          backgroundColor: AppColors.canvas,
          body: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _LedgerSummaryCard(
                  ledger: _ledger,
                  onOpen: () => _openLedger(),
                ),
                const SizedBox(height: 12),
                SearchField(
                  hintText: strings.search,
                  onChanged: (q) => setState(() => _searchQuery = q),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilterChipsRow<SupplierFilter>(
                        // "Inactive" is not offered as a filter here.
                        items: const [SupplierFilter.all, SupplierFilter.active],
                        selectedItem: _currentFilter,
                        labelBuilder: (f) {
                          switch (f) {
                            case SupplierFilter.all:
                              return strings.all;
                            case SupplierFilter.active:
                              return strings.active;
                            case SupplierFilter.inactive:
                              return strings.inactive;
                          }
                        },
                        onSelected: (filter) =>
                            setState(() => _currentFilter = filter),
                      ),
                    ),
                    // Keep the chips clear of the Add Supplier button.
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 36),
                      ),
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(
                        tx(strings.addSupplier.replaceFirst(RegExp(r'^\+\s*'), '')),
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const SupplierFormScreen(),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _refresh,
                    child: suppliers.isEmpty
                        ? ListView(
                            children: [
                              EmptyState(
                                icon: Icons.local_shipping_outlined,
                                title: strings.noSuppliersYet,
                                actionLabel: strings.addSupplier,
                                onAction: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => const SupplierFormScreen(),
                                    ),
                                  );
                                },
                              ),
                            ],
                          )
                        : ListView.separated(
                            itemCount: suppliers.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final supplier = suppliers[index];
                              final balance = _balanceOf(supplier.id);
                              final due = balance?.netSupplierPosition ?? 0;
                              final dueText = due > 0.005
                                  ? tx('Due ${rupees(due)}')
                                  : due < -0.005
                                      ? tx('Advance ${rupees(-due)}')
                                      : 'No dues';
                              return EntityCard(
                                leftAccentColor: (balance?.overdueAmount ?? 0) > 0.005
                                    ? AppColors.dangerFg
                                    : null,
                                title: supplier.name,
                                leadingText: supplier.name.isNotEmpty
                                    ? supplier.name.substring(0, 1).toUpperCase()
                                    : 'S',
                                subtitle1:
                                    '${supplier.supplierCode} • ${supplier.contactPerson ?? '-'}',
                                subtitle2: _ledger == null
                                    ? 'Phone: ${supplier.phone} • Terms: ${supplier.paymentTerms ?? 'Net 30'}'
                                    : '$dueText • Terms: ${supplier.paymentTerms ?? 'Net 30'}',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    StatusChip(
                                      status: supplier.isActive
                                          ? StatusType.active
                                          : StatusType.inactive,
                                      customLabel: supplier.isActive
                                          ? strings.active
                                          : strings.inactive,
                                    ),
                                    PopupMenuButton<String>(
                                      icon: const Icon(
                                        Icons.more_vert_rounded,
                                        size: 18,
                                        color: AppColors.inkSoft,
                                      ),
                                      padding: EdgeInsets.zero,
                                      onSelected: (action) async {
                                        if (action == 'ledger') {
                                          _openLedger(
                                            supplierId: supplier.id,
                                            supplierName: supplier.name,
                                          );
                                        } else if (action == 'edit') {
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) => SupplierFormScreen(
                                                supplierToEdit: supplier,
                                              ),
                                            ),
                                          );
                                        } else if (action == 'toggle') {
                                          final willDeactivate =
                                              supplier.isActive;
                                          final confirmed = await ConfirmSheet.show(
                                            context,
                                            title: willDeactivate
                                                ? strings.deactivate
                                                : strings.reactivate,
                                            message: willDeactivate
                                                ? tx('Are you sure you want to deactivate ${supplier.name}? This supplier has ${supplier.openPurchaseOrderCount} open purchase orders.')
                                                : tx('Reactivate ${supplier.name} for creating new purchase orders?'),
                                            isDestructive: willDeactivate,
                                            confirmLabel: willDeactivate
                                                ? strings.deactivate
                                                : strings.reactivate,
                                            cancelLabel: strings.cancel,
                                          );
                                          if (confirmed == true) {
                                            service.toggleSupplierStatus(
                                              supplier.id,
                                            );
                                            try {
                                              await ApiClient().updateSupplierStrict(
                                                supplierId: supplier.id,
                                                payload: {'is_active': !willDeactivate},
                                              );
                                            } catch (_) {}
                                          }
                                        }
                                      },
                                      itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'ledger',
                                        child: Text(tx('Ledger & payments')),
                                      ),
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Text(tx(strings.editSupplier)),
                                      ),
                                      PopupMenuItem(
                                        value: 'toggle',
                                        child: Text(
                                          tx(supplier.isActive
                                              ? strings.deactivate
                                              : strings.reactivate),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => SupplierDetailScreen(
                                      supplierId: supplier.id,
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}


/// Top of the Suppliers tab: what the shop owes its suppliers, at a glance,
/// opening the full Supplier Ledger (balances, payments, statements, reports).
class _LedgerSummaryCard extends StatelessWidget {
  const _LedgerSummaryCard({required this.ledger, required this.onOpen});

  final CentralSupplierLedgerModel? ledger;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l = ledger;
    final owed = l?.totalNetPayable ?? 0;
    final overdue = l?.totalOverdue ?? 0;
    final advance = l?.totalAvailableAdvance ?? 0;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: const Key('supplier_ledger_card'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.outline),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.matchaDeep.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_outlined,
                  color: AppColors.matchaDeep,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx('Supplier ledger'),
                      style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tx(l == null
                          ? 'Balances, payments & statements'
                          : owed > 0.005
                              ? tx('You owe ${rupees(owed)}')
                              : 'No supplier dues'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    if (l != null && (overdue > 0.005 || advance > 0.005)) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (overdue > 0.005)
                            _pill('Overdue ${rupees(overdue)}', AppColors.dangerBg, AppColors.dangerFg),
                          if (advance > 0.005)
                            _pill(tx('Advance ${rupees(advance)}'), AppColors.successBg, AppColors.successFg),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                tx('View'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.matchaDeep,
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.matchaDeep),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _pill(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Text(
          tx(text),
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
        ),
      );
}
