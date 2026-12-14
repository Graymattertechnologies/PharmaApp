import 'package:flutter/material.dart';


import '../../../core/services/po_pdf_service.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/utils/po_whatsapp_launcher.dart';
import '../../../features/purchase_orders/widgets/po_pdf_preview_dialog.dart';
import '../models/purchase_order.dart';
import '../models/supplier.dart';
import '../providers/supplier_po_provider.dart';
import '../services/supplier_po_service.dart';
import '../widgets/add_item_dialog.dart';
import '../widgets/po_line_item_card.dart';
import '../widgets/po_status_badge.dart';
import 'create_po_screen.dart';
import 'goods_receipt_flow_screen.dart';
import 'order_tracking_timeline_screen.dart';
import '../../../l10n/catalog.dart';

class PODetailScreen extends StatefulWidget {
  final String poId;

  const PODetailScreen({super.key, required this.poId});

  @override
  State<PODetailScreen> createState() => _PODetailScreenState();
}

class _PODetailScreenState extends State<PODetailScreen> {
  final SupplierPOProvider _provider = SupplierPOProvider();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadDetails();
      }
    });
  }

  Future<void> _loadDetails() async {
    setState(() => _isLoading = true);
    await _provider.selectPurchaseOrder(widget.poId);
    if (mounted) setState(() => _isLoading = false);
  }

  Future<GeneratedPoPdf?> _ensureModulePoPdf(
    PurchaseOrder po, {
    bool forceRegenerate = false,
  }) async {
    try {
      Supplier? supplier;
      for (final s in _provider.suppliers) {
        if (s.id == po.supplierId) {
          supplier = s;
          break;
        }
      }
      if (supplier == null && po.supplierId.isNotEmpty) {
        try {
          supplier = await SupplierPOService().getSupplier(po.supplierId);
        } catch (_) {}
      }

      final pharmacy = await PurchaseOrderPdfService().resolvePharmacyProfile();
      final addrParts = [
        if (supplier?.address != null && supplier!.address!.trim().isNotEmpty)
          supplier.address!.trim(),
        if (supplier?.city != null && supplier!.city!.trim().isNotEmpty)
          supplier.city!.trim(),
      ];

      return await PurchaseOrderPdfService().generateAndStore(
        PoPdfDocumentData(
          poId: po.id,
          poNumber: po.poNumber,
          statusLabel: po.status.label,
          orderDate: po.createdAt ?? DateTime.now(),
          sentAt: po.sentAt,
          pharmacy: pharmacy,
          supplierName: po.supplierName,
          supplierCode: supplier?.code,
          supplierContactPerson: supplier?.contactPerson,
          supplierPhone: supplier?.phone,
          supplierEmail: supplier?.email,
          supplierAddress: addrParts.isEmpty ? null : addrParts.join(', '),
          supplierGstNumber: supplier?.gstNumber,
          paymentTerms: supplier?.paymentTerms,
          items: [
            for (var i = 0; i < po.items.length; i++)
              PoPdfLineItemData(
                serialNumber: i + 1,
                productName: po.items[i].productName,
                productCode: po.items[i].productId,
                orderedQuantity: po.items[i].orderedQuantity,
                unit: po.items[i].unit,
                unitRateRupees: po.items[i].unitRateRupees,
                lineTotalRupees: po.items[i].lineTotalRupees,
              ),
          ],
          subtotalRupees: po.estimatedTotalRupees,
          grandTotalRupees: po.estimatedTotalRupees,
          notes: po.notes,
        ),
        forceRegenerate: forceRegenerate,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tx('Could not generate Purchase Order PDF: $error')),
            backgroundColor: AppColors.crimson,
          ),
        );
      }
      return null;
    }
  }

  Future<void> _shareViaWhatsApp(
    PurchaseOrder po, {
    required bool autoTriggeredOnSend,
  }) async {
    Supplier? supplier;
    for (final s in _provider.suppliers) {
      if (s.id == po.supplierId) {
        supplier = s;
        break;
      }
    }
    if (supplier == null && po.supplierId.isNotEmpty) {
      try {
        supplier = await SupplierPOService().getSupplier(po.supplierId);
      } catch (_) {}
    }

    final result = await SupplierPoWhatsApp.sendOrderViaWhatsApp(
      supplierPhone: supplier?.phone,
      poNumber: po.poNumber,
      supplierName: po.supplierName,
      contactPerson: supplier?.contactPerson,
      orderDate: po.createdAt,
      items: po.items
          .map(
            (i) => PoWhatsAppItem(
              productName: i.productName,
              orderedQuantity: i.orderedQuantity,
              unit: i.unit,
              unitRateRupees: i.unitRateRupees,
            ),
          )
          .toList(growable: false),
      totalAmountRupees: po.estimatedTotalRupees,
      notes: po.notes,
    );

    if (!mounted) return;
    final msg = switch (result.status) {
      PoWhatsAppStatus.opened => autoTriggeredOnSend
          ? tx('Purchase order ${po.poNumber} sent & opened in WhatsApp!')
          : tx('Opening WhatsApp for ${po.supplierName}...'),
      PoWhatsAppStatus.invalidPhone => autoTriggeredOnSend
          ? tx('Purchase order ${po.poNumber} marked Sent. Add a valid mobile number for ${po.supplierName} to send via WhatsApp.')
          : tx('No valid mobile number on file for ${po.supplierName}.'),
      PoWhatsAppStatus.failed => autoTriggeredOnSend
          ? tx('Purchase order ${po.poNumber} marked Sent. Tap "Share / Resend PO" below to open WhatsApp.')
          : 'Could not open WhatsApp on this device.',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tx(msg)),
        backgroundColor:
            result.status == PoWhatsAppStatus.opened || autoTriggeredOnSend
                ? AppColors.matchaDeep
                : AppColors.crimson,
      ),
    );
  }

  void _handleSend() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Send Purchase Order?')),
        content: Text(
          tx('Transitioning to SENT opens WhatsApp with the order details for the supplier and enables recording physical goods receipts upon delivery.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tx('Cancel'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.matchaDeep, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tx('Send Order')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await _provider.sendPurchaseOrder(widget.poId);
      if (mounted) {
        if (success && _provider.selectedPO != null) {
          await _ensureModulePoPdf(_provider.selectedPO!);
          if (!mounted) return;
          await _shareViaWhatsApp(
            _provider.selectedPO!,
            autoTriggeredOnSend: true,
          );
          if (mounted) setState(() {});
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tx(_provider.errorMessage ?? 'Failed to send')),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
      }
    }
  }

  void _handleCancel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Cancel Purchase Order?')),
        content: Text(
          tx('Are you sure you want to cancel this purchase order? This action cannot be undone.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tx('Keep Order'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.crimson, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tx('Cancel Order')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await _provider.cancelPurchaseOrder(widget.poId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tx(success ? 'Purchase order cancelled.' : (_provider.errorMessage ?? 'Failed to cancel'))),
            backgroundColor: success ? AppColors.inkSoft : AppColors.crimson,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final po = _provider.selectedPO;

    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: AppBar(title: Text(tx('Purchase Order Details'))),
        body: const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep)),
      );
    }

    if (po == null) {
      return Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: AppBar(title: Text(tx('Purchase Order Details'))),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 48, color: AppColors.crimson),
              const SizedBox(height: 12),
              Text(tx('Purchase order not found')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: () => Navigator.of(context).pop(), child: Text(tx('Back'))),
            ],
          ),
        ),
      );
    }

    final dateStr = po.createdAt != null
        ? '${po.createdAt!.day.toString().padLeft(2, '0')}/${po.createdAt!.month.toString().padLeft(2, '0')}/${po.createdAt!.year}'
        : 'N/A';

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(tx(po.poNumber)),
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.timeline_rounded),
            tooltip: tx('Audit Timeline'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => OrderTrackingTimelineScreen(po: po),
                ),
              );
            },
          ),
          if (po.canEdit)
            IconButton(
              icon: const Icon(Icons.edit_rounded),
              tooltip: tx('Edit PO'),
              onPressed: () async {
                final changed = await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => CreatePOScreen(editPO: po)),
                );
                if (changed == true) _loadDetails();
              },
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Status & Order Info Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.outline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(tx(po.poNumber), style: AppTypography.screenTitle.copyWith(fontSize: 18)),
                      POStatusBadge(status: po.status),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.storefront_rounded, size: 18, color: AppColors.matchaDeep),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tx(po.supplierName),
                          style: AppTypography.bodyStrong.copyWith(fontSize: 15),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tx('Created on $dateStr • ${po.items.length} line items'),
                    style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                  ),
                  if (po.sentAt != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Sent on ${po.sentAt!.day}/${po.sentAt!.month}/${po.sentAt!.year} at ${po.sentAt!.hour}:${po.sentAt!.minute.toString().padLeft(2, '0')}',
                      style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                    ),
                  ],
                  const SizedBox(height: 14),

                  // Fulfillment progress
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(tx('Fulfillment Progress'), style: AppTypography.caption.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        tx('${po.totalReceivedUnits} / ${po.totalOrderedUnits} units (${(po.progressPercentage * 100).toInt()}%)'),
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w700,
                          color: po.isFulfilled ? AppColors.matchaDeep : AppColors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: po.progressPercentage,
                      backgroundColor: AppColors.outline,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        po.isFulfilled ? AppColors.matchaDeep : Colors.blue.shade600,
                      ),
                      minHeight: 8,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Order Total summary strip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.matcha.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.matcha.withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(tx('Estimated Order Total:'), style: TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    '₹${po.estimatedTotalRupees.toStringAsFixed(2)}',
                    style: const TextStyle(
                      color: AppColors.matchaDeep,
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Line items header & list
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(tx('Line Items (${po.items.length})'), style: AppTypography.section),
                if (po.canEdit)
                  TextButton.icon(
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(tx('Add Item')),
                    style: TextButton.styleFrom(foregroundColor: AppColors.matchaDeep),
                    onPressed: () {
                      AddItemDialog.show(
                        context,
                        onSave: (newItem) async {
                          await _provider.addLineItem(po.id, newItem);
                        },
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),

            ...po.items.asMap().entries.map((entry) {
              final idx = entry.key;
              final it = entry.value;
              return POLineItemCard(
                item: it,
                isEditable: po.canEdit,
                onEdit: po.canEdit
                    ? () {
                        AddItemDialog.show(
                          context,
                          initialItem: it,
                          onSave: (updItem) async {
                            await _provider.updateLineItem(po.id, idx, updItem);
                          },
                        );
                      }
                    : null,
                onDelete: po.canEdit && po.items.length > 1
                    ? () async {
                        await _provider.removeLineItem(po.id, idx);
                      }
                    : null,
              );
            }),

            // Notes
            if (po.notes != null && po.notes!.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(tx('Notes'), style: AppTypography.section),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.outline),
                ),
                child: Text(tx(po.notes!), style: AppTypography.body),
              ),
            ],

            // Goods Receipts Section
            if (_provider.currentReceipts.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(tx('Goods Receipts Notes (${_provider.currentReceipts.length})'), style: AppTypography.section),
              const SizedBox(height: 8),
              ..._provider.currentReceipts.map((gr) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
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
                          Text(tx(gr.receiptNumber), style: AppTypography.bodyStrong),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppColors.matcha.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(tx('Received In Stock'),
                                style: TextStyle(fontSize: 11, color: AppColors.matchaDeep, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Verified by: ${gr.verifiedBy}${gr.invoiceNumber != null ? ' • Inv #${gr.invoiceNumber}' : ''}',
                        style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                      ),
                      const SizedBox(height: 6),
                      ...gr.itemsReceived.map((rec) => Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              tx('• ${rec.productName}: ${rec.acceptedQuantity} ${rec.unit} (Batch: ${rec.batchNumber}, Exp: ${rec.expiryDate})'),
                              style: const TextStyle(fontSize: 12),
                            ),
                          )),
                    ],
                  ),
                );
              }),
            ],

            const SizedBox(height: 28),

            // Action Buttons Bar
            if (!po.isDraft && po.status != POStatus.cancelled) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.outline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: AppColors.matchaDeep,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tx(PurchaseOrderPdfService()
                                    .getCachedPdf(po.id)
                                    ?.fileName ??
                                PurchaseOrderPdfService.buildFileName(
                                  po.poNumber,
                                )),
                            style: AppTypography.bodyStrong,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.visibility_outlined, size: 16),
                          label: Text(tx('Preview PDF')),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.matchaDeep,
                            side: const BorderSide(color: AppColors.matchaDeep),
                          ),
                          onPressed: () async {
                            final pdf = await _ensureModulePoPdf(po);
                            if (pdf == null || !mounted) return;
                            await PoPdfPreviewDialog.show(
                              context,
                              pdf: pdf,
                              onDownload: (current) async {
                                final saved = await PurchaseOrderPdfService()
                                    .downloadPdf(current);
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(tx('Downloaded $saved')),
                                    backgroundColor: AppColors.matchaDeep,
                                  ),
                                );
                              },
                              onRegenerate: () => _ensureModulePoPdf(
                                po,
                                forceRegenerate: true,
                              ),
                            );
                            if (mounted) setState(() {});
                          },
                        ),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.download_rounded, size: 16),
                          label: Text(tx('Download PDF')),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.matchaDeep,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final pdf = await _ensureModulePoPdf(po);
                            if (pdf == null || !mounted) return;
                            try {
                              final saved = await PurchaseOrderPdfService()
                                  .downloadPdf(pdf);
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(tx('Downloaded $saved')),
                                  backgroundColor: AppColors.matchaDeep,
                                ),
                              );
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(tx('Download failed: $e')),
                                  backgroundColor: AppColors.crimson,
                                ),
                              );
                            }
                          },
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(tx('Regenerate PDF')),
                          onPressed: () async {
                            final pdf = await _ensureModulePoPdf(
                              po,
                              forceRegenerate: true,
                            );
                            if (pdf == null || !mounted) return;
                            setState(() {});
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  tx('Regenerated ${pdf.fileName} from saved order.'),
                                ),
                                backgroundColor: AppColors.matchaDeep,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (po.canReceive) ...[
              OutlinedButton.icon(
                icon: const Icon(Icons.chat_outlined, color: AppColors.matchaDeep),
                label: Text(
                  tx('Share / Resend PO'),
                  style: TextStyle(
                    color: AppColors.matchaDeep,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: const BorderSide(color: AppColors.matchaDeep),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () =>
                    _shareViaWhatsApp(po, autoTriggeredOnSend: false),
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                icon: const Icon(Icons.receipt_long_rounded),
                label: Text(tx('Record Goods Receipt (Inward Stock)'), style: TextStyle(fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  backgroundColor: AppColors.matchaDeep,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () async {
                  final posted = await Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => GoodsReceiptFlowScreen(po: po)),
                  );
                  if (posted == true) _loadDetails();
                },
              ),
              const SizedBox(height: 10),
            ],

            if (po.isDraft) ...[
              ElevatedButton.icon(
                icon: const Icon(Icons.send_rounded),
                label: Text(tx('Send Purchase Order'), style: TextStyle(fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  backgroundColor: AppColors.matchaDeep,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _handleSend,
              ),
              const SizedBox(height: 10),
            ],

            if (po.canCancel) ...[
              OutlinedButton.icon(
                icon: const Icon(Icons.cancel_outlined, color: AppColors.crimson),
                label: Text(tx('Cancel Purchase Order'), style: TextStyle(color: AppColors.crimson)),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: const BorderSide(color: AppColors.crimson),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _handleCancel,
              ),
              const SizedBox(height: 10),
            ],

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
