import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/purchase_order.dart';

class POLineItemCard extends StatelessWidget {
  final POLineItem item;
  final bool isEditable;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const POLineItemCard({
    super.key,
    required this.item,
    this.isEditable = false,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final progress = item.orderedQuantity > 0
        ? (item.receivedQuantity / item.orderedQuantity).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(item.productName),
                      style: AppTypography.bodyStrong.copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tx('ID: ${item.productId} • Unit: ${item.unit}'),
                      style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ),
              if (isEditable) ...[
                if (onEdit != null)
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.matchaDeep),
                    onPressed: onEdit,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                  ),
                if (onDelete != null)
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.crimson),
                    onPressed: onDelete,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                  ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                tx('Qty: ${item.orderedQuantity} ${item.unit} @ ₹${item.unitRateRupees.toStringAsFixed(2)}'),
                style: AppTypography.caption.copyWith(color: AppColors.ink),
              ),
              Text(
                '₹${item.lineTotalRupees.toStringAsFixed(2)}',
                style: AppTypography.bodyStrong.copyWith(
                  color: AppColors.matchaDeep,
                  fontSize: 15,
                ),
              ),
            ],
          ),
          if (item.receivedQuantity > 0 || !isEditable) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      backgroundColor: AppColors.outline,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        progress >= 1.0 ? AppColors.matchaDeep : Colors.blue.shade600,
                      ),
                      minHeight: 6,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  tx('${item.receivedQuantity}/${item.orderedQuantity} rcvd'),
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: progress >= 1.0 ? AppColors.matchaDeep : AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ],
          if (item.batchId != null && item.batchId!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.matcha.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                tx('Batch: ${item.batchId}'),
                style: const TextStyle(fontSize: 11, color: AppColors.matchaDeep, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

