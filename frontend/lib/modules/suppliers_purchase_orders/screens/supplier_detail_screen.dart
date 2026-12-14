import 'package:flutter/material.dart';


import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../providers/supplier_po_provider.dart';
import '../widgets/po_status_badge.dart';
import 'create_po_screen.dart';
import 'po_detail_screen.dart';
import 'supplier_form_screen.dart';
import '../../../l10n/catalog.dart';

class SupplierDetailScreen extends StatefulWidget {
  final String supplierId;

  const SupplierDetailScreen({super.key, required this.supplierId});

  @override
  State<SupplierDetailScreen> createState() => _SupplierDetailScreenState();
}

class _SupplierDetailScreenState extends State<SupplierDetailScreen> {
  final SupplierPOProvider _provider = SupplierPOProvider();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSupplier();
  }

  Future<void> _loadSupplier() async {
    setState(() => _isLoading = true);
    await _provider.selectSupplier(widget.supplierId);
    if (mounted) setState(() => _isLoading = false);
  }

  void _handleDelete() async {
    final sup = _provider.selectedSupplier;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Delete Supplier?')),
        content: Text(
          'Are you sure you want to delete "${sup?.name ?? 'this supplier'}"? Existing purchase order records are preserved.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tx('Cancel'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimson, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tx('Delete')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await _provider.deleteSupplier(widget.supplierId);
      if (mounted) {
        if (success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Supplier "${sup?.name ?? ''}" deleted successfully'),
              backgroundColor: AppColors.inkSoft,
            ),
          );
          Navigator.of(context).pop(true);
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

  @override
  Widget build(BuildContext context) {
    final sup = _provider.selectedSupplier;

    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: AppBar(title: Text(tx('Supplier Profile'))),
        body: const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep)),
      );
    }

    if (sup == null) {
      return Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: AppBar(title: Text(tx('Supplier Profile'))),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: AppColors.crimson),
              const SizedBox(height: 12),
              Text(tx('Supplier not found')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: () => Navigator.of(context).pop(), child: Text(tx('Back'))),
            ],
          ),
        ),
      );
    }

    // Orders from this supplier
    final supplierOrders = _provider.purchaseOrders.where((p) => p.supplierId == sup.id).toList();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(tx(sup.name)),
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: tx('Edit Supplier'),
            onPressed: () async {
              final changed = await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SupplierFormScreen(editSupplier: sup)),
              );
              if (changed == true) _loadSupplier();
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: tx('Delete Supplier'),
            onPressed: _handleDelete,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Profile Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.outline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.matcha.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(tx(sup.code), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.matchaDeep)),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: sup.active ? AppColors.matcha.withValues(alpha: 0.2) : Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          tx(sup.active ? 'Active' : 'Inactive'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: sup.active ? AppColors.matchaDeep : AppColors.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(tx(sup.name), style: AppTypography.screenTitle.copyWith(fontSize: 18)),
                  if (sup.contactPerson != null) ...[
                    const SizedBox(height: 4),
                    Text(tx('Contact: ${sup.contactPerson}'), style: AppTypography.bodyStrong),
                  ],
                  const SizedBox(height: 12),
                  const Divider(color: AppColors.outline),
                  const SizedBox(height: 8),

                  _infoRow(Icons.phone_outlined, 'Phone', sup.phone),
                  if (sup.email != null) _infoRow(Icons.email_outlined, 'Email', sup.email!),
                  if (sup.address != null) _infoRow(Icons.location_on_outlined, 'Address', '${sup.address}${sup.city != null ? ', ${sup.city}' : ''}'),
                  if (sup.gstNumber != null) _infoRow(Icons.receipt_outlined, 'GST #', sup.gstNumber!),
                  _infoRow(Icons.payment_outlined, 'Terms', sup.paymentTerms),
                  if (sup.notes != null) _infoRow(Icons.notes_outlined, 'Notes', sup.notes!),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Order History Header & New PO action
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(tx('Purchase Orders (${supplierOrders.length})'), style: AppTypography.section),
                ElevatedButton.icon(
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(tx('New Order')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.matchaDeep,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CreatePOScreen()),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (supplierOrders.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 28),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.outline),
                ),
                child: Center(
                  child: Text(tx('No purchase orders placed with this distributor yet.')),
                ),
              )
            else
              ...supplierOrders.map((po) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.outline),
                  ),
                  child: InkWell(
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => PODetailScreen(poId: po.id)),
                      );
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(tx(po.poNumber), style: AppTypography.bodyStrong),
                            POStatusBadge(status: po.status),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(tx('${po.items.length} items • ${po.totalOrderedUnits} units'),
                                style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                            Text('₹${po.estimatedTotalRupees.toStringAsFixed(2)}',
                                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.matchaDeep)),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String val) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.matchaDeep),
          const SizedBox(width: 8),
          SizedBox(
            width: 70,
            child: Text(tx(label), style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
          ),
          Expanded(child: Text(tx(val), style: AppTypography.body)),
        ],
      ),
    );
  }
}
