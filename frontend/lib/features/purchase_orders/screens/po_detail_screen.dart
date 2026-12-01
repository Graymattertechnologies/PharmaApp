import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/models/purchase_order.dart';
import '../../../core/models/supplier.dart';
import '../../../core/models/goods_receipt.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/services/po_pdf_service.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/app_top_bar.dart';
import '../../../core/ui/status_chip.dart';
import '../../../core/ui/money_text.dart';
import '../../../core/ui/progress_bar_segmented.dart';
import '../../../core/ui/confirm_sheet.dart';
import '../../../core/utils/po_whatsapp_launcher.dart';
import '../widgets/po_pdf_preview_dialog.dart';
import 'goods_receipt_flow_screen.dart';
import 'order_tracking_timeline_screen.dart';
import 'po_review_screen.dart';
import '../../suppliers/screens/supplier_detail_screen.dart';

/// S6: PURCHASE ORDER DETAIL AND TRACKING SCREEN - Section 10.4.3
class PODetailScreen extends StatelessWidget {
  final String poId;

  const PODetailScreen({super.key, required this.poId});

  Supplier? _resolveSupplier(MockDataService service, PurchaseOrder po) {
    for (final s in service.suppliers) {
      if (s.id == po.supplierId) return s;
    }
    final targetName = po.supplierName.trim().toLowerCase();
    if (targetName.isNotEmpty) {
      for (final s in service.suppliers) {
        if (s.name.trim().toLowerCase() == targetName) return s;
      }
    }
    return null;
  }

