import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/ui/metric_strip.dart';
import '../../suppliers_purchase_orders/models/purchase_order.dart';
import '../../suppliers_purchase_orders/providers/supplier_po_provider.dart';
import '../../suppliers_purchase_orders/screens/create_po_screen.dart';
import '../../suppliers_purchase_orders/screens/po_detail_screen.dart';

class DashboardScreen extends StatelessWidget {
  final VoidCallback onNavigateToPurchasing;
  final VoidCallback onNavigateToMedicines;

  const DashboardScreen({
    super.key,
    required this.onNavigateToPurchasing,
    required this.onNavigateToMedicines,
  });

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final provider = SupplierPOProvider();

    return AnimatedBuilder(
      animation: provider,
      builder: (context, _) {
        final openOrders = provider.purchaseOrders
            .where((po) => po.status == POStatus.sent || po.status == POStatus.partiallyReceived)
            .length;
        final draftOrders = provider.purchaseOrders
            .where((po) => po.status == POStatus.draft)
            .length;

        return Scaffold(
          backgroundColor: AppColors.canvas,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _shopHeader(),
                const SizedBox(height: 14),
                MetricStrip(items: [
                  MetricItem(label: strings.openOrdersCount, value: '$openOrders'),
                  MetricItem(label: 'Draft Orders', value: '$draftOrders'),
                  MetricItem(label: 'Total Suppliers', value: '${provider.suppliers.length}'),
                  const MetricItem(label: 'Near Expiry', value: '0'),
                ]),
                const SizedBox(height: 18),
                Text(strings.quickActions, style: AppTypography.section),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _quickAction(
                      Icons.add_shopping_cart_rounded,
                      strings.newPoAction,
                      () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const CreatePOScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _quickAction(
                      Icons.medication_rounded,
                      strings.addMedicineAction,
                      () {
                        // Button kept visually to look good, feature inactive per requirements
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(strings.needsAttention, style: AppTypography.section),
                    ),
                    if (openOrders > 0)
                      TextButton(
                        onPressed: onNavigateToPurchasing,
                        child: const Text('View All Orders', style: TextStyle(color: AppColors.matchaDeep)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (openOrders == 0 && draftOrders == 0)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.outline),
                    ),
                    child: const Center(
                      child: Text(
                        'No orders needing attention right now.',
                        style: TextStyle(color: AppColors.inkSoft),
                      ),
                    ),
                  )
                else
                  ...provider.purchaseOrders
                      .where((po) => po.status == POStatus.sent || po.status == POStatus.partiallyReceived || po.status == POStatus.draft)
                      .take(3)
                      .map((po) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.outline),
                      ),
                      child: InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => PODetailScreen(poId: po.id)),
                          );
                        },
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(po.poNumber, style: AppTypography.bodyStrong),
                                  const SizedBox(height: 2),
                                  Text(
                                    po.supplierName,
                                    style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: po.isSent ? AppColors.chai.withValues(alpha: 0.25) : AppColors.matcha.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                po.status.label,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _shopHeader() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.outline),
        ),
        child: const Row(
          children: [
            Icon(Icons.local_pharmacy_rounded, color: AppColors.matchaDeep, size: 38),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sri Balaji Medical Store', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text('Vijayawada • Active Store Session', style: TextStyle(color: AppColors.inkSoft, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _quickAction(IconData icon, String label, VoidCallback onTap) => Expanded(
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.outline),
              ),
              child: Column(
                children: [
                  Icon(icon, color: AppColors.matchaDeep),
                  const SizedBox(height: 6),
                  Text(label, style: AppTypography.bodyStrong),
                ],
              ),
            ),
          ),
        ),
      );
}
