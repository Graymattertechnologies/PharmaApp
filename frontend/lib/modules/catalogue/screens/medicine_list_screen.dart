import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';

/// Medicine Catalogue screen preserved visually.
/// Actions are disabled per user requirements ("keep buttons to make them look good, remove functionality").
class MedicineListScreen extends StatelessWidget {
  const MedicineListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final demoMedicines = [
      {'name': 'Dolo 650mg', 'id': 'MED-000101', 'category': 'Analgesic', 'stock': '120 strips'},
      {'name': 'Augmentin 625 Duo', 'id': 'MED-000102', 'category': 'Antibiotic', 'stock': '45 strips'},
      {'name': 'Pan 40', 'id': 'MED-000103', 'category': 'Antacid', 'stock': '90 strips'},
      {'name': 'Azithral 500', 'id': 'MED-000104', 'category': 'Antibiotic', 'stock': '30 strips'},
    ];

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: Column(
        children: [
          Container(
            color: AppColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Search medicines (Module 3 view)...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: AppColors.canvas,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.outline)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.outline)),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilterChip(
                      label: const Text('All'),
                      selected: true,
                      selectedColor: AppColors.matchaDeep,
                      labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                      onSelected: (_) {},
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('In Stock'),
                      selected: false,
                      labelStyle: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
                      onSelected: (_) {},
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: demoMedicines.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final m = demoMedicines[index];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.outline),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppColors.matcha.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.medication_rounded, color: AppColors.matchaDeep),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m['name']!, style: AppTypography.bodyStrong),
                            Text('${m['id']} • ${m['category']}', style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                          ],
                        ),
                      ),
                      Text(m['stock']!, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add Medicine'),
        onPressed: () {
          // Button kept to look good; clicking does nothing per instructions
        },
      ),
    );
  }
}

