import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../models/medicine_model.dart';
import '../services/catalogue_service.dart';
import 'add_edit_medicine_dialog.dart';
import 'pack_unit_converter_card.dart';
import '../../../l10n/catalog.dart';

/// Modal bottom sheet showing complete details for a single medicine record.
class MedicineDetailSheet extends StatelessWidget {
  final Medicine medicine;
  final CatalogueService service;

  const MedicineDetailSheet({
    super.key,
    required this.medicine,
    required this.service,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final currentMed = service.getByProductId(medicine.productId) ?? medicine;

        return DraggableScrollableSheet(
          initialChildSize: 0.85,
          maxChildSize: 0.95,
          minChildSize: 0.45,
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
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.tealTint,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.primaryTeal.withValues(alpha: 0.3)),
                          ),
                          child: Text(
                            tx(currentMed.productId),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryTealDark,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: currentMed.isActive ? AppTheme.emeraldLight : AppTheme.roseLight,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tx(currentMed.isActive ? 'ACTIVE' : 'INACTIVE'),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: currentMed.isActive ? AppTheme.primaryTealDark : AppTheme.roseDanger,
                            ),
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close, color: AppTheme.slateMuted),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: AppTheme.slateBorder, height: 1),

                  // Body
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.all(20),
                      children: [
                        // Medicine Name & Generic
                        Text(
                          tx(currentMed.name),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.slateDark,
                          ),
                        ),
                        if (currentMed.genericName.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            tx(currentMed.genericName),
                            style: const TextStyle(
                              fontSize: 14,
                              fontStyle: FontStyle.italic,
                              color: AppTheme.slateMuted,
                            ),
                          ),
                        ],

                        const SizedBox(height: 16),

                        // Specs Grid Card
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceCard,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.slateBorder),
                          ),
                          child: Column(
                            children: [
                              _buildSpecRow('Strength', currentMed.strength),
                              const Divider(color: AppTheme.slateBorder, height: 16),
                              _buildSpecRow('Dosage Form', currentMed.form),
                              const Divider(color: AppTheme.slateBorder, height: 16),
                              _buildSpecRow('Category', currentMed.category),
                              const Divider(color: AppTheme.slateBorder, height: 16),
                              _buildSpecRow(
                                'Manufacturer',
                                currentMed.manufacturer.isNotEmpty ? currentMed.manufacturer : 'Not specified',
                              ),
                              const Divider(color: AppTheme.slateBorder, height: 16),
                              _buildSpecRow(
                                'Conversion Ratio',
                                '1 ${currentMed.packUnit} = ${currentMed.unitsPerPack} ${currentMed.saleUnit}s',
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 16),

                        // Current Inventory Status
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: currentMed.isLowStock ? AppTheme.amberLight : AppTheme.surfaceCard,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: currentMed.isLowStock ? AppTheme.amberWarning : AppTheme.slateBorder,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                currentMed.isLowStock ? Icons.warning_amber_rounded : Icons.inventory_2_outlined,
                                color: currentMed.isLowStock ? AppTheme.amberWarning : AppTheme.primaryTeal,
                                size: 28,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tx('Current Stock: ${currentMed.currentStock} ${currentMed.saleUnit}s'),
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: currentMed.isLowStock ? AppTheme.slateDark : AppTheme.slateDark,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      tx('Equivalent to: ${currentMed.stockInPacksSummary}'),
                                      style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                                    ),
                                    if (currentMed.isLowStock) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        tx('Below threshold of ${currentMed.lowStockThreshold} ${currentMed.saleUnit}s'),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.roseDanger,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 16),

                        // Embedded Pack Unit Converter Card
                        PackUnitConverterCard(
                          packUnit: currentMed.packUnit,
                          saleUnit: currentMed.saleUnit,
                          unitsPerPack: currentMed.unitsPerPack,
                          isInteractive: true,
                        ),

                        const SizedBox(height: 24),

                        // Action Buttons: Edit and Deactivate
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: Text(tx('Edit Item')),
                                onPressed: () {
                                  showModalBottomSheet(
                                    context: context,
                                    isScrollControlled: true,
                                    backgroundColor: Colors.transparent,
                                    builder: (_) => AddEditMedicineDialog(
                                      service: service,
                                      medicine: currentMed,
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  backgroundColor: currentMed.isActive ? AppTheme.roseDanger : AppTheme.primaryTeal,
                                ),
                                icon: Icon(
                                  currentMed.isActive ? Icons.power_settings_new_rounded : Icons.check_circle_outline,
                                  size: 16,
                                ),
                                label: Text(tx(currentMed.isActive ? 'Deactivate' : 'Reactivate')),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  try {
                                    if (currentMed.isActive) {
                                      await service.deactivateMedicine(currentMed.productId);
                                    } else {
                                      await service.reactivateMedicine(currentMed.productId);
                                    }
                                  } catch (error) {
                                    messenger.showSnackBar(SnackBar(
                                      content: Text(tx(error.toString().replaceFirst('Exception: ', ''))),
                                    ));
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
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

  Widget _buildSpecRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Long values (composition, manufacturer) wrap instead of overflowing.
        Flexible(child: Text(tx(label), style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted))),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            tx(value),
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark),
          ),
        ),
      ],
    );
  }
}

