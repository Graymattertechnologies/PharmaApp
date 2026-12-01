import 'package:flutter/material.dart';

import '../../../core/services/po_pdf_service.dart';
import '../../../core/theme/colors.dart';

/// In-app official Purchase Order A4 PDF preview dialog with direct Download
/// and Regenerate actions. Displays the exact saved [GeneratedPoPdf] metadata
/// and rendered A4 document preview reliably across Web, Desktop, and Mobile.
class PoPdfPreviewDialog extends StatelessWidget {
  final GeneratedPoPdf pdf;
  final Future<void> Function() onDownload;
  final Future<GeneratedPoPdf?> Function()? onRegenerate;

  const PoPdfPreviewDialog({
    super.key,
    required this.pdf,
    required this.onDownload,
    this.onRegenerate,
  });

  static Future<void> show(
    BuildContext context, {
    required GeneratedPoPdf pdf,
    required Future<void> Function(GeneratedPoPdf current) onDownload,
    Future<GeneratedPoPdf?> Function()? onRegenerate,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        GeneratedPoPdf activePdf = pdf;
        bool busy = false;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Dialog(
              key: const Key('po_pdf_preview_dialog'),
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 20,
              ),
              backgroundColor: const Color(0xFFE2E8F0),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 760,
                  maxHeight: 820,
                ),
                child: Column(
                  children: [
                    // Preview Toolbar
                    Container(
                      color: const Color(0xFF0B4F3A),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.picture_as_pdf_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  activePdf.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  'A4 PDF · ${activePdf.pageCount} ${activePdf.pageCount == 1 ? 'page' : 'pages'} · ${(activePdf.bytes.length / 1024).toStringAsFixed(1)} KB',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (onRegenerate != null)
                            IconButton(
                              key: const Key('po_pdf_dialog_regenerate_btn'),
                              tooltip: 'Regenerate PDF',
                              icon: const Icon(
                                Icons.refresh_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      setModalState(() => busy = true);
                                      try {
                                        final next = await onRegenerate();
                                        if (next != null) {
                                          setModalState(() => activePdf = next);
                                        }
                                      } finally {
                                        if (ctx.mounted) {
                                          setModalState(() => busy = false);
                                        }
                                      }
                                    },
                            ),
                          IconButton(
                            key: const Key('po_pdf_dialog_close_btn'),
                            tooltip: 'Close Preview',
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                          ),
                        ],
                      ),
                    ),
                    // Scrollable A4 Document Sheet
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: _A4DocumentSheet(pdf: activePdf),
                      ),
                    ),
                    // Bottom Action Bar
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                            child: const Text('Close'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            key: const Key('po_pdf_dialog_download_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.matchaDeep,
                            ),
                            icon: const Icon(Icons.download_rounded, size: 18),
                            label: Text('Download ${activePdf.fileName}'),
                            onPressed: busy
                                ? null
                                : () => onDownload(activePdf),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return _A4DocumentSheet(pdf: pdf);
  }
}

class _A4DocumentSheet extends StatelessWidget {
  final GeneratedPoPdf pdf;

  const _A4DocumentSheet({required this.pdf});

  @override
  Widget build(BuildContext context) {
    final d = pdf.data;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Branded Header
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0B4F3A),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.local_pharmacy_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            d.pharmacy.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (d.pharmacy.address != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          d.pharmacy.address!,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    if (d.pharmacy.phone != null)
                      Text(
                        'Tel: ${d.pharmacy.phone}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'PURCHASE ORDER',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        letterSpacing: 0.6,
                      ),
                    ),
                    Text(
                      d.poNumber,
                      style: const TextStyle(
                        color: Color(0xFFD1FAE5),
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'STATUS: ${d.statusLabel.toUpperCase()}',
                        style: const TextStyle(
                          color: Color(0xFF0B4F3A),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Supplier & Order Info
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 340),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'SUPPLIER / DISTRIBUTOR',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0B4F3A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        d.supplierName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      if (d.supplierContactPerson != null)
                        Text(
                          'Attn: ${d.supplierContactPerson}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      if (d.supplierAddress != null)
                        Text(
                          d.supplierAddress!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF475569),
                          ),
                        ),
                      if (d.supplierPhone != null)
                        Text(
                          'Phone: ${d.supplierPhone}',
                          style: const TextStyle(fontSize: 11),
                        ),
                    ],
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 340),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ORDER DETAILS',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0B4F3A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'PO Number: ${d.poNumber}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      Text(
                        'Order Date: ${PurchaseOrderPdfService.formatDate(d.orderDate)}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      if (d.expectedDeliveryDate != null)
                        Text(
                          'Expected Delivery: ${PurchaseOrderPdfService.formatDate(d.expectedDeliveryDate!)}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      Text(
                        'Status: ${d.statusLabel}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (d.paymentTerms != null)
                        Text(
                          'Payment Terms: ${d.paymentTerms}',
                          style: const TextStyle(fontSize: 11),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Medicine Order Table
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 34,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 48,
              columnSpacing: 14,
              headingRowColor: WidgetStateProperty.all(
                const Color(0xFF0B4F3A),
              ),
              headingTextStyle: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
              dataTextStyle: const TextStyle(
                color: Color(0xFF0F172A),
                fontSize: 11,
              ),
              columns: const [
                DataColumn(label: Text('#')),
                DataColumn(label: Text('Medicine')),
                DataColumn(label: Text('SKU')),
                DataColumn(label: Text('Qty'), numeric: true),
                DataColumn(label: Text('Unit')),
                DataColumn(label: Text('Rate'), numeric: true),
                DataColumn(label: Text('Total'), numeric: true),
              ],
              rows: [
                for (final item in d.items)
                  DataRow(
                    cells: [
                      DataCell(Text('${item.serialNumber}')),
                      DataCell(Text(item.productName)),
                      DataCell(Text(item.productCode ?? '-')),
                      DataCell(Text('${item.orderedQuantity}')),
                      DataCell(Text(item.unit)),
                      DataCell(
                        Text(
                          PurchaseOrderPdfService.formatCurrency(
                            item.unitRateRupees,
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          PurchaseOrderPdfService.formatCurrency(
                            item.lineTotalRupees,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Totals & Notes
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFE6F4EF),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'Total Ordered Quantity: ${d.totalOrderedUnits} units',
                  style: const TextStyle(fontSize: 11),
                ),
                Text(
                  'Subtotal: ${PurchaseOrderPdfService.formatCurrency(d.subtotalRupees)}',
                  style: const TextStyle(fontSize: 11),
                ),
                const SizedBox(height: 2),
                Text(
                  'Grand Total: ${PurchaseOrderPdfService.formatCurrency(d.grandTotalRupees)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0B4F3A),
                  ),
                ),
              ],
            ),
          ),
          if (d.notes != null) ...[
            const SizedBox(height: 10),
            Text(
              'Purchase Notes: ${d.notes}',
              style: const TextStyle(fontSize: 11, color: Color(0xFF334155)),
            ),
          ],
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  width: 150,
                  height: 1,
                  color: const Color(0xFFCBD5E1),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Authorized Signatory',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
                Text(
                  'For ${d.pharmacy.name}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
