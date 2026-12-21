import 'package:flutter/material.dart';

import '../../../api_session.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/models/purchase_order.dart';
import '../../../core/models/goods_receipt.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/app_top_bar.dart';
import '../../../core/ui/step_header.dart';
import '../../../core/ui/quantity_stepper.dart';
import '../../../core/ui/sticky_action_bar.dart';
import '../../../core/ui/confirm_sheet.dart';
import '../../../core/ui/status_chip.dart';
import '../../../core/ui/inline_banner.dart';
import '../../../l10n/catalog.dart';

/// S7: GOODS RECEIPT FLOW SCREEN (3-step wizard) - Section 10.4.3
/// Strictly enforces all 10 Mandatory Manual Verification & Correction rules.
class GoodsReceiptFlowScreen extends StatefulWidget {
  final PurchaseOrder purchaseOrder;

  const GoodsReceiptFlowScreen({super.key, required this.purchaseOrder});

  @override
  State<GoodsReceiptFlowScreen> createState() => _GoodsReceiptFlowScreenState();
}

class _GoodsReceiptFlowScreenState extends State<GoodsReceiptFlowScreen> {
  int _currentStep =
      0; // 0: Physical Count & Batch, 1: Review & Stock Impact, 2: Result

  // Input states per line
  final Map<String, int> _receivedNow = {};
  final Map<String, int> _damagedNow = {};
  final Map<String, String> _damageReasons = {};
  final Map<String, String> _batchNumbers = {};
  final Map<String, String> _expiryDates = {};
  final TextEditingController _notesController = TextEditingController();

  final String _verifiedBy = ApiSession.signedInName;
  bool _isPosting = false;

  // The same receipt sent again (after a lost connection) keeps its key, so
  // the server does not add the stock twice.
  String _sentContent = '';
  String _idempotencyKey = '';

  GoodsReceipt? _recordedReceipt;

