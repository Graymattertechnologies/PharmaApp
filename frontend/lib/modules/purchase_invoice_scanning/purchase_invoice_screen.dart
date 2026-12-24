import '../../core/server_address.dart';
import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/theme/brand_colors.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/bill_check_view.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/camera_capture_dialog.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_api_service.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_preview_dialog.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import 'package:pharmacy_app/theme/pharmacy_theme.dart';
import '../../core/stock_store.dart';
import '../../features/invoices/screens/inward_bill_detail_sheet.dart';
import '../../features/invoices/screens/inward_bills_register_screen.dart';
import '../../utils/expiry_check.dart';
import '../../l10n/catalog.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Per-line controllers for the Manual Entry form
// ─────────────────────────────────────────────────────────────────────────────
class _LineControllers {
  final medicineName = TextEditingController();
  final batchNumber = TextEditingController();
  final expiryDate = TextEditingController();
  final receivedQty = TextEditingController();
  final mrp = TextEditingController();
  final purchaseRate = TextEditingController();
  final lineTotal = TextEditingController();

  void dispose() {
    medicineName.dispose();
    batchNumber.dispose();
    expiryDate.dispose();
    receivedQty.dispose();
    mrp.dispose();
    purchaseRate.dispose();
    lineTotal.dispose();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Root widget
// ─────────────────────────────────────────────────────────────────────────────
class PurchaseInvoiceScreen extends StatefulWidget {
  /// Null means the signed-in shop.
  final String? storeId;
  final String apiBaseUrl;
  final Future<InvoiceFileItem?> Function()? onPickImage;
  final Future<InvoiceFileItem?> Function()? onPickPdf;
  final bool forceSimulatedCamera;
  final http.Client? apiClient;
  final String initialView;
  final String? initialInvoiceId;
  final bool autoStartOcr;

  const PurchaseInvoiceScreen({
    super.key,
    this.storeId,
    this.apiBaseUrl = 'http://127.0.0.1:8000',
    this.onPickImage,
    this.onPickPdf,
    this.forceSimulatedCamera = false,
    this.apiClient,
    this.initialView = 'home',
    this.initialInvoiceId,
    this.autoStartOcr = true,
  });

  static String resolveDefaultApiBaseUrl(String url) {
    // The default means "the app's server", wherever that is.
    return url == 'http://127.0.0.1:8000' ? ServerAddress.origin : url;
  }

  @override
  State<PurchaseInvoiceScreen> createState() => _PurchaseInvoiceScreenState();
}

// Which top-level view is active
enum _View { home, upload, manual, review }

class _PurchaseInvoiceScreenState extends State<PurchaseInvoiceScreen> {
  late final InvoiceApiService _apiService;
  late _View _view;

  // ── Upload state ────────────────────────────────────────────────────────────
  InvoiceFileItem? _selectedFile;
  bool _isSelecting = false;
  bool _isUploading = false;
  String? _uploadError;

  // The saved bill that a refused upload matches (same file or same bill number).
  String? _duplicateInvoiceId;
  Map<String, dynamic>? _duplicateInvoice;
  bool _isLoadingDuplicate = false;
  bool _isDeletingDraft = false;
  // Confirmed earlier, but its stock was never added.
  bool _duplicateNeedsCheck = false;

  // ── Manual Entry state (COMPLETELY INDEPENDENT FROM OCR) ──────────────────────
  final _manualFormKey = GlobalKey<FormState>();
  final _manualSupplierCtrl = TextEditingController();
  final _manualGstinCtrl = TextEditingController();
  final _manualInvoiceNumCtrl = TextEditingController();
  final _manualInvoiceDateCtrl = TextEditingController();
  final _manualPoRefCtrl = TextEditingController();
  final _manualSubtotalCtrl = TextEditingController();
  final _manualTaxTotalCtrl = TextEditingController();
  final _manualRoundOffCtrl = TextEditingController();
  final _manualGrandTotalCtrl = TextEditingController();
  final _manualNotesCtrl = TextEditingController();
  final List<_LineControllers> _manualLines = [_LineControllers()];
  bool _isSavingManual = false;
  String? _manualError;
  String? _manualSuccess;
  String? _manualInvoiceId;

  // ── The bill being checked ──────────────────────────────────────────────────
  String? _reviewId;
  Map<String, dynamic>? _reviewData;
  bool _isOcrProcessing = false;
  String? _ocrError;
  bool _retakePhoto = false;

  /// Earlier pages of the bill being photographed.
  final List<InvoiceFileItem> _pages = [];

  // ── Snackbar notice ─────────────────────────────────────────────────────────
  String? _notice;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    if (widget.initialView == 'upload') {
      _view = _View.upload;
    } else if (widget.initialView == 'manual') {
      _view = _View.manual;
    } else if (widget.initialView == 'review') {
      _view = _View.review;
      _reviewId = widget.initialInvoiceId;
    } else {
      _view = _View.home;
    }
    final resolvedUrl = PurchaseInvoiceScreen.resolveDefaultApiBaseUrl(widget.apiBaseUrl);
    _apiService = InvoiceApiService(
      baseUrl: resolvedUrl,
      storeId: widget.storeId ?? StockStore.idOr('default_store'),
      client: widget.apiClient,
    );
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _apiService.close();

    // Dispose manual controllers
    _manualSupplierCtrl.dispose();
    _manualGstinCtrl.dispose();
    _manualInvoiceNumCtrl.dispose();
    _manualInvoiceDateCtrl.dispose();
    _manualPoRefCtrl.dispose();
    _manualSubtotalCtrl.dispose();
    _manualTaxTotalCtrl.dispose();
    _manualRoundOffCtrl.dispose();
    _manualGrandTotalCtrl.dispose();
    _manualNotesCtrl.dispose();
    for (final l in _manualLines) {
      l.dispose();
    }

    super.dispose();
  }

  void _showNotice(String msg) {
    _noticeTimer?.cancel();
    setState(() => _notice = msg);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _notice == msg) setState(() => _notice = null);
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Camera / Gallery / PDF pickers
  // ─────────────────────────────────────────────────────────────────────────
  void _openCamera() {
    showDialog(
      context: context,
      builder: (_) => CameraCaptureDialog(
        forceSimulatedMode: widget.forceSimulatedCamera,
        onCaptureComplete: (item) {
          setState(() => _selectedFile = item);
          _showPreview(item, reselect: _openCamera);
        },
      ),
    );
  }

  Future<void> _pickImage() async {
    if (_isSelecting || _isUploading) return;
    setState(() {
      _isSelecting = true;
      _uploadError = null;
    });
    try {
      InvoiceFileItem? item;
      if (widget.onPickImage != null) {
        item = await widget.onPickImage!();
      } else {
        final picker = ImagePicker();
        final picked = await picker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 95,
        );
        if (picked != null) {
          final ext = picked.name.split('.').last.toLowerCase();
          if (!['jpg', 'jpeg', 'png'].contains(ext)) {
            setState(
              () => _uploadError =
                  tx('Unsupported format .$ext — use JPG, JPEG, or PNG.'),
            );
            return;
          }
          final bytes = await picked.readAsBytes();
          if (bytes.length > 10 * 1024 * 1024) {
            setState(() => _uploadError = 'Image exceeds 10 MB limit.');
            return;
          }
          item = InvoiceFileItem(
            fileName: picked.name,
            fileSizeBytes: bytes.length,
            extension: '.$ext',
            bytes: bytes,
            sourceType: InvoiceSourceType.gallery,
            status: InvoiceUploadStatus.previewReady,
          );
        }
      }
      final selectedImage = item;
      if (selectedImage != null) {
        final b = selectedImage.bytes;
        if (b == null) {
          setState(() => _uploadError = 'Selected image is empty.');
          return;
        }
        final isJpg =
            selectedImage.extension.toLowerCase() == '.jpg' ||
            selectedImage.extension.toLowerCase() == '.jpeg';
        final isPng = selectedImage.extension.toLowerCase() == '.png';
        final validJpg = b.length >= 2 && b[0] == 0xFF && b[1] == 0xD8;
        final validPng =
            b.length >= 4 &&
            b[0] == 0x89 &&
            b[1] == 0x50 &&
            b[2] == 0x4E &&
            b[3] == 0x47;
        if ((isJpg && !validJpg) ||
            (isPng && !validPng) ||
            (!isJpg && !isPng)) {
          setState(() {
            _uploadError =
                'The image file extension does not match its contents.';
            _selectedFile = selectedImage.copyWith(
              status: InvoiceUploadStatus.error,
              errorMessage:
                  'The image file extension does not match its contents.',
            );
          });
          return;
        }
        setState(() => _selectedFile = selectedImage);
        _showPreview(selectedImage, reselect: _pickImage);
      }
    } catch (e) {
      setState(() => _uploadError = tx('Could not open image picker: $e'));
    } finally {
      if (mounted) setState(() => _isSelecting = false);
    }
  }