  Future<void> _shareOrderOnWhatsApp(
    BuildContext context,
    MockDataService service,
    PurchaseOrder po, {
    required bool autoTriggeredOnSend,
  }) async {
    final supplier = _resolveSupplier(service, po);
    final result = await SupplierPoWhatsApp.sendOrderViaWhatsApp(
      supplierPhone: supplier?.phone,
      poNumber: po.purchaseOrderNumber,
      supplierName: po.supplierName,
      contactPerson: supplier?.contactPerson,
      orderDate: po.orderDate,
      expectedDeliveryDate: po.expectedDeliveryDate,
      items: po.items
          .map(
            (i) => PoWhatsAppItem(
              productName: i.productName,
              orderedQuantity: i.orderedQuantity,
              unit: i.unitOfPurchase,
              unitRateRupees: i.expectedUnitRate,
            ),
          )
          .toList(growable: false),
      totalAmountRupees: po.totalAmount,
      notes: po.notes,
    );

    if (!context.mounted) return;

    final message = switch (result.status) {
      PoWhatsAppStatus.opened => autoTriggeredOnSend
          ? 'Order ${po.purchaseOrderNumber} marked Sent & opened in WhatsApp!'
          : 'Opening WhatsApp for ${po.supplierName}...',
      PoWhatsAppStatus.invalidPhone => autoTriggeredOnSend
          ? 'Order ${po.purchaseOrderNumber} marked Sent. Add a valid mobile number for ${po.supplierName} to send via WhatsApp.'
          : 'No valid mobile number on file for ${po.supplierName}. Update supplier details first.',
      PoWhatsAppStatus.failed => autoTriggeredOnSend
          ? 'Order ${po.purchaseOrderNumber} marked Sent. Tap "Share / Resend PO" below to open WhatsApp.'
          : 'Could not open WhatsApp on this device.',
    };

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: result.status == PoWhatsAppStatus.opened ||
                autoTriggeredOnSend
            ? AppColors.matchaDeep
            : AppColors.dangerFg,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<GeneratedPoPdf?> _ensurePoPdf(
    BuildContext context,
    MockDataService service,
    PurchaseOrder po, {
    bool forceRegenerate = false,
    bool showErrorSnackBar = true,
  }) async {
    try {
      final supplier = _resolveSupplier(service, po);
      return await PurchaseOrderPdfService().generateAndStoreFromCorePo(
        po: po,
        supplier: supplier,
        forceRegenerate: forceRegenerate,
      );
    } catch (error) {
      if (showErrorSnackBar && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not generate Purchase Order PDF: $error'),
            backgroundColor: AppColors.dangerFg,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return null;
    }
  }

  Future<void> _handlePreviewPdf(
    BuildContext context,
    MockDataService service,
    PurchaseOrder po,
  ) async {
    final pdf = await _ensurePoPdf(context, service, po);
    if (pdf == null || !context.mounted) return;

    await PoPdfPreviewDialog.show(
      context,
      pdf: pdf,
      onDownload: (current) => _handleDownloadExistingPdf(context, current),
      onRegenerate: () async {
        final next = await _ensurePoPdf(
          context,
          service,
          po,
          forceRegenerate: true,
        );
        if (next != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Regenerated ${next.fileName} from saved order.'),
              backgroundColor: AppColors.matchaDeep,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return next;
      },
    );
  }

  Future<void> _handleDownloadExistingPdf(
    BuildContext context,
    GeneratedPoPdf pdf,
  ) async {
    try {
      final savedName = await PurchaseOrderPdfService().downloadPdf(pdf);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Downloaded $savedName'),
          backgroundColor: AppColors.matchaDeep,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to download ${pdf.fileName}: $error'),
          backgroundColor: AppColors.dangerFg,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleDownloadPdf(
    BuildContext context,
    MockDataService service,
    PurchaseOrder po,
  ) async {
    final pdf = await _ensurePoPdf(context, service, po);
    if (pdf == null || !context.mounted) return;
    await _handleDownloadExistingPdf(context, pdf);
  }

  Future<void> _handleRegeneratePdf(
    BuildContext context,
    MockDataService service,
    PurchaseOrder po,
  ) async {
    final pdf = await _ensurePoPdf(
      context,
      service,
      po,
      forceRegenerate: true,
    );
    if (pdf == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Regenerated ${pdf.fileName} from saved order.'),
        backgroundColor: AppColors.matchaDeep,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildPdfActionsCard(
    BuildContext context,
    MockDataService service,
    PurchaseOrderPdfService pdfService,
    PurchaseOrder po,
  ) {
    final cached = pdfService.getCachedPdf(po.id);
    final fileName =
        cached?.fileName ?? PurchaseOrderPdfService.buildFileName(po.purchaseOrderNumber);
    final subtitle = cached != null
        ? 'A4 Official Document · ${cached.pageCount} ${cached.pageCount == 1 ? 'page' : 'pages'} · ${(cached.bytes.length / 1024).toStringAsFixed(1)} KB'
        : 'A4 Official Document · Ready from saved order';

    return Container(
      key: const Key('po_pdf_actions_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.outline, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.matcha.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.picture_as_pdf_rounded,
                  color: AppColors.matchaDeep,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyStrong,
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('po_pdf_preview_btn'),
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('Preview PDF'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.matchaDeep,
                  side: const BorderSide(color: AppColors.matchaDeep),
                ),
                onPressed: () => _handlePreviewPdf(context, service, po),
              ),
              ElevatedButton.icon(
                key: const Key('po_pdf_download_btn'),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text('Download PDF'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.matchaDeep,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => _handleDownloadPdf(context, service, po),
              ),
              TextButton.icon(
                key: const Key('po_pdf_regenerate_btn'),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Regenerate PDF'),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.inkSoft,
                ),
                onPressed: () => _handleRegeneratePdf(context, service, po),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final service = MockDataService();
    final pdfService = PurchaseOrderPdfService();

    return AnimatedBuilder(
      animation: Listenable.merge([service, pdfService]),
      builder: (context, _) {
        final po = service.purchaseOrders.firstWhere(
          (p) => p.id == poId,
          orElse: () => PurchaseOrder(
            id: '',
            purchaseOrderNumber: 'Not Found',
            supplierId: '',
            supplierName: '',
            orderDate: DateTime.now(),
            status: POStatus.cancelled,
            items: [],
            totalAmount: 0.0,
          ),
        );

        final canReceive =
            po.status == POStatus.sent ||
            po.status == POStatus.partiallyReceived;
        final canSend = po.status == POStatus.draft;
        final canShareWhatsApp =
            po.status == POStatus.sent ||
            po.status == POStatus.partiallyReceived;
        final canCancel =
            po.status == POStatus.draft ||
            po.status == POStatus.sent ||
            po.status == POStatus.partiallyReceived;

        return Scaffold(
          backgroundColor: AppColors.canvas,
          appBar: AppTopBar(
            title: po.purchaseOrderNumber,
            showLanguageToggle: false,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.timeline_rounded),
                tooltip: strings.viewTimeline,
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => OrderTrackingTimelineScreen(poId: po.id),
                    ),
                  );
                },
              ),
            ],
          ),
          bottomNavigationBar: (canReceive || canSend)
              ? Container(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 12,
                    bottom: MediaQuery.of(context).padding.bottom + 12,
                  ),
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(
                      top: BorderSide(color: AppColors.outline, width: 1),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (canShareWhatsApp) ...[
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            key: const Key('po_detail_share_whatsapp_btn'),
                            icon: const Icon(Icons.chat_outlined, size: 18),
                            label: const Text('Share / Resend PO'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.matchaDeep,
                              side: const BorderSide(
                                color: AppColors.matchaDeep,
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                            onPressed: () => _shareOrderOnWhatsApp(
                              context,
                              service,
                              po,
                              autoTriggeredOnSend: false,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          if (canCancel) ...[
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.dangerFg,
                                side: const BorderSide(
                                  color: AppColors.dangerFg,
                                  width: 1,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                              ),
                              child: Text(strings.cancelOrder),
                              onPressed: () async {
                                final confirmed = await ConfirmSheet.show(
                                  context,
                                  title: strings.cancelOrder,
                                  message: po.status ==
                                          POStatus.partiallyReceived
                                      ? 'Cancelling this partially received order stops remaining deliveries. Any stock already received from GRNs remains in inventory.'
                                      : 'Are you sure you want to cancel this order? This action is permanent.',
                                  isDestructive: true,
                                  confirmLabel: strings.cancelOrder,
                                  cancelLabel: strings.cancel,
                                );
                                if (confirmed == true) {
                                  service.cancelOrder(
                                    po.id,
                                    'Cancelled by user',
                                  );
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                          if (canSend) ...[
                            Expanded(
                              child: OutlinedButton(
                                child: Text(strings.reviewOrder),
                                onPressed: () {
                                  final supplier =
                                      _resolveSupplier(service, po) ??
                                          Supplier(
                                            id: po.supplierId,
                                            supplierCode: 'SUP-000000',
                                            name: po.supplierName,
                                            phone: '',
                                          );
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => POReviewScreen(
                                        supplier: supplier,
                                        items: po.items,
                                        orderDate: po.orderDate,
                                        expectedDeliveryDate:
                                            po.expectedDeliveryDate,
                                        notes: po.notes,
                                        existingPoId: po.id,
                                        existingPoNumber:
                                            po.purchaseOrderNumber,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton(
                                child: Text(strings.sendOrder),
                                onPressed: () async {
                                  final confirmed = await ConfirmSheet.show(
                                    context,
                                    title: strings.sendOrder,
                                    message:
                                        'Mark this purchase order as Sent to ${po.supplierName} and open WhatsApp with the order details? Once sent, items cannot be edited.',
                                    confirmLabel: strings.sendOrder,
                                  );
                                  if (confirmed == true) {
                                    service.markOrderAsSent(po.id);
                                    final updatedPo = service.purchaseOrders
                                        .firstWhere(
                                          (p) => p.id == po.id,
                                          orElse: () => po.copyWith(
                                            status: POStatus.sent,
                                            sentAt: DateTime.now(),
                                          ),
                                        );
                                    bool pdfFailed = false;
                                    try {
                                      await PurchaseOrderPdfService()
                                          .generateAndStoreFromCorePo(
                                            po: updatedPo,
                                            supplier: _resolveSupplier(
                                              service,
                                              updatedPo,
                                            ),
                                          );
                                    } catch (_) {
                                      pdfFailed = true;
                                    }
                                    if (context.mounted) {
                                      await _shareOrderOnWhatsApp(
                                        context,
                                        service,
                                        updatedPo,
                                        autoTriggeredOnSend: true,
                                      );
                                      if (pdfFailed && context.mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Order marked Sent, but PDF generation failed. Tap "Regenerate PDF" on this screen.',
                                            ),
                                            backgroundColor: AppColors.dangerFg,
                                            behavior: SnackBarBehavior.floating,
                                          ),
                                        );
                                      }
                                    }
                                  }
                                },
                              ),
                            ),
                          ],
                          if (canReceive)
                            Expanded(
                              child: ElevatedButton.icon(
                                icon: const Icon(
                                  Icons.inventory_2_outlined,
                                  size: 18,
                                ),
                                label: Text(strings.recordGoodsReceipt),
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => GoodsReceiptFlowScreen(
                                        purchaseOrder: po,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                )
              : null,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. ORDER SUMMARY CARD
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.outline, width: 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            po.purchaseOrderNumber,
                            style: AppTypography.title.copyWith(fontSize: 18),
                          ),
                          StatusChip(status: _mapPOStatus(po.status)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SupplierDetailScreen(
                                supplierId: po.supplierId,
                              ),
                            ),
                          );
                        },
                        child: Row(
                          children: [
                            const Icon(
                              Icons.storefront_rounded,
                              size: 16,
                              color: AppColors.matchaDeep,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                po.supplierName,
                                style: AppTypography.bodyStrong.copyWith(
                                  color: AppColors.matchaDeep,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 12,
                              color: AppColors.matchaDeep,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Ordered on: ${po.orderDate.day}/${po.orderDate.month}/${po.orderDate.year}',
                        style: AppTypography.caption,
                      ),
                      if (po.expectedDeliveryDate != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Expected Delivery: ${po.expectedDeliveryDate!.day}/${po.expectedDeliveryDate!.month}/${po.expectedDeliveryDate!.year}',
                          style: AppTypography.caption.copyWith(
                            color: AppColors.carob,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (po.sentAt != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Sent on: ${po.sentAt!.day}/${po.sentAt!.month}/${po.sentAt!.year}',
                          style: AppTypography.caption.copyWith(
                            color: AppColors.matchaDeep,
                          ),
                        ),
                      ],
                      if (po.cancelledAt != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Cancelled: ${po.cancelReason ?? 'No reason stated'}',
                          style: AppTypography.caption.copyWith(
                            color: AppColors.dangerFg,
                          ),
                        ),
                      ],
                      const Divider(height: 20),
                      ProgressBarSegmented(
                        received: po.totalReceivedQuantity,
                        ordered: po.totalOrderedQuantity,
                        unit: 'units',
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.timeline_rounded, size: 16),
                          label: Text(strings.viewTimeline),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    OrderTrackingTimelineScreen(poId: po.id),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                if (po.status == POStatus.sent ||
                    po.status == POStatus.partiallyReceived ||
                    po.status == POStatus.received) ...[
                  const SizedBox(height: 16),
                  _buildPdfActionsCard(context, service, pdfService, po),
                ],
                const SizedBox(height: 20),

                // 2. LINE ITEMS TABLE
                Text(
                  'Line Items (${po.items.length})',
                  style: AppTypography.section,
                ),
                const SizedBox(height: 8),

                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.outline, width: 1),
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
                        child: const Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Text(
                                'Medicine',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 1,
                              child: Text(
                                'Ord',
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
                                'Rec',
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
                                'Rem',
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
                                'Total',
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
                      ...po.items.map((item) {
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
                                      item.productName,
                                      style: AppTypography.bodyStrong.copyWith(
                                        fontSize: 13,
                                      ),
                                    ),
                                    Text(
                                      '${item.productId} • ₹${item.expectedUnitRate.toStringAsFixed(2)}/${item.unitOfPurchase}',
                                      style: AppTypography.caption.copyWith(
                                        fontSize: 11,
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
                                  '${item.receivedQuantity}',
                                  textAlign: TextAlign.right,
                                  style: AppTypography.tabularNumbers.copyWith(
                                    color: AppColors.successFg,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 1,
                                child: Text(
                                  '${item.remainingQuantity}',
                                  textAlign: TextAlign.right,
                                  style: AppTypography.tabularNumbers.copyWith(
                                    color: item.remainingQuantity > 0
                                        ? AppColors.warningFg
                                        : AppColors.inkSoft,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: MoneyText(
                                  amountInRupees: item.lineTotal,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      // Total row
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Order Total',
                              style: AppTypography.bodyStrong,
                            ),
                            MoneyText(
                              amountInRupees: po.totalAmount,
                              style: AppTypography.tabularNumbersLarge.copyWith(
                                color: AppColors.matchaDeep,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // 3. GOODS RECEIPT HISTORY (GRNs)
                Text(
                  '${strings.receiptHistory} (${po.receipts.length})',
                  style: AppTypography.section,
                ),
                const SizedBox(height: 8),

                if (po.receipts.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.outline, width: 1),
                    ),
                    child: Center(
                      child: Text(
                        'No goods receipts recorded yet',
                        style: AppTypography.caption,
                      ),
                    ),
                  )
                else
                  ...po.receipts.map((grn) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.outline, width: 1),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                grn.receiptNumber,
                                style: AppTypography.bodyStrong,
                              ),
                              StatusChip(
                                status:
                                    grn.inventoryPostingStatus ==
                                        InventoryPostingStatus.posted
                                    ? StatusType.posted
                                    : (grn.inventoryPostingStatus ==
                                              InventoryPostingStatus.pending
                                          ? StatusType.pending
                                          : StatusType.failed),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Received: ${grn.receivedAt.day}/${grn.receivedAt.month}/${grn.receivedAt.year} • Accepted ${grn.totalAcceptedQuantity} units',
                            style: AppTypography.caption,
                          ),
                          if (grn.notes != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Note: ${grn.notes}',
                              style: AppTypography.caption,
                            ),
                          ],
                        ],
                      ),
                    );
                  }).toList(),

                const SizedBox(height: 40),
              ],
            ),
          ),
        );
      },
    );
  }

  StatusType _mapPOStatus(POStatus status) {
    switch (status) {
      case POStatus.draft:
        return StatusType.draft;
      case POStatus.sent:
        return StatusType.sent;
      case POStatus.partiallyReceived:
        return StatusType.partiallyReceived;
      case POStatus.received:
        return StatusType.received;
      case POStatus.cancelled:
        return StatusType.cancelled;
    }
  }
}
