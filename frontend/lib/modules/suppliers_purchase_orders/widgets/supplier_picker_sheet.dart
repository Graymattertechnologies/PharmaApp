import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/supplier.dart';
import '../providers/supplier_po_provider.dart';
import '../../../l10n/catalog.dart';

class SupplierPickerSheet extends StatefulWidget {
  final Function(Supplier) onSupplierSelected;

  const SupplierPickerSheet({super.key, required this.onSupplierSelected});

  static Future<Supplier?> show(BuildContext context) {
    return showModalBottomSheet<Supplier>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SupplierPickerSheet(
        onSupplierSelected: (s) => Navigator.of(ctx).pop(s),
      ),
    );
  }

  @override
  State<SupplierPickerSheet> createState() => _SupplierPickerSheetState();
}

class _SupplierPickerSheetState extends State<SupplierPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = SupplierPOProvider();
    final suppliers = provider.suppliers.where((s) => s.active && !s.isDeleted).where((s) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return s.name.toLowerCase().contains(q) ||
          s.code.toLowerCase().contains(q) ||
          s.phone.toLowerCase().contains(q);
    }).toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(tx('Select Supplier'), style: AppTypography.screenTitle.copyWith(fontSize: 18)),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _searchCtrl,
            onChanged: (val) => setState(() => _query = val),
            decoration: InputDecoration(
              hintText: tx('Search supplier by name or code...'),
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              filled: true,
              fillColor: AppColors.canvas,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.outline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.outline),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: suppliers.isEmpty
                ? Center(
                    child: Text(
                      tx('No active suppliers found'),
                      style: AppTypography.body.copyWith(color: AppColors.inkSoft),
                    ),
                  )
                : ListView.separated(
                    itemCount: suppliers.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.outline),
                    itemBuilder: (context, index) {
                      final sup = suppliers[index];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: AppColors.matcha.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.store_rounded, color: AppColors.matchaDeep, size: 22),
                        ),
                        title: Text(tx(sup.name), style: AppTypography.bodyStrong),
                        subtitle: Text(
                          '${sup.code} • ${sup.phone}${sup.contactPerson != null ? ' (${sup.contactPerson})' : ''}',
                          style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                        ),
                        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: AppColors.inkSoft),
                        onTap: () => widget.onSupplierSelected(sup),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

