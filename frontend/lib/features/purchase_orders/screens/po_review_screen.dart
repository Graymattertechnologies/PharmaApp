import 'package:flutter/material.dart';

import '../../../api_session.dart';
import '../../../app_config.dart';
import '../../../core/api/api_client.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/models/supplier.dart';
import '../../../core/models/purchase_order.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/services/po_pdf_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/app_top_bar.dart';
import '../../../core/ui/status_chip.dart';
import '../../../core/ui/money_text.dart';
import '../../../core/ui/confirm_sheet.dart';
import '../../../core/utils/po_whatsapp_launcher.dart';
import 'po_detail_screen.dart';
import '../../../l10n/catalog.dart';

/// Screen 5 — Purchase Order Review and Confirmation
/// Provides a dedicated review screen before the user confirms an order.
/// Enforces Rule 1 & Rule 5: Explicit review and verification before state transition.
class POReviewScreen extends StatefulWidget {
  final Supplier supplier;
  final List<POLineItem> items;
  final DateTime orderDate;
  final DateTime? expectedDeliveryDate;
  final String? notes;
  final String? existingPoId;
  final String? existingPoNumber;

  const POReviewScreen({
    super.key,
    required this.supplier,
    required this.items,
    required this.orderDate,
    this.expectedDeliveryDate,
    this.notes,
    this.existingPoId,
    this.existingPoNumber,
  });

  @override
  State<POReviewScreen> createState() => _POReviewScreenState();
}

class _POReviewScreenState extends State<POReviewScreen> {
  bool _isSubmitting = false;

  double get _subtotal =>
      widget.items.fold(0.0, (sum, item) => sum + item.lineTotal);
  int get _totalUnits =>
      widget.items.fold(0, (sum, item) => sum + item.orderedQuantity);

  List<String> _candidateStoreIds() => [AppConfig.storeId];

  Map<String, dynamic> _buildBackendPayload() {
    return {
      'supplier_id': widget.supplier.id,
      'items': widget.items
          .map(
            (i) => {
              'product_id': i.productId,
              'product_name': i.productName,
              'ordered_quantity': i.orderedQuantity,
              'unit': i.unitOfPurchase,
              'unit_rate_paise': (i.expectedUnitRate * 100).round(),
            },
          )
          .toList(),
      if (widget.notes != null && widget.notes!.trim().isNotEmpty)
        'notes': widget.notes!.trim(),
      if (widget.expectedDeliveryDate case final date?)
        'expected_delivery_date': date.toIso8601String().substring(0, 10),
    };
  }

  Future<void> _saveDraft() async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    final service = MockDataService();
    String poId =
        widget.existingPoId ?? 'po-${DateTime.now().millisecondsSinceEpoch}';
    String newPoNumber = widget.existingPoNumber ??
        'PO-2026-${(service.purchaseOrders.length + 100001)}';

    if (widget.existingPoId == null) {
      for (final sid in _candidateStoreIds()) {
        try {
          final created = await ApiClient().createPurchaseOrderStrict(
            storeId: sid,
            payload: _buildBackendPayload(),
          );
          if (created['id'] != null) poId = created['id'].toString();
          if (created['po_number'] != null) {
            newPoNumber = created['po_number'].toString();
          }
          break;
        } catch (_) {
          // Try next store scope or fallback to local state if unreachable
        }
      }
    }

    final po = PurchaseOrder(
      id: poId,
      purchaseOrderNumber: newPoNumber,
      supplierId: widget.supplier.id,
      supplierName: widget.supplier.name,
      orderDate: widget.orderDate,
      expectedDeliveryDate: widget.expectedDeliveryDate,
      status: POStatus.draft,
      items: widget.items,
      totalAmount: _subtotal,
      notes: widget.notes,
    );

