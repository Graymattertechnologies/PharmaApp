import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../models/batch_model.dart';
import '../models/expiry_tier_model.dart';
import '../../../l10n/catalog.dart';

class BatchCard extends StatelessWidget {
  final BatchItem batch;
  final int fefoRank;
  final VoidCallback onAdjustTap;
  final VoidCallback? onSegregateTap;
  final VoidCallback? onReturnSupplierTap;

  /// Set when stock of this batch was quarantined: how much, and when.
  final double? quarantinedQuantity;
  final DateTime? quarantinedOn;
  final VoidCallback? onMarkDisposedTap;
  final VoidCallback? onReturnQuarantinedTap;

  /// Set when quarantined stock of this batch was thrown away.
  final double? disposedQuantity;
  final DateTime? disposedOn;

  /// Set when quarantined stock of this batch was sent back to the supplier.
  final double? returnedQuantity;
  final DateTime? returnedOn;

  const BatchCard({
    super.key,
    required this.batch,
    required this.fefoRank,
    required this.onAdjustTap,
    this.onSegregateTap,
    this.onReturnSupplierTap,
    this.quarantinedQuantity,
    this.quarantinedOn,
    this.onMarkDisposedTap,
    this.onReturnQuarantinedTap,
    this.disposedQuantity,
    this.disposedOn,
    this.returnedQuantity,
    this.returnedOn,
  });

  bool get _isQuarantined => quarantinedQuantity != null && quarantinedOn != null;

  /// A line like "Quarantined: 1 TUBE on 21/12/2026".
  Widget _statusLine(String label, double quantity, DateTime when, IconData icon, Color color) {
    final on = when.toLocal();
    final date = '${on.day.toString().padLeft(2, '0')}/${on.month.toString().padLeft(2, '0')}/${on.year}';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              tx('$label: ${quantity.toStringAsFixed(0)} ${batch.baseUnit} on $date'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final days = batch.daysUntilExpiry;
    final tier = ExpiryTierEnum.fromDays(days);

    Color expiryBadgeBg;
    Color expiryBadgeFg;
    String expiryText;

    switch (tier) {
      case ExpiryTierEnum.expired:
        expiryBadgeBg = AppTheme.roseLight;
        expiryBadgeFg = AppTheme.roseDanger;
        expiryText = 'EXPIRED (${batch.expiryDate.year}-${batch.expiryDate.month.toString().padLeft(2, '0')}-${batch.expiryDate.day.toString().padLeft(2, '0')})';
        break;
      case ExpiryTierEnum.critical30:
        expiryBadgeBg = AppTheme.amberLight;
        expiryBadgeFg = AppTheme.roseDanger;
        expiryText = tx('CRITICAL: $days days left');
        break;
      case ExpiryTierEnum.near60:
        expiryBadgeBg = AppTheme.amberLight;
        expiryBadgeFg = AppTheme.amberWarning;
        expiryText = tx('NEAR: $days days left');
        break;
      case ExpiryTierEnum.attention90:
        expiryBadgeBg = AppTheme.blueLight;
        expiryBadgeFg = AppTheme.blueInfo;
        expiryText = tx('ATTN: $days days left');
        break;
      case ExpiryTierEnum.safe:
        expiryBadgeBg = AppTheme.emeraldLight;
        expiryBadgeFg = AppTheme.emeraldGreen;
        expiryText = tx('SAFE: $days days left');
        break;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: batch.isExpired
              ? AppTheme.roseDanger.withOpacity(0.4)
              : (batch.isExpiringSoon ? AppTheme.amberWarning.withOpacity(0.4) : AppTheme.slateBorder),
          width: (batch.isExpired || batch.isExpiringSoon) ? 1.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: Medicine Name & Stock Qty
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // FEFO Priority tag
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                margin: const EdgeInsets.only(right: 8, top: 2),
                decoration: BoxDecoration(
                  color: AppTheme.tealTint,
                  border: Border.all(color: AppTheme.primaryTeal.withOpacity(0.3)),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '#$fefoRank FEFO',
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryTealDark,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(batch.productName),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.slateDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tx('Batch: ${batch.batchNumber}'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryTealDark,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              // Wraps on narrow phones instead of running off the card.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${batch.currentQuantity.toStringAsFixed(0)} ${batch.baseUnit}',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: batch.isExpired
                            ? AppTheme.roseDanger
                            : (batch.currentQuantity <= 0 ? AppTheme.slateMuted : AppTheme.slateDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: expiryBadgeBg,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        tx(expiryText),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: expiryBadgeFg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (_isQuarantined)
            _statusLine('Quarantined', quarantinedQuantity!, quarantinedOn!, Icons.shield_outlined, AppTheme.roseDanger),
          if (disposedQuantity != null && disposedOn != null)
            _statusLine('Disposed', disposedQuantity!, disposedOn!, Icons.delete_outline, AppTheme.slateBody),
          if (returnedQuantity != null && returnedOn != null)
            _statusLine('Returned to supplier', returnedQuantity!, returnedOn!, Icons.reply_outlined, AppTheme.slateBody),

          const SizedBox(height: 10),
          const Divider(height: 1, color: AppTheme.slateBorder),
          const SizedBox(height: 10),

          // Pricing & action row. Prices and buttons share one line when it
          // fits; on narrow phones the buttons move to the next line instead
          // of overflowing.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            spacing: 12,
            children: [
              Wrap(
                spacing: 12,
                children: [
                  Text(
                    'MRP: ₹${batch.mrp.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.slateHeading,
                    ),
                  ),
                  Text(
                    tx('Cost: ₹${batch.purchaseRate.toStringAsFixed(2)}'),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.slateMuted,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (batch.isExpired && batch.currentQuantity > 0 && onSegregateTap != null)
                    InkWell(
                      onTap: onSegregateTap,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.roseLight,
                          border: Border.all(color: AppTheme.roseDanger.withOpacity(0.5)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shield_outlined, size: 13, color: AppTheme.roseDanger),
                            SizedBox(width: 4),
                            Text(
                              tx('Quarantine'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.roseDanger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_isQuarantined && onReturnQuarantinedTap != null)
                    InkWell(
                      key: const Key('return_quarantined'),
                      onTap: onReturnQuarantinedTap,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.amberLight,
                          border: Border.all(color: AppTheme.amberWarning.withOpacity(0.4)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.reply_outlined, size: 13, color: AppTheme.slateDark),
                            const SizedBox(width: 4),
                            Text(
                              tx('Return to supplier'),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.slateDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_isQuarantined && onMarkDisposedTap != null)
                    InkWell(
                      key: const Key('mark_disposed'),
                      onTap: onMarkDisposedTap,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.roseLight,
                          border: Border.all(color: AppTheme.roseDanger.withOpacity(0.5)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.delete_outline, size: 13, color: AppTheme.roseDanger),
                            const SizedBox(width: 4),
                            Text(
                              tx('Mark as disposed'),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.roseDanger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (batch.currentQuantity > 0 && onReturnSupplierTap != null)
                    InkWell(
                      onTap: onReturnSupplierTap,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTheme.amberLight,
                          border: Border.all(color: AppTheme.amberWarning.withOpacity(0.4)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.reply_outlined, size: 13, color: AppTheme.slateDark),
                            SizedBox(width: 4),
                            Text(
                              tx('Return'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.slateDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  InkWell(
                    onTap: onAdjustTap,
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.backgroundLight,
                        border: Border.all(color: AppTheme.slateBorder),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.tune, size: 13, color: AppTheme.slateHeading),
                          SizedBox(width: 4),
                          Text(
                            tx('Movement'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.slateHeading,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
