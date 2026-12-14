import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/purchase_order.dart';
import '../providers/supplier_po_provider.dart';
import '../../../l10n/catalog.dart';

class OrderTrackingTimelineScreen extends StatelessWidget {
  final PurchaseOrder po;

  const OrderTrackingTimelineScreen({super.key, required this.po});

  @override
  Widget build(BuildContext context) {
    final provider = SupplierPOProvider();
    final audits = provider.currentAudits;

    // Synthesize timeline steps
    final steps = <Map<String, dynamic>>[];

    steps.add({
      'title': 'Order Draft Created',
      'subtitle': tx('Created by ${po.supplierName.isNotEmpty ? "Pharmacist" : "System"} with ${po.items.length} items'),
      'date': po.createdAt,
      'isCompleted': true,
      'icon': Icons.edit_note_rounded,
      'color': AppColors.matchaDeep,
    });

    final isSent = po.status != POStatus.draft;
    steps.add({
      'title': 'Order Sent to Supplier',
      'subtitle': isSent
          ? tx('Transmitted to ${po.supplierName} (awaiting shipment)')
          : 'Draft order pending transmission',
      'date': po.sentAt,
      'isCompleted': isSent,
      'icon': Icons.send_rounded,
      'color': isSent ? AppColors.matchaDeep : AppColors.inkSoft,
    });

    final hasReceipts = po.status == POStatus.partiallyReceived || po.status == POStatus.received;
    steps.add({
      'title': 'Goods Receipt & Verification',
      'subtitle': hasReceipts
          ? tx('Physical count verified; stock ledger credited with ${po.totalReceivedUnits} units')
          : 'No deliveries recorded yet',
      'date': po.updatedAt,
      'isCompleted': hasReceipts,
      'icon': Icons.receipt_long_rounded,
      'color': hasReceipts ? AppColors.matchaDeep : AppColors.inkSoft,
    });

    final isCompleted = po.status == POStatus.received;
    final isCancelled = po.status == POStatus.cancelled;

    if (isCancelled) {
      steps.add({
        'title': 'Order Cancelled',
        'subtitle': 'Order cancelled before full fulfillment',
        'date': po.updatedAt,
        'isCompleted': true,
        'icon': Icons.cancel_rounded,
        'color': AppColors.crimson,
      });
    } else {
      steps.add({
        'title': 'Full Fulfillment',
        'subtitle': isCompleted ? 'All ordered units received into store inventory' : 'Awaiting remaining deliveries',
        'date': isCompleted ? po.updatedAt : null,
        'isCompleted': isCompleted,
        'icon': Icons.check_circle_rounded,
        'color': isCompleted ? AppColors.matchaDeep : AppColors.inkSoft,
      });
    }

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(tx('Audit Trail: ${po.poNumber}')),
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Status overview
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.outline),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.matcha.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.history_rounded, color: AppColors.matchaDeep, size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx('Current Status: ${po.status.label}'), style: AppTypography.bodyStrong),
                        const SizedBox(height: 2),
                        Text(tx('Supplier: ${po.supplierName}'), style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            Text(tx('Order Lifecycle Timeline'), style: AppTypography.section),
            const SizedBox(height: 12),

            ...steps.asMap().entries.map((entry) {
              final idx = entry.key;
              final step = entry.value;
              final isLast = idx == steps.length - 1;
              final completed = step['isCompleted'] as bool;
              final color = step['color'] as Color;

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Timeline icon & connecting vertical line
                  Column(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: completed ? color.withValues(alpha: 0.15) : AppColors.outline.withValues(alpha: 0.3),
                          shape: BoxShape.circle,
                          border: Border.all(color: completed ? color : AppColors.outline, width: 2),
                        ),
                        child: Icon(step['icon'] as IconData, size: 16, color: completed ? color : AppColors.inkSoft),
                      ),
                      if (!isLast)
                        Container(
                          width: 2,
                          height: 50,
                          color: completed ? AppColors.matchaDeep.withValues(alpha: 0.5) : AppColors.outline,
                        ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tx(step['title'] as String), style: AppTypography.bodyStrong),
                          const SizedBox(height: 4),
                          Text(
                            tx(step['subtitle'] as String),
                            style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                          ),
                          if (step['date'] != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              '${(step['date'] as DateTime).day}/${(step['date'] as DateTime).month}/${(step['date'] as DateTime).year}',
                              style: const TextStyle(fontSize: 11, color: AppColors.matchaDeep, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }),

            // Backend Audit Log Entries (if any recorded in DB)
            if (audits.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(tx('Audit Log Records (${audits.length})'), style: AppTypography.section),
              const SizedBox(height: 8),
              ...audits.map((a) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.outline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(tx(a['action'] ?? 'AUDIT'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          Text(tx(a['performed_by'] ?? 'system'), style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                        ],
                      ),
                      if (a['notes'] != null) ...[
                        const SizedBox(height: 4),
                        Text(tx(a['notes']), style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                      ],
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