  Future<void> _pickPdf() async {
    if (_isSelecting || _isUploading) return;
    setState(() {
      _isSelecting = true;
      _uploadError = null;
    });
    try {
      InvoiceFileItem? item;
      if (widget.onPickPdf != null) {
        item = await widget.onPickPdf!();
      } else {
        final result = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['pdf'],
        );
        if (result != null) {
          final bytes = await result.xFile.readAsBytes();
          if (bytes.length > 10 * 1024 * 1024) {
            setState(() => _uploadError = 'PDF exceeds 10 MB limit.');
            return;
          }
          item = InvoiceFileItem(
            fileName: result.name,
            fileSizeBytes: bytes.length,
            extension: '.pdf',
            bytes: bytes,
            sourceType: InvoiceSourceType.pdfDocument,
            status: InvoiceUploadStatus.previewReady,
          );
        }
      }
      final selectedPdf = item;
      if (selectedPdf != null) {
        final b = selectedPdf.bytes;
        if (b == null || b.length < 4 || String.fromCharCodes(b.sublist(0, 4)) != '%PDF') {
          setState(() {
            _uploadError = 'This file is not a valid PDF document.';
            _selectedFile = selectedPdf.copyWith(
              status: InvoiceUploadStatus.error,
              errorMessage: 'This file is not a valid PDF document.',
            );
          });
          return;
        }
        setState(() => _selectedFile = selectedPdf);
        _showPreview(selectedPdf, reselect: _pickPdf);
      }
    } catch (e) {
      setState(() => _uploadError = tx('Could not open PDF picker: $e'));
    } finally {
      if (mounted) setState(() => _isSelecting = false);
    }
  }

  void _showPreview(InvoiceFileItem item, {VoidCallback? reselect}) {
    showDialog(
      context: context,
      builder: (_) => InvoicePreviewDialog(
        item: item,
        onReselect: reselect,
        onAddPage: reselect == null
            ? null
            : () {
                setState(() => _pages.add(item));
                reselect();
              },
        onConfirmUpload: _startUpload,
      ),
    );
  }

  Future<void> _startUpload(InvoiceFileItem item) async {
    setState(() {
      _isUploading = true;
      _uploadError = null;
      _duplicateInvoiceId = null;
      _duplicateInvoice = null;
      _selectedFile = item.copyWith(
        status: InvoiceUploadStatus.uploading,
        progress: 0.2,
      );
    });

    // Simulated progress ticks
    for (double p = 0.4; p <= 0.8; p += 0.2) {
      await Future.delayed(const Duration(milliseconds: 120));
      if (!mounted) return;
      setState(() => _selectedFile = _selectedFile?.copyWith(progress: p));
    }

    final pages = [..._pages, item];
    final result = await _apiService.uploadInvoiceFile(
      pages.first.copyWith(supplierName: item.supplierName, invoiceNumber: item.invoiceNumber),
    );
    for (final page in pages.skip(1)) {
      if (!mounted || !result.success) break;
      final added = await _apiService.addPage(result.invoiceId!, page);
      if (added.success || !mounted) continue;
      _apiService.cancelTempUpload(result.invoiceId!);
      setState(() {
        _isUploading = false;
        _uploadError = added.errorMessage;
        _selectedFile = item.copyWith(status: InvoiceUploadStatus.error, errorMessage: added.errorMessage);
      });
      return;
    }
    if (!mounted) return;

    if (result.success) {
      _pages.clear();
      setState(() {
        _isUploading = false;
        _selectedFile = item.copyWith(
          status: InvoiceUploadStatus.uploaded,
          progress: 1.0,
          invoiceId: result.invoiceId,
          previewUrl: result.previewUrl,
          isDuplicate: result.isDuplicate,
          warningMessage: result.warning,
        );
      });
      _showNotice(
        'Invoice uploaded successfully (status: UPLOADED). '
        'Stock will only change after authorised confirmation.',
      );
      if (widget.autoStartOcr && result.invoiceId != null && result.invoiceId!.isNotEmpty && widget.apiClient == null) {
        _startOcrProcessing(result.invoiceId!);
      }
    } else {
      final msg = result.errorMessage ?? 'Upload failed';
      setState(() {
        _isUploading = false;
        _uploadError = tx('Upload failed: $msg');
        _selectedFile = item.copyWith(
          status: InvoiceUploadStatus.error,
          errorMessage: msg,
        );
      });
      final match = result.invoiceId;
      if (result.isDuplicate && match != null && match.isNotEmpty) {
        _loadDuplicate(match);
      }
    }
  }

  // ── Saved bill that matches a refused upload ────────────────────────────────
  static bool _isConfirmedBill(Map<String, dynamic>? bill) =>
      (bill?['status']?.toString().toUpperCase() ?? '') == 'CONFIRMED';

  Future<void> _loadDuplicate(String invoiceId) async {
    setState(() {
      _duplicateInvoiceId = invoiceId;
      _duplicateInvoice = null;
      _isLoadingDuplicate = true;
    });
    final (res, check) = await (_apiService.fetchInvoice(invoiceId), _apiService.fetchBill(invoiceId)).wait;
    if (!mounted || _duplicateInvoiceId != invoiceId) return;
    setState(() {
      _isLoadingDuplicate = false;
      _duplicateNeedsCheck = check.data?['status'] == 'NEEDS_REVIEW';
      _duplicateInvoice = res.success ? res.invoiceData : null;
    });
  }

  void _openDuplicate() {
    final bill = _duplicateInvoice;
    final id = _duplicateInvoiceId;
    if (bill == null || id == null) return;
    if (_isConfirmedBill(bill) && !_duplicateNeedsCheck) {
      // A confirmed bill only opens to be looked at.
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => InwardBillDetailSheet(
          invoiceId: id,
          initialSummary: ConfirmedInvoiceSummary(
            id: id,
            storeId: _apiService.storeId,
            invoiceNumber: bill['invoice_number']?.toString() ?? id,
            supplierName: bill['supplier_name']?.toString() ?? '',
            invoiceDate: (bill['invoice_date']?.toString() ?? '').split('T').first,
            totalItems: (bill['items'] as List?)?.length ?? 0,
            totalAmount: double.tryParse('${bill['grand_total'] ?? bill['total_amount'] ?? 0}') ?? 0,
            status: 'CONFIRMED',
          ),
        ),
      );
      return;
    }
    // Anything whose stock was not added opens to be checked and approved.
    _openReview(id);
  }

  void _openReview(String id, {Map<String, dynamic>? data}) {
    setState(() {
      _reviewId = id;
      _reviewData = data;
      _view = _View.review;
      _uploadError = null;
      _selectedFile = null;
      _duplicateInvoiceId = null;
      _duplicateInvoice = null;
    });
  }

  void _goHome() {
    setState(() {
      _view = _View.home;
      _selectedFile = null;
      _reviewId = null;
      _reviewData = null;
      _uploadError = null;
      _manualError = null;
      _manualSuccess = null;
      _pages.clear();
    });
  }

  Future<void> _deleteSavedDraft(String invoiceId, {required bool fromReview}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Delete this draft?')),
        content: Text(
          tx('The saved bill and its photo will be removed. Stock is not affected. This cannot be undone.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            key: const Key('confirm_delete_draft_button'),
            style: FilledButton.styleFrom(backgroundColor: CareStockColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tx('Delete draft')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _isDeletingDraft = true);
    final res = await _apiService.deleteInvoice(invoiceId);
    if (!mounted) return;
    setState(() => _isDeletingDraft = false);
    if (!res.success) {
      _showNotice(res.errorMessage ?? tx('Could not delete the bill'));
      return;
    }
    final retry = fromReview ? null : _selectedFile;
    setState(() {
      _duplicateInvoiceId = null;
      _duplicateInvoice = null;
      _uploadError = null;
      if (fromReview) {
        _view = _View.home;
        _reviewId = null;
        _reviewData = null;
        _selectedFile = null;
      }
    });
    if (retry != null) {
      _showNotice(tx('Draft deleted. Uploading the photo again…'));
      _startUpload(retry.copyWith(status: InvoiceUploadStatus.previewReady, progress: 0));
    } else {
      _showNotice(tx('Draft deleted.'));
    }
  }

  Widget _duplicatePanel() {
    final bill = _duplicateInvoice;
    final confirmed = _isConfirmedBill(bill);
    final details = bill == null
        ? ''
        : [
            bill['supplier_name']?.toString() ?? '',
            if ((bill['invoice_number']?.toString() ?? '').isNotEmpty) '${tx('Bill')} ${bill['invoice_number']}',
            (bill['invoice_date']?.toString() ?? '').split('T').first,
          ].where((p) => p.trim().isNotEmpty).join(' · ');
    return Container(
      key: const Key('duplicate_bill_panel'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareStockColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: CareStockColors.line),
      ),
      child: _isLoadingDuplicate
          ? Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Text(tx('Finding the saved bill…'), style: TextStyle(fontSize: 13, color: CareStockColors.muted)),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill == null
                      ? tx('This file matches a bill that is already saved.')
                      : confirmed
                          ? tx('This bill is already saved and confirmed')
                          : tx('This bill is already saved as a draft'),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: CareStockColors.ink),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(details, style: TextStyle(fontSize: 13, color: CareStockColors.muted)),
                ],
                const SizedBox(height: 6),
                Text(
                  bill == null
                      ? tx('It could not be loaded. Check the Bills list.')
                      : _duplicateNeedsCheck && confirmed
                          ? tx('Its stock was not added yet. Open it to check the bill and add the stock.')
                      : confirmed
                          ? tx('It was already confirmed, so the same bill cannot be added again.')
                          : tx('Open it to finish and confirm it, or delete the draft to upload this photo again.'),
                  style: TextStyle(fontSize: 12.5, color: CareStockColors.muted, height: 1.35),
                ),
                if (bill != null) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const Key('duplicate_open_button'),
                        onPressed: _openDuplicate,
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Text(tx('Open it')),
                        style: FilledButton.styleFrom(backgroundColor: CareStockColors.matcha),
                      ),
                      if (!confirmed)
                        OutlinedButton.icon(
                          key: const Key('duplicate_delete_button'),
                          onPressed: _isDeletingDraft
                              ? null
                              : () => _deleteSavedDraft(_duplicateInvoiceId!, fromReview: false),
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          label: Text(tx('Delete draft')),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: CareStockColors.danger,
                            side: const BorderSide(color: CareStockColors.danger),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  // ── Manual entry: line management and recalculation ─────────────────────────
  void _addManualLine() => setState(() => _manualLines.add(_LineControllers()));

  void _removeManualLine(int idx) {
    if (_manualLines.length == 1) return;
    setState(() {
      _manualLines[idx].dispose();
      _manualLines.removeAt(idx);
    });
    _recalculateManualTotals();
  }

  void _recalculateManualTotals() {
    double total = 0;
    for (final l in _manualLines) {
      final qty = double.tryParse(l.receivedQty.text) ?? 0;
      final rate = double.tryParse(l.purchaseRate.text) ?? 0;
      double lt = double.tryParse(l.lineTotal.text) ?? (qty * rate);
      if (l.lineTotal.text.isEmpty && qty > 0 && rate > 0) {
        lt = qty * rate;
        l.lineTotal.text = lt.toStringAsFixed(2);
      }
      total += lt;
    }
    _manualSubtotalCtrl.text = total.toStringAsFixed(2);
    _manualGrandTotalCtrl.text = total.toStringAsFixed(2);
  }

  Future<void> _saveManualInvoice() async {
    if (!(_manualFormKey.currentState?.validate() ?? false)) return;
    if (_manualLines.isEmpty) {
      setState(() => _manualError = 'Add at least one medicine line item.');
      return;
    }
    setState(() {
      _isSavingManual = true;
      _manualError = null;
      _manualSuccess = null;
    });

    final lineItems = _manualLines.map((l) {
      final qty = double.tryParse(l.receivedQty.text) ?? 0.0;
      final rate = double.tryParse(l.purchaseRate.text) ?? 0.0;
      final mrp = double.tryParse(l.mrp.text) ?? 0.0;
      final total = qty * rate;

      return {
        'raw_medicine_name': l.medicineName.text.trim(),
        'product_name': l.medicineName.text.trim(),
        'product_id': l.medicineName.text.trim(),
        'batch_number': l.batchNumber.text.trim(),
        'expiry_date': l.expiryDate.text.trim(),
        'quantity': qty,
        'free_quantity': 0.0,
        'unit': 'units',
        'pack_size': 1.0,
        'unit_cost_price': rate,
        'purchase_rate': rate,
        'mrp': mrp,
        'tax_rate': 0.0,
        'tax_percent': 0.0,
        'line_total': total,
      };
    }).toList();

    final payload = {
      'supplier_name': _manualSupplierCtrl.text.trim(),
      'supplier_gstin': _manualGstinCtrl.text.trim().isEmpty
          ? null
          : _manualGstinCtrl.text.trim(),
      'invoice_number': _manualInvoiceNumCtrl.text.trim(),
      'invoice_date': _manualInvoiceDateCtrl.text.trim().isEmpty
          ? null
          : _manualInvoiceDateCtrl.text.trim(),
      'subtotal': double.tryParse(_manualSubtotalCtrl.text),
      'total_tax': double.tryParse(_manualTaxTotalCtrl.text),
      'round_off': double.tryParse(_manualRoundOffCtrl.text),
      'total_amount': double.tryParse(_manualGrandTotalCtrl.text),
      'notes': _manualNotesCtrl.text.trim().isEmpty ? null : _manualNotesCtrl.text.trim(),
      'items': lineItems,
    };

    final result = await _apiService.createManualDraft(payload);
    if (!mounted) return;

    setState(() => _isSavingManual = false);

    if (result.success) {
      setState(() {
        _manualSuccess =
            tx('Invoice draft saved successfully to PostgreSQL (ID: ${result.invoiceId}). Stock unchanged until confirmed.');
        _manualError = null;
        _manualInvoiceId = result.invoiceId;
      });
      _showNotice(tx('Manual invoice saved to PostgreSQL (ID: ${result.invoiceId})'));
    } else {
      setState(
        () => _manualError = result.errorMessage ?? 'Failed to save draft.',
      );
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CareStockColors.background,
      appBar: AppBar(
        // Same header as Home: dark green with white text.
        backgroundColor: BrandColors.header,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: _view != _View.home
            ? BackButton(
                color: Colors.white,
                onPressed: () {
                  final tempId = _reviewId ?? _selectedFile?.invoiceId;
                  if (tempId != null && tempId.isNotEmpty) {
                    _apiService.cancelTempUpload(tempId);
                  }
                  _goHome();
                },
              )
            : null,
        title: Column(
          children: [
            Text(
              tx(_appBarTitle()),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            Text(
              tx('Supplier bills'),
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: Column(
        children: [
          if (_notice != null) _buildNoticeBanner(),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  String _appBarTitle() {
    switch (_view) {
      case _View.home:
        return 'Purchase Inward';
      case _View.upload:
        return 'Upload Invoice';
      case _View.manual:
        return 'Manual Entry';
      case _View.review:
        return 'Check supplier bill';
    }
  }

  Widget _buildBody() {
    switch (_view) {
      case _View.home:
        return _buildHomeView();
      case _View.upload:
        return _buildUploadView();
      case _View.manual:
        return _buildManualEntryView();
      case _View.review:
        final id = _reviewId;
        if (id == null) return const SizedBox.shrink();
        return BillCheckView(
          key: ValueKey(id),
          api: _apiService,
          invoiceId: id,
          initial: _reviewData,
          onDone: (message) {
            _goHome();
            _showNotice(message);
          },
          onOpenBill: _openReview,
          onDiscard: () {
            _apiService.cancelTempUpload(id);
            _goHome();
          },
          onDeleteDraft: () => _deleteSavedDraft(id, fromReview: true),
        );
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Home: two entry points
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildHomeView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          Text(
            tx('Choose an option to begin'),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: CareStockColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tx('Upload a scanned invoice document or enter purchase details manually.'),
            style: TextStyle(fontSize: 13, color: CareStockColors.muted),
          ),
          const SizedBox(height: 28),
          _homeOptionCard(
            key: const Key('option_upload_invoice'),
            icon: Icons.upload_file_rounded,
            title: tx('Upload Invoice'),
            subtitle: tx('Capture a photo, upload an image, or attach a PDF of the supplier invoice.'),
            onTap: () => setState(() {
              _view = _View.upload;
              _uploadError = null;
              _selectedFile = null;
            }),
          ),
          const SizedBox(height: 16),
          _homeOptionCard(
            key: const Key('option_manual_entry'),
            icon: Icons.edit_note_rounded,
            title: tx('Manual Entry'),
            subtitle: tx('Enter supplier details, medicine line items, and totals directly.'),
            onTap: () => setState(() {
              _view = _View.manual;
              _manualError = null;
              _manualSuccess = null;
            }),
          ),
          const SizedBox(height: 32),
          _buildStockSafetyNote(),
        ],
      ),
    );
  }

  Widget _homeOptionCard({
    Key? key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      key: key,
      elevation: 0,
      color: CareStockColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: CareStockColors.line),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: CareStockColors.pistache,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, size: 26, color: CareStockColors.matcha),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(title),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: CareStockColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tx(subtitle),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: CareStockColors.muted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: CareStockColors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStockSafetyNote() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareStockColors.vanilla,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: CareStockColors.line),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 18, color: CareStockColors.matcha),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Stock safety: Uploading or saving a draft does not modify inventory. '
              'Stock changes only after an authorised invoice confirmation.',
              style: TextStyle(
                fontSize: 12,
                color: CareStockColors.muted,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Upload Invoice view
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildUploadView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tx('Choose upload source'),
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: CareStockColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tx('Accepted formats: JPG, JPEG, PNG, PDF — up to 10 MB.'),
            style: TextStyle(fontSize: 12.5, color: CareStockColors.muted),
          ),
          const SizedBox(height: 24),

          // Three source buttons
          Row(
            children: [
              Expanded(
                child: _uploadSourceCard(
                  key: const Key('action_camera_capture'),
                  icon: Icons.camera_alt_outlined,
                  label: tx('Take Photo'),
                  sublabel: 'Camera',
                  onTap: _openCamera,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _uploadSourceCard(
                  key: const Key('action_gallery_upload'),
                  icon: Icons.image_outlined,
                  label: tx('Upload Image'),
                  sublabel: 'JPG / PNG',
                  onTap: _pickImage,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _uploadSourceCard(
                  key: const Key('action_pdf_upload'),
                  icon: Icons.picture_as_pdf_outlined,
                  label: tx('Upload PDF'),
                  sublabel: 'PDF document',
                  onTap: _pickPdf,
                ),
              ),
            ],
          ),

          if (_pages.isNotEmpty && !_isUploading) ...[
            const SizedBox(height: 16),
            Row(
              key: const Key('pages_waiting'),
              children: [
                Expanded(
                  child: Text(
                    tx('${_pages.length} page(s) kept. Choose the next page above, or read the bill now.'),
                    style: const TextStyle(fontSize: 12.5, color: CareStockColors.ink),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(_pages.clear),
                  child: Text(tx('Clear')),
                ),
                FilledButton(
                  key: const Key('read_kept_pages'),
                  onPressed: () => _startUpload(_pages.removeLast()),
                  child: Text(tx('Read bill')),
                ),
              ],
            ),
          ],

          // Selected file or empty status card
          if (_selectedFile != null) ...[
            const SizedBox(height: 20),
            _selectedFileCard(_selectedFile!),
          ] else if (_uploadError != null) ...[
            const SizedBox(height: 20),
            Container(
              key: const Key('file_selection_status'),
              child: _errorBanner(_uploadError!),
            ),
          ] else ...[
            const SizedBox(height: 20),
            Container(
              key: const Key('file_selection_status'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: CareStockColors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: CareStockColors.line),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    color: CareStockColors.muted,
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Text(
                    tx('No file selected'),
                    style: TextStyle(
                      fontSize: 13,
                      color: CareStockColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Upload progress
          if (_isUploading) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _selectedFile?.progress,
              backgroundColor: CareStockColors.almond,
              valueColor: const AlwaysStoppedAnimation<Color>(
                CareStockColors.matcha,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tx('Uploading… please wait.'),
              style: TextStyle(fontSize: 12, color: CareStockColors.muted),
            ),
          ],

          // The saved bill this upload matches, with what can be done about it.
          if (_duplicateInvoiceId != null) ...[
            const SizedBox(height: 16),
            _duplicatePanel(),
          ],

          // Retry button on error (a matching saved bill always refuses a retry)
          if (_selectedFile?.status == InvoiceUploadStatus.error && _duplicateInvoiceId == null) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              key: const Key('retry_invoice_upload_button'),
              onPressed: () {
                if (_selectedFile != null) _startUpload(_selectedFile!);
              },
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tx('Retry upload')),
              style: OutlinedButton.styleFrom(
                foregroundColor: CareStockColors.matcha,
                side: const BorderSide(color: CareStockColors.matcha),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],

          const SizedBox(height: 28),
          _buildStockSafetyNote(),
        ],
      ),
    );
  }

  Widget _uploadSourceCard({
    required Key key,
    required IconData icon,
    required String label,
    required String sublabel,
    required VoidCallback onTap,
  }) {
    return Card(
      key: key,
      elevation: 0,
      color: CareStockColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: CareStockColors.line),
      ),
      child: InkWell(
        onTap: (_isSelecting || _isUploading) ? null : onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 30, color: CareStockColors.matcha),
              const SizedBox(height: 10),
              Text(
                tx(label),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: CareStockColors.ink,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                tx(sublabel),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: CareStockColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectedFileCard(InvoiceFileItem item) {
    final isUploaded = item.status == InvoiceUploadStatus.uploaded;
    final isError = item.status == InvoiceUploadStatus.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const Key('file_selection_status'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isUploaded
                ? CareStockColors.pistache.withValues(alpha: 0.4)
                : isError
                ? const Color(0xFFF6E5E2)
                : CareStockColors.vanilla,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isUploaded
                  ? CareStockColors.matcha
                  : isError
                  ? CareStockColors.danger
                  : CareStockColors.line,
            ),
          ),
          child: Row(
            children: [
              Icon(
                isUploaded
                    ? Icons.check_circle_rounded
                    : isError
                    ? Icons.error_outline_rounded
                    : Icons.attach_file_rounded,
                color: isUploaded
                    ? CareStockColors.matcha
                    : isError
                    ? CareStockColors.danger
                    : CareStockColors.muted,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(item.fileName),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: CareStockColors.ink,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${item.formattedSize} · ${tx(item.sourceLabel)}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: CareStockColors.muted,
                      ),
                    ),
                    if (item.errorMessage != null)
                      Text(
                        tx(item.errorMessage!),
                        style: const TextStyle(
                          fontSize: 11,
                          color: CareStockColors.danger,
                        ),
                      ),
                  ],
                ),
              ),
              if (isUploaded)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: CareStockColors.matcha,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'UPLOADED',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (isUploaded) ...[
          const SizedBox(height: 12),
          if (_isOcrProcessing)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: CareStockColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: CareStockColors.line),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(CareStockColors.matcha)),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      tx('Reading the bill. This can take up to a minute.'),
                      style: TextStyle(fontSize: 12, color: CareStockColors.ink, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            )
          else if (_retakePhoto)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF6E5E2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: CareStockColors.danger),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: CareStockColors.danger, size: 20),
                      SizedBox(width: 8),
                      Text(
                        tx('Take the photo again'),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: CareStockColors.danger),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tx(_ocrError ?? ''),
                    style: TextStyle(fontSize: 11.5, color: CareStockColors.ink, height: 1.3),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('reupload_clear_image_button'),
                          onPressed: () {
                            setState(() {
                              _selectedFile = null;
                              _ocrError = null;
                              _retakePhoto = false;
                            });
                          },
                          icon: const Icon(Icons.refresh_rounded, size: 16, color: CareStockColors.danger),
                          label: Text(tx('Retake photo'), style: TextStyle(fontSize: 11.5, color: CareStockColors.danger, fontWeight: FontWeight.bold)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: CareStockColors.danger),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          key: const Key('switch_to_manual_entry_button'),
                          onPressed: () => setState(() => _view = _View.manual),
                          icon: const Icon(Icons.edit_note_rounded, size: 16, color: Colors.white),
                          label: Text(tx('Manual Entry'), style: TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: CareStockColors.matcha,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else ...[
            if (_ocrError != null) ...[
              _errorBanner(_ocrError!),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('review_extracted_invoice_btn'),
                onPressed: () => _startOcrProcessing(item.invoiceId ?? ''),
                icon: const Icon(Icons.rate_review_rounded, size: 18, color: Colors.white),
                label: Text(
                  tx('Read this bill'),
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                ),
                style: ElevatedButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: CareStockColors.matcha,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Future<void> _startOcrProcessing(String invoiceId) async {
    setState(() {
      _isOcrProcessing = true;
      _ocrError = null;
      _retakePhoto = false;
    });
    final reply = await _apiService.scanBill(invoiceId);
    if (!mounted) return;
    setState(() => _isOcrProcessing = false);
    if (reply.success) return _openReview(invoiceId, data: reply.data);
    // Nothing from a photo that has to be taken again is kept.
    final retake = reply.code == 'RETAKE_PHOTO';
    if (retake) _apiService.cancelTempUpload(invoiceId);
    setState(() {
      _ocrError = reply.errorMessage;
      _retakePhoto = retake;
    });
  }

  Widget _errorBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF6E5E2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: CareStockColors.danger.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: CareStockColors.danger,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tx(message),
              style: const TextStyle(
                fontSize: 12.5,
                color: CareStockColors.danger,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Manual Entry view
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildManualEntryView() {
    return Container(
      key: const Key('manual_invoice_entry_section'),
      child: Form(
        key: _manualFormKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tx('Supplier Details'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: CareStockColors.muted,
                ),
              ),
              const SizedBox(height: 12),
              _field(
                key: const Key('manual_supplier_name'),
                controller: _manualSupplierCtrl,
                label: tx('Supplier / Distributor Name *'),
                hint: tx('e.g. Sunrise Distributors'),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Supplier name is required'
                    : null,
              ),
              const SizedBox(height: 12),
              _field(
                key: const Key('manual_supplier_gstin'),
                controller: _manualGstinCtrl,
                label: tx('Supplier GSTIN (optional)'),
                hint: tx('e.g. 36ABCDE1234F1Z5'),
              ),

              const SizedBox(height: 24),
              Text(
                tx('Invoice Details'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: CareStockColors.muted,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      key: const Key('manual_invoice_number'),
                      controller: _manualInvoiceNumCtrl,
                      label: tx('Invoice Number *'),
                      hint: tx('e.g. INV-2024-0042'),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Invoice number is required'
                          : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      key: const Key('manual_invoice_date'),
                      controller: _manualInvoiceDateCtrl,
                      label: tx('Invoice Date'),
                      hint: 'YYYY-MM-DD',
                      keyboard: TextInputType.datetime,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(
                key: const Key('manual_po_ref'),
                controller: _manualPoRefCtrl,
                label: tx('Purchase Order Reference (optional)'),
                hint: tx('PO number if applicable'),
              ),

              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx('Medicine / Product Line Items'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: CareStockColors.muted,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('add_manual_invoice_line'),
                    onPressed: _addManualLine,
                    icon: const Icon(Icons.add_circle_outline, size: 18),
                    label: Text(tx('Add Item')),
                    style: TextButton.styleFrom(
                      foregroundColor: CareStockColors.matcha,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Manual Line items (completely separate from OCR review lines)
              ..._manualLines.asMap().entries.map((entry) {
                final idx = entry.key;
                final l = entry.value;
                return _buildLineCard(idx, l);
              }),

              const SizedBox(height: 24),
              Text(
                tx('Invoice Totals'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: CareStockColors.muted,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      key: const Key('manual_subtotal'),
                      controller: _manualSubtotalCtrl,
                      label: tx('Subtotal (₹)'),
                      hint: '0.00',
                      keyboard: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      key: const Key('manual_tax_total'),
                      controller: _manualTaxTotalCtrl,
                      label: tx('Tax Amount (₹)'),
                      hint: '0.00',
                      keyboard: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      key: const Key('manual_round_off'),
                      controller: _manualRoundOffCtrl,
                      label: tx('Round Off (₹)'),
                      hint: '0.00',
                      keyboard: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      key: const Key('manual_grand_total'),
                      controller: _manualGrandTotalCtrl,
                      label: tx('Grand Total (₹)'),
                      hint: '0.00',
                      keyboard: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _field(
                key: const Key('manual_notes'),
                controller: _manualNotesCtrl,
                label: tx('Notes (optional)'),
                hint: tx('Any additional remarks'),
                maxLines: 2,
              ),

              if (_manualError != null) ...[
                const SizedBox(height: 16),
                _errorBanner(_manualError!),
              ],
              if (_manualSuccess != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: CareStockColors.pistache,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: CareStockColors.matcha.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_outline_rounded,
                        color: CareStockColors.matcha,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tx(_manualSuccess!),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: CareStockColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_manualInvoiceId != null) ...[
                  const SizedBox(height: 10),
                  FilledButton(
                    key: const Key('check_manual_bill'),
                    onPressed: () => _openReview(_manualInvoiceId!),
                    child: Text(tx('Check bill and add stock')),
                  ),
                ],
              ],

              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('save_manual_invoice_draft'),
                  onPressed: _isSavingManual ? null : _saveManualInvoice,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CareStockColors.matcha,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isSavingManual
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation(Colors.white),
                          ),
                        )
                      : Text(
                          tx('Save Invoice'),
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                ),
              ),
              const SizedBox(height: 16),
              _buildStockSafetyNote(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLineCard(int idx, _LineControllers l) {
    return Container(
      key: Key('manual_invoice_line_$idx'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CareStockColors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: CareStockColors.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                tx('Item ${idx + 1}'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: CareStockColors.matcha,
                ),
              ),
              const Spacer(),
              if (_manualLines.length > 1)
                IconButton(
                  key: Key('remove_manual_invoice_line_$idx'),
                  onPressed: () => _removeManualLine(idx),
                  icon: const Icon(
                    Icons.remove_circle_outline,
                    color: CareStockColors.danger,
                    size: 20,
                  ),
                  tooltip: tx('Remove item'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
            ],
          ),
          const SizedBox(height: 10),
          // 1. Medicine Name
          _field(
            key: Key('manual_line_${idx}_medicine'),
            controller: l.medicineName,
            label: tx('Medicine Name *'),
            hint: tx('e.g. Paracetamol 500 mg'),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Required' : null,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              // 2. Quantity
              Expanded(
                child: _field(
                  key: Key('manual_line_${idx}_quantity'),
                  controller: l.receivedQty,
                  label: tx('Quantity *'),
                  hint: '0',
                  keyboard: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    final q = double.tryParse(l.receivedQty.text) ?? 0;
                    final r = double.tryParse(l.purchaseRate.text) ?? 0;
                    l.lineTotal.text = (q * r).toStringAsFixed(2);
                    _recalculateManualTotals();
                  },
                  validator: (v) {
                    final n = double.tryParse(v ?? '');
                    return (n == null || n <= 0) ? 'Enter valid qty' : null;
                  },
                ),
              ),
              const SizedBox(width: 10),
              // 3. Expiry Date
              Expanded(
                child: _field(
                  key: Key('manual_line_${idx}_expiry'),
                  controller: l.expiryDate,
                  label: tx('Expiry Date *'),
                  hint: tx('YYYY-MM or YYYY-MM-DD'),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Required'
                      : expiryProblem(v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              // 4. Batch Number
              Expanded(
                child: _field(
                  key: Key('manual_line_${idx}_batch'),
                  controller: l.batchNumber,
                  label: tx('Batch Number *'),
                  hint: tx('e.g. B2024001'),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Required' : null,
                ),
              ),
              const SizedBox(width: 10),
              // 5. Purchase Rate
              Expanded(
                child: _field(
                  key: Key('manual_line_${idx}_unit_price'),
                  controller: l.purchaseRate,
                  label: tx('Purchase Rate (₹) *'),
                  hint: '0.00',
                  keyboard: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    final q = double.tryParse(l.receivedQty.text) ?? 0;
                    final r = double.tryParse(l.purchaseRate.text) ?? 0;
                    l.lineTotal.text = (q * r).toStringAsFixed(2);
                    _recalculateManualTotals();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              // 6. MRP
              Expanded(
                child: _field(
                  key: Key('manual_line_${idx}_mrp'),
                  controller: l.mrp,
                  label: tx('MRP (₹)'),
                  hint: '0.00',
                  keyboard: const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
              const SizedBox(width: 10),
              // 7. Line Total
              Expanded(
                child: _field(
                  key: Key('manual_line_${idx}_line_total'),
                  controller: l.lineTotal,
                  label: tx('Line Total (₹) *'),
                  hint: '0.00',
                  keyboard: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => _recalculateManualTotals(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _field({
    Key? key,
    required TextEditingController controller,
    required String label,
    String? hint,
    TextInputType? keyboard,
    int maxLines = 1,
    String? Function(String?)? validator,
    void Function(String)? onChanged,
  }) {
    return TextFormField(
      key: key,
      controller: controller,
      keyboardType: keyboard,
      maxLines: maxLines,
      validator: validator,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13.5, color: CareStockColors.ink),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(
          fontSize: 12.5,
          color: CareStockColors.muted,
        ),
        hintStyle: const TextStyle(
          fontSize: 12.5,
          color: CareStockColors.muted,
        ),
        isDense: true,
        filled: true,
        fillColor: CareStockColors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: CareStockColors.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: CareStockColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(
            color: CareStockColors.matcha,
            width: 1.5,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: CareStockColors.danger),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 11,
        ),
      ),
    );
  }

  Widget _buildNoticeBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: const Color(0xFFDCE6D6),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: Color(0xFF0B4F3A),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tx(_notice!),
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF0B4F3A),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _notice = null),
            child: const Icon(
              Icons.close_rounded,
              size: 16,
              color: Color(0xFF0B4F3A),
            ),
          ),
        ],
      ),
    );
  }
}
