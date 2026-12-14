import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../models/medicine_model.dart';
import '../services/catalogue_service.dart';
import '../../../l10n/catalog.dart';

/// Reusable Medicine Picker Bottom Sheet for selecting medicines in transactions,
/// purchase orders, sales reports, and billing workflows.
class MedicinePickerSheet extends StatefulWidget {
  final CatalogueService service;
  final bool activeOnly;

  const MedicinePickerSheet({
    super.key,
    required this.service,
    this.activeOnly = true,
  });

  static Future<Medicine?> show(BuildContext context, {CatalogueService? service, bool activeOnly = true}) {
    return showModalBottomSheet<Medicine>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MedicinePickerSheet(
        service: service ?? CatalogueService(),
        activeOnly: activeOnly,
      ),
    );
  }

  @override
  State<MedicinePickerSheet> createState() => _MedicinePickerSheetState();
}

class _MedicinePickerSheetState extends State<MedicinePickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'All';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.service,
      builder: (context, _) {
        final results = widget.service.search(
          query: _searchController.text,
          status: widget.activeOnly ? 'active' : 'all',
          category: _selectedCategory,
        );

        return DraggableScrollableSheet(
          initialChildSize: 0.85,
          maxChildSize: 0.95,
          minChildSize: 0.5,
          builder: (context, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: AppTheme.backgroundLight,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppTheme.slateBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Header
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Row(
                      children: [
                        const Icon(Icons.search_rounded, color: AppTheme.primaryTeal),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tx('Select Medicine from Catalogue'),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.slateDark,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: AppTheme.slateMuted),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: AppTheme.slateBorder, height: 1),

                  // Search Field
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: tx('Search by medicine name, generic composition, ID...'),
                        prefixIcon: const Icon(Icons.search, size: 20, color: AppTheme.primaryTeal),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),

                  // Category Filters
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: ['All', ...MedicineCategories.all].map((cat) {
                        final isSelected = _selectedCategory == cat;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(tx(cat), style: TextStyle(fontSize: 12, color: isSelected ? Colors.white : AppTheme.slateDark)),
                            selected: isSelected,
                            selectedColor: AppTheme.primaryTeal,
                            backgroundColor: AppTheme.surfaceCard,
                            onSelected: (val) {
                              if (val) setState(() => _selectedCategory = cat);
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // List of matches
                  Expanded(
                    child: results.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.medication_outlined, size: 48, color: AppTheme.slateMuted),
                                const SizedBox(height: 12),
                                Text(
                                  tx('No medicines found matching "${_searchController.text}"'),
                                  style: const TextStyle(fontSize: 13, color: AppTheme.slateMuted),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            padding: const EdgeInsets.all(16),
                            itemCount: results.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (context, idx) {
                              final med = results[idx];
                              return InkWell(
                                onTap: () => Navigator.of(context).pop(med),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceCard,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppTheme.slateBorder),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: AppTheme.tealTint,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          tx(med.productId),
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.primaryTealDark,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              tx(med.name),
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.slateDark,
                                              ),
                                            ),
                                            Text(
                                              '${med.genericName} • ${med.strength}',
                                              style: const TextStyle(fontSize: 11, color: AppTheme.slateMuted),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            '${med.currentStock} ${med.saleUnit}s',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.primaryTealDark,
                                            ),
                                          ),
                                          Text(
                                            '1 ${med.packUnit} = ${med.unitsPerPack}',
                                            style: const TextStyle(fontSize: 10, color: AppTheme.slateMuted),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

