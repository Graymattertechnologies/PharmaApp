import 'package:flutter/material.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import 'package:pharmacy_app/theme/pharmacy_theme.dart';
import '../../l10n/catalog.dart';

/// Modal dialog for inspecting and previewing invoice file before confirming upload.
class InvoicePreviewDialog extends StatefulWidget {
  final InvoiceFileItem item;
  final Function(InvoiceFileItem updatedItem) onConfirmUpload;
  final VoidCallback? onReselect;

  /// Keeps this page and goes back for the next page of the same bill.
  final VoidCallback? onAddPage;

  const InvoicePreviewDialog({
    super.key,
    required this.item,
    required this.onConfirmUpload,
    this.onReselect,
    this.onAddPage,
  });

  @override
  State<InvoicePreviewDialog> createState() => _InvoicePreviewDialogState();
}

class _InvoicePreviewDialogState extends State<InvoicePreviewDialog> {
  late TextEditingController _supplierController;
  late TextEditingController _invoiceNumController;

  @override
  void initState() {
    super.initState();
    _supplierController = TextEditingController(
      text: widget.item.supplierName ?? '',
    );
    _invoiceNumController = TextEditingController(
      text: widget.item.invoiceNumber ?? '',
    );
  }

  @override
  void dispose() {
    _supplierController.dispose();
    _invoiceNumController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        decoration: BoxDecoration(
          color: CareStockColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: CareStockColors.line),
          boxShadow: [
            BoxShadow(
              color: CareStockColors.ink.withValues(alpha: 0.06),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Modal Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                decoration: const BoxDecoration(
                  color: CareStockColors.matcha,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.preview_rounded,
                      color: CareStockColors.ink,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tx('Document Preview'),
                        style: TextStyle(
                          color: CareStockColors.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        color: CareStockColors.muted,
                        size: 20,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),

              // Preview Body
              Padding(
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Document Visual Preview Box
                    Container(
                      width: double.infinity,
                      height: 160,
                      decoration: BoxDecoration(
                        color: CareStockColors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: CareStockColors.line),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child:
                          item.sourceType != InvoiceSourceType.pdfDocument &&
                              item.bytes != null &&
                              item.bytes!.isNotEmpty
                          ? Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(
                                  item.bytes!,
                                  fit: BoxFit.contain,
                                  errorBuilder:
                                      (context, error, stackTrace) =>
                                          _fallbackPreview(item),
                                ),
                                Positioned(
                                  bottom: 6,
                                  right: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.75,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.photo_rounded,
                                          size: 12,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          tx(item.formattedSize),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : _fallbackPreview(item),
                    ),

                    const SizedBox(height: 12),

                    // File metadata line and Reselect button
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            tx(item.fileName),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: CareStockColors.ink,
                            ),
                          ),
                        ),
                        if (widget.onReselect != null)
                          TextButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onReselect!();
                            },
                            icon: const Icon(
                              Icons.change_circle_outlined,
                              size: 16,
                            ),
                            label: Text(
                              tx('Change'),
                              style: TextStyle(fontSize: 11),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // Optional pre-fill metadata fields
                    TextField(
                      key: const Key('preview_supplier_input'),
                      controller: _supplierController,
                      decoration: InputDecoration(
                        labelText: tx('Supplier / Distributor (optional)'),
                        labelStyle: const TextStyle(fontSize: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('preview_invoice_num_input'),
                      controller: _invoiceNumController,
                      decoration: InputDecoration(
                        labelText: tx('Invoice Number (optional)'),
                        labelStyle: const TextStyle(fontSize: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        isDense: true,
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Data Safety Notice
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: CareStockColors.confirmedBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: CareStockColors.line),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.shield_outlined,
                            color: CareStockColors.matcha,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              tx('Uploading only creates a draft. Stock does not change.'),
                              style: const TextStyle(
                                fontSize: 11,
                                color: CareStockColors.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              if (widget.onAddPage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('add_another_page'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onAddPage!();
                      },
                      icon: const Icon(Icons.note_add_outlined, size: 18),
                      label: Text(tx('This bill has another page')),
                    ),
                  ),
                ),

              // Actions
              Padding(
                padding: const EdgeInsets.only(left: 20, right: 20, bottom: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: Text(tx('Cancel')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const Key('confirm_upload_button'),
                        onPressed: () {
                          final updated = item.copyWith(
                            supplierName:
                                _supplierController.text.trim().isEmpty
                                ? null
                                : _supplierController.text.trim(),
                            invoiceNumber:
                                _invoiceNumController.text.trim().isEmpty
                                ? null
                                : _invoiceNumController.text.trim(),
                          );
                          Navigator.of(context).pop();
                          widget.onConfirmUpload(updated);
                        },
                        icon: const Icon(
                          Icons.cloud_upload_rounded,
                          color: CareStockColors.ink,
                          size: 18,
                        ),
                        label: Text(
                          tx('Upload'),
                          style: TextStyle(
                            color: CareStockColors.ink,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CareStockColors.matcha,
                          foregroundColor: CareStockColors.ink,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackPreview(InvoiceFileItem item) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            item.sourceType == InvoiceSourceType.pdfDocument
                ? Icons.picture_as_pdf_rounded
                : Icons.image_rounded,
            size: 48,
            color: item.sourceType == InvoiceSourceType.pdfDocument
                ? CareStockColors.danger
                : CareStockColors.matcha,
          ),
          const SizedBox(height: 8),
          Text(
            tx(item.fileName),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: CareStockColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${tx(item.sourceLabel)} • ${item.formattedSize}',
            style: const TextStyle(fontSize: 11, color: CareStockColors.muted),
          ),
          if (item.sourceType == InvoiceSourceType.pdfDocument) ...[
            const SizedBox(height: 3),
            Text(
              tx('PDF page rendering is unavailable in this app.'),
              style: TextStyle(fontSize: 10, color: CareStockColors.muted),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}
