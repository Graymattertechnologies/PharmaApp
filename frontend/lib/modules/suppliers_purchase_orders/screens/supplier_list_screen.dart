import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/ui/empty_state.dart';
import '../../../core/ui/search_field.dart';
import '../models/supplier.dart';
import '../providers/supplier_po_provider.dart';
import 'supplier_detail_screen.dart';
import 'supplier_form_screen.dart';
import '../../../l10n/catalog.dart';

class SupplierListScreen extends StatefulWidget {
  const SupplierListScreen({super.key});

  @override
  State<SupplierListScreen> createState() => _SupplierListScreenState();
}

class _SupplierListScreenState extends State<SupplierListScreen> {
  final SupplierPOProvider _provider = SupplierPOProvider();
  String _searchQuery = '';
  bool _activeOnly = false;

  @override
  void initState() {
    super.initState();
    _provider.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _provider.loadSuppliers();
      }
    });
  }

  @override
  void dispose() {
    _provider.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  List<Supplier> _filteredSuppliers() {
    return _provider.suppliers.where((s) {
      if (s.isDeleted) return false;
      if (_activeOnly && !s.active) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return s.name.toLowerCase().contains(q) ||
          s.code.toLowerCase().contains(q) ||
          s.phone.toLowerCase().contains(q) ||
          (s.contactPerson?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = _filteredSuppliers();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: Column(
        children: [
          Container(
            color: AppColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                SearchField(
                  hintText: tx('Search suppliers by name, code, phone...'),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilterChip(
                      label: Text(tx('Active Only')),
                      selected: _activeOnly,
                      selectedColor: AppColors.matchaDeep,
                      backgroundColor: AppColors.canvas,
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: _activeOnly ? Colors.white : AppColors.inkSoft,
                        fontWeight: _activeOnly ? FontWeight.w700 : FontWeight.w500,
                      ),
                      checkmarkColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(color: _activeOnly ? AppColors.matchaDeep : AppColors.outline),
                      ),
                      onSelected: (val) => setState(() => _activeOnly = val),
                    ),
                    const Spacer(),
                    Text(
                      tx('${suppliers.length} distributors'),
                      style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _provider.isLoading && _provider.suppliers.isEmpty
                ? const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep))
                : RefreshIndicator(
                    color: AppColors.matchaDeep,
                    onRefresh: () => _provider.loadSuppliers(),
                    child: suppliers.isEmpty
                        ? EmptyState(
                            icon: Icons.store_rounded,
                            title: tx('No suppliers found'),
                            message: _searchQuery.isNotEmpty
                                ? tx('No supplier matches "$_searchQuery".')
                                : 'Register your first medicine distributor.',
                            actionLabel: tx('Add Supplier'),
                            onAction: () => _navigateToAdd(),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: suppliers.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final sup = suppliers[index];
                              return _buildSupplierCard(sup);
                            },
                          ),
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: Text(tx('Add Supplier')),
        onPressed: () => _navigateToAdd(),
      ),
    );
  }

  Widget _buildSupplierCard(Supplier sup) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outline),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            final refreshed = await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SupplierDetailScreen(supplierId: sup.id)),
            );
            if (mounted && (refreshed == true || refreshed == null)) {
              _provider.loadSuppliers();
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.matcha.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.local_shipping_rounded, color: AppColors.matchaDeep, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              tx(sup.name),
                              style: AppTypography.bodyStrong.copyWith(fontSize: 15),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: sup.active
                                  ? AppColors.matcha.withValues(alpha: 0.2)
                                  : AppColors.inkSoft.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tx(sup.active ? 'Active' : 'Inactive'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: sup.active ? AppColors.matchaDeep : AppColors.inkSoft,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${sup.code} • ${sup.phone}',
                        style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                      ),
                      if (sup.contactPerson != null && sup.contactPerson!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          tx('Contact: ${sup.contactPerson}'),
                          style: AppTypography.caption.copyWith(color: AppColors.ink),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        'Terms: ${sup.paymentTerms}${sup.city != null ? ' • ${sup.city}' : ''}',
                        style: AppTypography.caption.copyWith(color: AppColors.inkSoft, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: Key('delete_supplier_${sup.id}'),
                      icon: const Icon(Icons.delete_outline_rounded, color: AppColors.crimson, size: 20),
                      tooltip: tx('Delete Supplier'),
                      splashRadius: 20,
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(),
                      onPressed: () => _confirmAndDeleteSupplier(sup),
                    ),
                    const SizedBox(height: 10),
                    const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: AppColors.inkSoft),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteSupplier(Supplier sup) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Delete Supplier?')),
        content: Text(
          tx('Are you sure you want to delete "${sup.name}"? This action will remove the supplier from active records.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tx('Cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.crimson,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tx('Delete')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await _provider.deleteSupplier(sup.id);
      if (mounted) {
        if (success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tx('Supplier "${sup.name}" deleted successfully')),
              backgroundColor: AppColors.inkSoft,
            ),
          );
          await _provider.loadSuppliers();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tx(_provider.errorMessage ?? 'Failed to delete supplier')),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
      }
    }
  }

  void _navigateToAdd() async {
    final result = await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SupplierFormScreen()),
    );
    if (result == true && mounted) {
      _provider.loadSuppliers();
    }
  }
}