  @override
  void initState() {
    super.initState();
    for (final line in widget.purchaseOrder.items) {
      _receivedNow[line.lineId] = 0;
      _damagedNow[line.lineId] = 0;
      _damageReasons[line.lineId] = '';
      // Left empty on purpose: they must be read off the pack or the bill.
      _batchNumbers[line.lineId] = '';
      _expiryDates[line.lineId] = '';
    }
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  int get _totalAcceptedNow {
    int total = 0;
    for (final line in widget.purchaseOrder.items) {
      final rec = _receivedNow[line.lineId] ?? 0;
      final dam = _damagedNow[line.lineId] ?? 0;
      total += (rec - dam).clamp(0, rec);
    }
    return total;
  }

  bool get _hasAnyReceivedQuantity {
    return _receivedNow.values.any((q) => q > 0);
  }

  /// What still has to be filled in or corrected, or null when all is well.
  String? _firstProblem() {
    for (final line in widget.purchaseOrder.items) {
      if ((_receivedNow[line.lineId] ?? 0) <= 0) continue;
      if ((_batchNumbers[line.lineId] ?? '').trim().isEmpty) {
        return tx('Batch number is required for ${line.productName}');
      }
      final typed = (_expiryDates[line.lineId] ?? '').trim();
      if (typed.isEmpty) {
        return tx('Expiry date is required for ${line.productName}');
      }
      final expiry = parseExpiry(typed);
      if (expiry == null) {
        return tx('Enter the expiry of ${line.productName} as MM/YYYY');
      }
      final now = DateTime.now();
      // A medicine is good until the end of its expiry month.
      if (expiry.compareTo(expiryMonth(now.year, now.month)) < 0) {
        return tx('Expired stock rejected for ${line.productName} (Expiry: $typed)');
      }
    }
    return null;
  }

  void _showProblem(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), backgroundColor: AppColors.dangerFg),
      );
  }

  void _goToReview() {
    final problem = _firstProblem();
    if (problem != null) return _showProblem(problem);
    setState(() => _currentStep = 1);
  }

  void _onConfirmReceipt() async {
    if (_isPosting) return;
    final strings = AppStrings.of(context);
    final problem = _firstProblem();
    if (problem != null) return _showProblem(problem);

    final confirmed = await ConfirmSheet.show(
      context,
      title: strings.confirmReceiptAction,
      message:
          tx('This will post $_totalAcceptedNow accepted units into the append-only stock ledger under verifier $_verifiedBy. Stock movements cannot be deleted.'),
      confirmLabel: tx('Confirm & Post to Ledger'),
      cancelLabel: strings.cancel,
    );

    if (confirmed == true && mounted) {
      final service = MockDataService();

      final List<GRNLineItem> grnLines = [];
      for (final line in widget.purchaseOrder.items) {
        final rec = _receivedNow[line.lineId] ?? 0;
        final dam = _damagedNow[line.lineId] ?? 0;
        if (rec > 0) {
          grnLines.add(
            GRNLineItem(
              lineId: line.lineId,
              productId: line.productId,
              productName: line.productName,
              unitOfPurchase: line.unitOfPurchase,
              originalOrderedQuantity: line.orderedQuantity,
              quantityReceived: rec,
              quantityDamaged: dam,
              quantityAccepted: rec - dam,
              damageReason: _damageReasons[line.lineId],
              batchNumber: _batchNumbers[line.lineId],
              expiryDate: parseExpiry(_expiryDates[line.lineId] ?? ''),
            ),
          );
        }
      }

      final notes = _notesController.text.trim();
      final content = [
        notes,
        for (final l in grnLines)
          '${l.lineId}|${l.quantityReceived}|${l.quantityDamaged}|${l.batchNumber}|${l.expiryDate}|${l.damageReason}',
      ].join('\n');
      if (content != _sentContent) {
        _sentContent = content;
        _idempotencyKey =
            'grn-${widget.purchaseOrder.id}-${DateTime.now().microsecondsSinceEpoch}';
      }

      setState(() => _isPosting = true);
      try {
        final grn = await service.postGoodsReceipt(
          poId: widget.purchaseOrder.id,
          receivedItems: grnLines,
          verifiedBy: _verifiedBy,
          idempotencyKey: _idempotencyKey,
          notes: notes.isEmpty ? null : notes,
        );
        if (!mounted) return;
        setState(() {
          _recordedReceipt = grn;
          _isPosting = false;
          _currentStep = 2; // Jump to Result step
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _isPosting = false);
        _showProblem(tx('Receipt not saved: $e'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final po = widget.purchaseOrder;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppTopBar(
        title: '${strings.goodsReceiptTitle} (${po.purchaseOrderNumber})',
        showLanguageToggle: false,
        leading: _currentStep < 2
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              )
            : null,
      ),
      body: Column(
        children: [
          StepHeader(
            currentStep: _currentStep,
            steps: [strings.stepCount, strings.stepReview, strings.stepResult],
          ),
          Expanded(
            child: _currentStep == 0
                ? _buildCountStep(strings)
                : (_currentStep == 1
                      ? _buildReviewStep(strings)
                      : _buildResultStep(strings)),
          ),
        ],
      ),
      bottomNavigationBar: _currentStep == 0
          ? StickyActionBar(
              secondaryLabel: tx('Cancel'),
              onSecondaryPressed: () => Navigator.of(context).maybePop(),
              primaryLabel: tx('Proceed to Review ($_totalAcceptedNow accepted units)'),
              onPrimaryPressed: _hasAnyReceivedQuantity ? _goToReview : null,
            )
          : (_currentStep == 1
                ? StickyActionBar(
                    primaryLabel: strings.confirmReceiptAction,
                    secondaryLabel: tx('Back to Count'),
                    onSecondaryPressed: _isPosting
                        ? null
                        : () => setState(() => _currentStep = 0),
                    isPrimaryLoading: _isPosting,
                    onPrimaryPressed: _onConfirmReceipt,
                  )
                : null),
    );
  }

  // STEP 1: PHYSICAL COUNT & BATCH VERIFICATION (Rules 2, 3, 7, 9)
  Widget _buildCountStep(AppStrings strings) {
    final po = widget.purchaseOrder;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InlineBanner(
            type: BannerType.warning,
            text: 'PHYSICAL VERIFICATION MANDATORY: Compare physical delivery against app PO records. Enter physical counts, batch numbers, and expiry dates below.',
          ),
          const SizedBox(height: 14),

          ...po.items.map((line) {
            final received = _receivedNow[line.lineId] ?? 0;
            final damaged = _damagedNow[line.lineId] ?? 0;

            return Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.outline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          tx(line.productName),
                          style: AppTypography.bodyStrong,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.almond,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          tx(line.productId),
                          style: AppTypography.caption,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tx('Ordered: ${line.orderedQuantity} • Previously Rec: ${line.receivedQuantity} • Remaining: ${line.remainingQuantity} ${line.unitOfPurchase}'),
                    style: AppTypography.caption.copyWith(
                      color: AppColors.inkSoft,
                    ),
                  ),
                  const Divider(height: 16),

                  // Quantity Steppers (Rule 2)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        tx(strings.receivedNow),
                        style: AppTypography.label.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      QuantityStepper(
                        value: received,
                        min: 0,
                        // The server refuses more than was ordered.
                        max: line.remainingQuantity,
                        unitLabel: line.unitOfPurchase,
                        onChanged: (val) {
                          setState(() {
                            _receivedNow[line.lineId] = val;
                            if ((_damagedNow[line.lineId] ?? 0) > val) {
                              _damagedNow[line.lineId] = val;
                            }
                          });
                        },
                      ),
                    ],
                  ),

                  if (received > 0) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(tx(strings.damagedShort), style: AppTypography.label),
                        QuantityStepper(
                          value: damaged,
                          min: 0,
                          max: received,
                          unitLabel: line.unitOfPurchase,
                          onChanged: (val) {
                            setState(() => _damagedNow[line.lineId] = val);
                          },
                        ),
                      ],
                    ),
                    if (damaged > 0) ...[
                      const SizedBox(height: 8),
                      TextField(
                        decoration: InputDecoration(
                          hintText: strings.damageReason,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        onChanged: (val) => _damageReasons[line.lineId] = val,
                      ),
                    ],
                    const SizedBox(height: 10),
                    // Physical Batch & Expiry Entry (Rule 2 & 3)
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: Key('receipt_batch_${line.lineId}'),
                            initialValue: _batchNumbers[line.lineId],
                            decoration: InputDecoration(
                              labelText: tx('Physical Batch No.'),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                            ),
                            onChanged: (val) =>
                                _batchNumbers[line.lineId] = val.trim(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            key: Key('receipt_expiry_${line.lineId}'),
                            initialValue: _expiryDates[line.lineId],
                            decoration: InputDecoration(
                              labelText: tx('Expiry (MM/YYYY)'),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                            ),
                            onChanged: (val) =>
                                _expiryDates[line.lineId] = val.trim(),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }).toList(),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  // STEP 2: REVIEW BEFORE CONFIRMATION (Rules 1, 5, 8)
  Widget _buildReviewStep(AppStrings strings) {
    final po = widget.purchaseOrder;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InlineBanner(
            type: BannerType.warning,
            text: 'FINAL VERIFICATION: Review the stock ledger impact below. Only confirmed receipts post stock. Undelivered balances will remain open on the PO.',
          ),
          const SizedBox(height: 16),

          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx('Goods Receipt Audit Metadata'),
                  style: AppTypography.bodyStrong,
                ),
                const Divider(height: 14),
                Text(
                  tx('Purchase Order: ${po.purchaseOrderNumber}'),
                  style: AppTypography.caption,
                ),
                Text(
                  tx('Supplier: ${po.supplierName}'),
                  style: AppTypography.caption,
                ),
                Text(
                  tx('Physically Verified By: $_verifiedBy'),
                  style: AppTypography.caption,
                ),
                Text(
                  tx('Current Status: Pending Staff Confirmation'),
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Text(tx(strings.receiptSummary), style: AppTypography.section),
          const SizedBox(height: 8),

          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.outline, width: 1),
            ),
            child: Column(
              // Only what is being checked in now.
              children: po.items
                  .where((line) => (_receivedNow[line.lineId] ?? 0) > 0)
                  .map((line) {
                final rec = _receivedNow[line.lineId] ?? 0;
                final dam = _damagedNow[line.lineId] ?? 0;
                final accepted = rec - dam;
                final batch = _batchNumbers[line.lineId] ?? 'N/A';
                final expiry = _expiryDates[line.lineId] ?? 'N/A';

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6.0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tx(line.productName),
                              style: AppTypography.bodyStrong,
                            ),
                            Text(
                              tx('Accepted: $accepted • Damaged: $dam'),
                              style: AppTypography.caption,
                            ),
                            Text(
                              tx('Batch: $batch • Expiry: $expiry'),
                              style: AppTypography.caption.copyWith(
                                color: AppColors.inkSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '+$accepted ${line.unitOfPurchase}',
                        style: AppTypography.tabularNumbers.copyWith(
                          color: accepted > 0
                              ? AppColors.successFg
                              : AppColors.inkSoft,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          Text(tx('Receipt Notes (Optional)'), style: AppTypography.section),
          const SizedBox(height: 6),
          TextField(
            controller: _notesController,
            maxLines: 2,
            decoration: InputDecoration(
              hintText:
                  tx('Enter invoice number, lorry receipt, or delivery remarks...'),
            ),
          ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }

  // STEP 3: RESULT
  Widget _buildResultStep(AppStrings strings) {
    final grn = _recordedReceipt;
    if (grn == null) return const SizedBox();

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: AppColors.successBg,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                color: AppColors.successFg,
                size: 36,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              tx(strings.receiptRecordedSuccess),
              style: AppTypography.screenTitle,
            ),
            const SizedBox(height: 6),
            Text(
              tx('${grn.receiptNumber} verified by $_verifiedBy.\n+${grn.totalAcceptedQuantity} units successfully posted to the inventory stock ledger.'),
              textAlign: TextAlign.center,
              style: AppTypography.body.copyWith(color: AppColors.inkSoft),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tx('Back to Order Details')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Month as the server stores it, `YYYY-MM`; compares in date order.
String expiryMonth(int year, int month) =>
    '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';

/// Reads an expiry the way it is printed on packs (`10/2028`, `10/28`) or
/// typed as `2028-10`, and returns it as `YYYY-MM`. Null when it is neither.
String? parseExpiry(String typed) {
  final text = typed.trim();
  int year, month;
  final yearFirst = RegExp(r'^(\d{4})[-/.](\d{1,2})$').firstMatch(text);
  final monthFirst = RegExp(r'^(\d{1,2})[-/.](\d{4}|\d{2})$').firstMatch(text);
  if (yearFirst != null) {
    year = int.parse(yearFirst[1]!);
    month = int.parse(yearFirst[2]!);
  } else if (monthFirst != null) {
    month = int.parse(monthFirst[1]!);
    year = int.parse(monthFirst[2]!);
    if (year < 100) year += 2000;
  } else {
    return null;
  }
  if (month < 1 || month > 12) return null;
  return expiryMonth(year, month);
}