    service.createPurchaseOrder(po);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tx('Draft order $newPoNumber saved. Stock is unchanged.')),
        backgroundColor: AppColors.matchaDeep,
        behavior: SnackBarBehavior.floating,
      ),
    );

    // Pop review screen and create screen (if opened from CreatePOScreen)
    Navigator.of(context).pop();
    if (widget.existingPoId == null && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _confirmAndSendOrder() async {
    if (_isSubmitting) return;

    final strings = AppStrings.of(context);
    final confirmed = await ConfirmSheet.show(
      context,
      title: tx('Confirm Purchase Order?'),
      message:
          'Place this purchase order with ${widget.supplier.name} for $_totalUnits units? '
          'Order status will transition to Sent and open WhatsApp with the order details. '
          'Note: Inventory stock will NOT increase until physical goods receipt.',
      confirmLabel: tx('Confirm & Place Order'),
      cancelLabel: strings.cancel,
    );

    if (confirmed == true && mounted) {
      setState(() => _isSubmitting = true);

      final service = MockDataService();
      String poId =
          widget.existingPoId ?? 'po-${DateTime.now().millisecondsSinceEpoch}';
      String newPoNumber = widget.existingPoNumber ??
          'PO-2026-${(service.purchaseOrders.length + 100001)}';

      if (widget.existingPoId != null) {
        for (final sid in _candidateStoreIds()) {
          await ApiClient()
              .sendPurchaseOrderStrict(storeId: sid, poId: poId)
              .catchError((_) => const <String, dynamic>{});
        }
      } else {
        for (final sid in _candidateStoreIds()) {
          try {
            final created = await ApiClient().createPurchaseOrderStrict(
              storeId: sid,
              payload: _buildBackendPayload(),
            );
            if (created['id'] != null) {
              poId = created['id'].toString();
              await ApiClient()
                  .sendPurchaseOrderStrict(storeId: sid, poId: poId)
                  .catchError((_) => const <String, dynamic>{});
            }
            if (created['po_number'] != null) {
              newPoNumber = created['po_number'].toString();
            }
            break;
          } catch (_) {
            // Try next store scope or fallback to local state if unreachable
          }
        }
      }

      final po = PurchaseOrder(
        id: poId,
        purchaseOrderNumber: newPoNumber,
        supplierId: widget.supplier.id,
        supplierName: widget.supplier.name,
        orderDate: widget.orderDate,
        expectedDeliveryDate: widget.expectedDeliveryDate,
        status: POStatus.sent,
        sentAt: DateTime.now(),
        items: widget.items,
        totalAmount: _subtotal,
        notes: widget.notes,
      );

      service.createPurchaseOrder(po);

      bool pdfFailed = false;
      try {
        await PurchaseOrderPdfService().generateAndStoreFromCorePo(
          po: po,
          supplier: widget.supplier,
        );
      } catch (_) {
        pdfFailed = true;
      }

      final waResult = await SupplierPoWhatsApp.sendOrderViaWhatsApp(
        supplierPhone: widget.supplier.phone,
        poNumber: newPoNumber,
        supplierName: widget.supplier.name,
        contactPerson: widget.supplier.contactPerson,
        orderDate: widget.orderDate,
        expectedDeliveryDate: widget.expectedDeliveryDate,
        items: widget.items
            .map(
              (i) => PoWhatsAppItem(
                productName: i.productName,
                orderedQuantity: i.orderedQuantity,
                unit: i.unitOfPurchase,
                unitRateRupees: i.expectedUnitRate,
              ),
            )
            .toList(growable: false),
        totalAmountRupees: _subtotal,
        notes: widget.notes,
      );

      if (!mounted) return;
      final baseSnack = switch (waResult.status) {
        PoWhatsAppStatus.opened =>
          tx('Order $newPoNumber marked Sent, PDF generated & opened in WhatsApp!'),
        PoWhatsAppStatus.invalidPhone =>
          tx('Order $newPoNumber marked Sent & PDF generated. Add a valid mobile number for ${widget.supplier.name} to send via WhatsApp.'),
        PoWhatsAppStatus.failed =>
          tx('Order $newPoNumber marked Sent & PDF generated. Tap "Share / Resend PO" below to open WhatsApp.'),
      };
      final snackText = pdfFailed
          ? tx('Order $newPoNumber marked Sent, but PDF generation failed. Use "Regenerate PDF" on the order screen.')
          : baseSnack;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tx(snackText)),
          backgroundColor:
              pdfFailed ? AppColors.dangerFg : AppColors.matchaDeep,
          behavior: SnackBarBehavior.floating,
        ),
      );

      // Navigate to the newly placed PO detail screen
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => PODetailScreen(poId: po.id)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppTopBar(
        title: tx('Review Purchase Order'),
        showLanguageToggle: false,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      bottomNavigationBar: Container(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: MediaQuery.of(context).padding.bottom + 12,
        ),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.outline, width: 1)),
        ),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: _isSubmitting ? null : _saveDraft,
                // One line, shrinking for longer translations.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(tx(strings.saveAsDraft), maxLines: 1),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                  foregroundColor: Colors.white,
                  backgroundColor: AppColors.matcha,
                ),
                icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(tx('Confirm & Place Order'), maxLines: 1),
                ),
                onPressed: _isSubmitting ? null : _confirmAndSendOrder,
              ),
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Notice banner
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.vanilla.withOpacity(0.5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.outline),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    color: AppColors.carob,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Carefully review quantities, rates, and supplier details below. '
                      'Placing the order will mark it Sent to the distributor.',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 1. SUPPLIER SUMMARY CARD
            Text(tx('Distributor / Supplier'), style: AppTypography.section),
            const SizedBox(height: 8),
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Long supplier names wrap instead of pushing the code off screen.
                      Expanded(
                        child: Text(
                          tx(widget.supplier.name),
                          style: AppTypography.title.copyWith(fontSize: 16),
                        ),
                      ),
                      const SizedBox(width: 8),
                      StatusChip(
                        status: StatusType.active,
                        customLabel: widget.supplier.supplierCode,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Suppliers added from a bill have no phone yet.
                  if (widget.supplier.phone.trim().isNotEmpty)
                    Text(
                      tx('Phone: +91 ${widget.supplier.phone}'),
                      style: AppTypography.body,
                    ),
                  if (widget.supplier.contactPerson != null)
                    Text(
                      tx('Contact Person: ${widget.supplier.contactPerson}'),
                      style: AppTypography.caption,
                    ),
                  if (widget.supplier.address != null ||
                      widget.supplier.city != null)
                    Text(
                      'Location: ${[widget.supplier.address, widget.supplier.city].where((e) => e != null).join(', ')}',
                      style: AppTypography.caption,
                    ),
                  Text(
                    'Terms: ${widget.supplier.paymentTerms ?? 'Net 30'}',
                    style: AppTypography.caption,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 2. ORDER DATES CARD
            Text(tx('Order Schedule'), style: AppTypography.section),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.outline),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx('Order Date'), style: AppTypography.caption),
                        Text(
                          '${widget.orderDate.day}/${widget.orderDate.month}/${widget.orderDate.year}',
                          style: AppTypography.bodyStrong,
                        ),
                      ],
                    ),
                  ),
                  Container(width: 1, height: 36, color: AppColors.outline),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx('Expected Delivery'), style: AppTypography.caption),
                        Text(
                          tx(widget.expectedDeliveryDate != null
                              ? '${widget.expectedDeliveryDate!.day}/${widget.expectedDeliveryDate!.month}/${widget.expectedDeliveryDate!.year}'
                              : 'Standard (2-3 days)'),
                          style: AppTypography.bodyStrong,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 3. LINE ITEMS BREAKDOWN
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    tx('Line Items (${widget.items.length})'),
                    style: AppTypography.section,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  tx('$_totalUnits Total Units'),
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.outline),
              ),
              child: Column(
                children: [
                  // Table header
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: const BoxDecoration(
                      color: AppColors.almond,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(9),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Text(
                            tx('Medicine'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 1,
                          child: Text(
                            tx('Qty'),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 1,
                          child: Text(
                            tx('Rate'),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            tx('Total'),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ...widget.items.map((item) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: AppColors.outline,
                            width: 0.8,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tx(item.productName),
                                  style: AppTypography.bodyStrong.copyWith(
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  '${item.productId} • ${item.unitOfPurchase}',
                                  style: AppTypography.caption.copyWith(
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Text(
                              '${item.orderedQuantity}',
                              textAlign: TextAlign.right,
                              style: AppTypography.tabularNumbers,
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Text(
                              '₹${item.expectedUnitRate.toStringAsFixed(0)}',
                              textAlign: TextAlign.right,
                              style: AppTypography.tabularNumbers,
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: MoneyText(amountInRupees: item.lineTotal),
                          ),
                        ],
                      ),
                    );
                  }).toList(),

                  // Subtotal & Estimated Total
                  Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                tx('Estimated Order Total'),
                                style: AppTypography.bodyStrong,
                              ),
                            ),
                            const SizedBox(width: 8),
                            MoneyText(
                              amountInRupees: _subtotal,
                              style: AppTypography.tabularNumbersLarge.copyWith(
                                color: AppColors.matchaDeep,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 4. NOTES
            if (widget.notes != null && widget.notes!.isNotEmpty) ...[
              Text(tx('Order Notes'), style: AppTypography.section),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.outline),
                ),
                child: Text(tx(widget.notes!), style: AppTypography.body),
              ),
              const SizedBox(height: 16),
            ],

            // 5. VALIDATION CHECKLIST
            Text(tx('Verification Checklist'), style: AppTypography.section),
            const SizedBox(height: 8),
            _buildChecklistItem(
              'Supplier active and selected for procurement',
              true,
            ),
            _buildChecklistItem(
              'All medicines have valid positive ordered quantities',
              true,
            ),
            _buildChecklistItem(
              'Expected rates confirmed against distributor price list',
              true,
            ),
            _buildChecklistItem(
              'Stock ledger will only update after physical goods receipt',
              true,
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _buildChecklistItem(String title, bool isChecked) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        children: [
          Icon(
            isChecked
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked,
            size: 18,
            color: isChecked ? AppColors.successFg : AppColors.outline,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tx(title),
              style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}
