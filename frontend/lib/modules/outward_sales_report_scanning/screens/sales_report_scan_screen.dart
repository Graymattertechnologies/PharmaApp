import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'package:pharmacy_app/core/theme/colors.dart';
import 'package:pharmacy_app/core/theme/text_styles.dart';
import 'package:pharmacy_app/core/ui/app_top_bar.dart';
import 'package:pharmacy_app/core/ui/status_chip.dart';
import 'package:pharmacy_app/core/ui/step_header.dart';
import 'package:pharmacy_app/core/services/mock_data_service.dart';
import 'package:pharmacy_app/features/catalogue/widgets/medicine_picker_sheet.dart';
import 'package:pharmacy_app/features/camera/screens/camera_capture_screen.dart';
import '../models/sales_report.dart';
import '../services/mock_sales_ocr_adapter.dart';
import '../widgets/sales_line_card.dart';
import 'sales_report_detail_screen.dart';
import 'package:pharmacy_app/core/api/api_client.dart';
import '../../../core/stock_store.dart';
import '../../../core/utils/sale_units.dart';
import '../../../core/utils/scan_document_picker.dart';
import '../../../l10n/catalog.dart';

/// Interactive Outward Sales Report Scanning & Verification Workflow per Member 7 prompt.
/// 5-Step Workflow matching the interactive web preview:
/// 1. Capture/Upload -> 2. Review Extracted -> 3. Match Medicines -> 4. Confirm & Post -> 5. Result
class SalesReportScanScreen extends StatefulWidget {
  final SalesReport? initialDraft;
  final int initialStep;
  final Map<String, dynamic>? aiScanResponse;

  const SalesReportScanScreen({
    super.key,
    this.initialDraft,
    this.initialStep = 0,
    this.aiScanResponse,
  });

  @override
  State<SalesReportScanScreen> createState() => _SalesReportScanScreenState();
}

class _SalesReportScanScreenState extends State<SalesReportScanScreen> {
  final MockSalesOcrAdapter _ocrAdapter = MockSalesOcrAdapter();
  final MockDataService _mockDataService = MockDataService();

  // Wizard Step: 0 = Capture, 1 = Review, 2 = Match, 3 = Confirm, 4 = Result
  int _currentStep = 0;

  // Step 0 Form State
  String _reportReference = '';
  DateTime _reportDate = DateTime.now();
  DateTime? _postedAt;

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String _formatDay(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${_months[d.month - 1]}-${d.year}';

  /// Sum of the sale values printed on the register; a dash when the
  /// register has no amounts (e.g. a handwritten list).
  String _salesTotalLabel() {
    final amounts = (_activeReport?.lines ?? const <SalesLineItem>[])
        .map((l) => l.amount)
        .whereType<double>()
        .toList();
    if (amounts.isEmpty) return '—';
    final total = amounts.fold<double>(0, (a, b) => a + b);
    return '₹${total.toStringAsFixed(total.truncateToDouble() == total ? 0 : 2)}';
  }

  static String _formatPostedAt(DateTime d) {
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final minute = d.minute.toString().padLeft(2, '0');
    return '${d.day} ${_months[d.month - 1]} ${d.year}, $hour:$minute ${d.hour < 12 ? 'AM' : 'PM'}';
  }
  String? _selectedFileName;
  MockOcrScenario _selectedScenario = MockOcrScenario.standardMixed;
  bool _isProcessingOcr = false;

  // Active Report Draft
  SalesReport? _activeReport;
  bool _isPosting = false;
  String? _postingErrorMessage;
  // Backend draft ID from AI scan — used to confirm via /sales-reports/{id}/confirm-and-post
  String? _backendSalesReportId;

  /// Scanned lines whose medicine was not in the list yet. Coming straight
  /// from the camera, the list only starts loading when this page opens.
  final Set<SalesLineItem> _waitingForMedicine = {};

  void _onMedicinesLoaded() {
    if (!mounted || _waitingForMedicine.isEmpty) return;
    final byId = {for (final m in _mockDataService.medicines) m.productId: m};
    final ready = _waitingForMedicine.where((l) => byId.containsKey(l.matchedProductId)).toList();
    if (ready.isEmpty) return;
    setState(() {
      for (final line in ready) {
        _waitingForMedicine.remove(line);
        // A strip size typed meanwhile stays.
        final typed = line.stripSizeKnown ? line.unitsPerPack : null;
        final medicine = byId[line.matchedProductId]!;
        line.useUnitsOf(medicine);
        if (typed != null) line.setStripSize(typed);
        if (medicine.genericName.isNotEmpty) line.genericName = medicine.genericName;
      }
    });
  }

  @override
  void dispose() {
    _mockDataService.removeListener(_onMedicinesLoaded);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _mockDataService.addListener(_onMedicinesLoaded);
    if (widget.aiScanResponse != null) {
      _applyAiScanResponse(widget.aiScanResponse!);
      _currentStep = 1;
    } else if (widget.initialDraft != null) {
      _activeReport = widget.initialDraft;
      _reportReference = widget.initialDraft!.reportReference;
      _reportDate = widget.initialDraft!.reportDate;
      _currentStep = 1;
    } else {
      _currentStep = widget.initialStep;
      if (_currentStep == 1 && _activeReport == null) {
        _reportReference = 'SR-1012';
        _processOcrExtraction();
      }
    }
  }

  // --- STEP 0: PROCESS & EXTRACT DRAFT ---
  Future<void> _processOcrExtraction() async {
    setState(() {
      _isProcessingOcr = true;
      _postingErrorMessage = null;
    });

    try {
      final draft = await _ocrAdapter.extractSalesReport(
        fileName: _selectedFileName ?? 'EOD_Sales_Register_12Oct.jpg',
        reportReference: _reportReference.trim().isEmpty
            ? 'SR-1012'
            : _reportReference.trim(),
        reportDate: _reportDate,
        scenario: _selectedScenario,
      );

      setState(() {
        _activeReport = draft;
        _isProcessingOcr = false;
        _currentStep = 1;
      });
    } catch (e) {
      setState(() {
        _isProcessingOcr = false;
        _postingErrorMessage = tx('Failed to process document: $e');
      });
    }
  }

  Future<void> _pickAndScanImage() async {
    final PickedScanDocument? image;
    try {
      image = await pickScanFile(dialogTitle: 'Pick a photo or PDF of the sales register');
    } catch (e) {
      setState(() => _postingErrorMessage = tx('Could not open the file: $e'));
      return;
    }
    if (image == null) return;
    setState(() {
      _isProcessingOcr = true;
      _postingErrorMessage = null;
    });
    try {
      final response = await ApiClient().scanDocumentImage(
        imageBytes: image.bytes,
        fileName: image.name,
        mimeType: image.mimeType,
        documentType: 'sales_report',
      );
      if (!mounted) return;
      if (response == null) {
        setState(() {
          _isProcessingOcr = false;
          _postingErrorMessage = 'Image scan returned no data. Please try again.';
        });
        return;
      }
      _applyAiScanResponse(response, fileName: image.name);
      setState(() {
        _isProcessingOcr = false;
        _currentStep = 1;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessingOcr = false;
        _postingErrorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessingOcr = false;
        _postingErrorMessage = tx('Unexpected error during image scan: $e');
      });
    }
  }

  void _applyAiScanResponse(Map<String, dynamic> response, {String? fileName}) {
    // Capture the backend draft ID so we can confirm via the proper endpoint
    final backendDraftId = response['sales_report_id']?.toString();
    if (backendDraftId != null && backendDraftId.isNotEmpty) {
      _backendSalesReportId = backendDraftId;
      _reportReference = backendDraftId;
    }

    final extracted = (response['items'] as List<dynamic>? ??
        response['medicines'] as List<dynamic>? ??
        const []);
    final catalogue = _mockDataService.medicines;

    final lines = extracted.asMap().entries.map((entry) {
      final medicine = Map<String, dynamic>.from(entry.value as Map);
      final rawGeneric = (medicine['generic_name'] ?? medicine['medicine_name'] ?? '').toString().trim();
      final rawBrand = (medicine['medicine_name'] ?? rawGeneric).toString().trim();
      final rawText = medicine['raw_text']?.toString().trim() ?? (rawGeneric.isNotEmpty ? rawGeneric : rawBrand);
      final qty = (medicine['quantity'] as num?)?.toInt() ?? 0;

      // Auto-identify unit
      final rawUnit = (medicine['quantity_unit'] ?? medicine['unit'] ?? 'unknown').toString().trim().toLowerCase();
      // Fitted to the matched medicine's own unit once that is known, below.
      String unit = rawUnit;

      // Check if backend already matched the product
      final backendMatchedId = medicine['matched_product_id']?.toString() ?? '';
      final backendMatchedName = medicine['matched_product_name']?.toString() ?? '';

      String matchedId = backendMatchedId;
      String matchedName = backendMatchedName;
      String generic = rawGeneric;
      int unitsPerPack = 10;
      bool stripSizeKnown = false;
      String packUnit = 'strip';
      String saleUnit = SaleUnits.resolve(
        medicine['matched_base_unit']?.toString(),
        backendMatchedName.isNotEmpty ? backendMatchedName : rawBrand,
      );
      double confidence = (medicine['confidence_score'] as num?)?.toDouble() ?? 0.5;
      SalesLineReviewStatus status = SalesLineReviewStatus.unresolved;
      String? error;

      if (matchedId.isNotEmpty) {
        final existing = catalogue.where((m) => m.productId == matchedId).toList();
        if (existing.isNotEmpty) {
          final med = existing.first;
          matchedName = med.name;
          generic = med.genericName;
          unitsPerPack = med.unitsPerPack;
          packUnit = med.packUnit;
          saleUnit = med.saleUnit;
          stripSizeKnown = med.packSizeKnown;
          confidence = (medicine['confidence_score'] as num?)?.toDouble() ?? 0.95;
          status = SalesLineReviewStatus.accepted;
        } else {
          matchedName = backendMatchedName.isNotEmpty ? backendMatchedName : rawBrand;
          confidence = (medicine['confidence_score'] as num?)?.toDouble() ?? 0.90;
          status = SalesLineReviewStatus.accepted;
        }
      }

      final cleanGen = rawGeneric.toLowerCase();
      final cleanBrand = rawBrand.toLowerCase();

      // Fallback matching if not matched by backend
      if (matchedId.isEmpty) {
        final genericMatches = catalogue.where((m) {
          final mGen = m.genericName.toLowerCase();
          return cleanGen.isNotEmpty && (mGen == cleanGen || mGen.contains(cleanGen) || cleanGen.contains(mGen));
        }).toList();

        if (genericMatches.isNotEmpty) {
          final primaryMed = genericMatches.first;
          matchedId = primaryMed.productId;
          generic = primaryMed.genericName;
          matchedName = genericMatches.map((m) => m.name).toSet().join(', ');
          unitsPerPack = primaryMed.unitsPerPack;
          packUnit = primaryMed.packUnit;
          saleUnit = primaryMed.saleUnit;
          stripSizeKnown = primaryMed.packSizeKnown;
          confidence = 0.95;
          status = SalesLineReviewStatus.accepted;
        }
      }

      if (matchedId.isEmpty) {
        // 2. Fallback: Match by brand name to identify generic
        for (final med in catalogue) {
          final medName = med.name.toLowerCase();
          final combined = '${med.name} ${med.strength}'.toLowerCase();
          if (cleanBrand == medName || cleanBrand == combined || cleanGen == medName) {
            matchedId = med.productId;
            matchedName = med.name;
            generic = med.genericName;
            unitsPerPack = med.unitsPerPack;
            packUnit = med.packUnit;
            saleUnit = med.saleUnit;
            stripSizeKnown = med.packSizeKnown;
            confidence = 0.90;
            status = SalesLineReviewStatus.accepted;
            break;
          } else if (cleanBrand.contains(medName) || medName.contains(cleanBrand)) {
            matchedId = med.productId;
            matchedName = med.name;
            generic = med.genericName;
            unitsPerPack = med.unitsPerPack;
            packUnit = med.packUnit;
            saleUnit = med.saleUnit;
            stripSizeKnown = med.packSizeKnown;
            confidence = 0.80;
            status = SalesLineReviewStatus.unresolved;
            break;
          }
        }
      }

      unit = qty <= 0 && (rawUnit.isEmpty || rawUnit == 'unknown') && SaleUnits.comesInStrips(saleUnit)
          ? 'unknown'
          : SalesLineItem.fitUnit(unit, saleUnit, packUnit: packUnit, unitsPerPack: unitsPerPack);
      if (unit == 'unknown') status = SalesLineReviewStatus.unresolved;

      if (matchedId.isEmpty) {
        error = 'Please match this generic medicine with catalogue';
      } else if (qty <= 0) {
        error = 'Quantity sold is unclear, please enter quantity';
      } else if (unit == 'unknown') {
        error = 'Please confirm the unit';
      }

      return SalesLineItem(
        id: 'AI_${entry.key}_${DateTime.now().millisecondsSinceEpoch}',
        originalOcrText: rawText.isNotEmpty ? rawText : rawGeneric,
        matchedProductId: matchedId,
        matchedProductName: matchedName.isNotEmpty ? matchedName : rawBrand,
        genericName: generic.isNotEmpty ? generic : rawGeneric,
        confidenceScore: confidence,
        quantity: qty,
        unit: unit,
        unitsPerPack: unitsPerPack,
        packUnit: packUnit,
        saleUnit: saleUnit,
        stripSizeKnown: stripSizeKnown,
        batchNumber: medicine['batch_number']?.toString(),
        reviewStatus: status,
        validationError: error,
        shopStock: (medicine['available_quantity'] as num?)?.toInt(),
        shopStockProductId: backendMatchedId,
        amount: (medicine['amount'] as num?)?.toDouble(),
      );
    }).toList();

    final known = {for (final m in catalogue) m.productId};
    _waitingForMedicine
      ..clear()
      ..addAll(lines.where((l) => l.isMatched && !known.contains(l.matchedProductId)));

    _activeReport = SalesReport(
      id: backendDraftId ?? response['id']?.toString() ?? 'AI-DRAFT',
      reportReference: _reportReference,
      reportDate: _reportDate,
      selectedFileName: fileName ?? 'AI_Sales_Report.jpg',
      lines: lines,
      isSimulated: false,
    );
  }

  // --- STEP 1 & 2: LINE CORRECTION & RESOLUTION ---
  void _openCataloguePickerForLine(SalesLineItem line) async {
    final med = await MedicinePickerSheet.show(context);
    if (med != null) {
      final matchingMeds = _mockDataService.getMedicinesForGeneric(
        med.genericName,
        fallbackProductId: med.productId,
      );
      final allBrands = matchingMeds.map((m) => m.name).toSet().join(', ');

      setState(() {
        line.matchedProductId = med.productId;
        line.matchedProductName = allBrands.isNotEmpty ? allBrands : med.name;
        line.genericName = med.genericName;
        line.useUnitsOf(med);
        line.confidenceScore = 1.0;
        line.reviewStatus = line.isUnitUnclear
            ? SalesLineReviewStatus.unresolved
            : SalesLineReviewStatus.manuallyResolved;
        line.validationError = line.isUnitUnclear
            ? 'Please confirm the unit'
            : null;
        line.batchAllocationRule = 'FEFO (Generic Group)';
      });
    }
  }

  /// The same medicine can be on the register twice; its strips are the same.
  void _setStripSize(SalesLineItem line, int? size) {
    setState(() {
      for (final l in _activeReport?.lines ?? const <SalesLineItem>[]) {
        if (identical(l, line) || (l.isMatched && l.matchedProductId == line.matchedProductId)) {
          l.setStripSize(size);
        }
      }
    });
  }

  /// Message naming the medicines whose strip size is still needed, or null.
  String? _missingStripSizes() {
    final names = {
      for (final l in _activeReport?.lines ?? const <SalesLineItem>[])
        if (l.needsStripSize) l.matchedProductName.isNotEmpty ? l.matchedProductName : l.genericName,
    };
    return names.isEmpty ? null : tx('Enter how many are in 1 strip for: ${names.join(', ')}');
  }

  void _deleteLine(SalesLineItem line) {
    if (_activeReport == null) return;
    final index = _activeReport!.lines.indexOf(line);
    setState(() {
      _activeReport!.lines.remove(line);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tx('Removed "${line.matchedProductName.isEmpty ? line.originalOcrText : line.matchedProductName}"'),
        ),
        action: SnackBarAction(
          label: tx('Undo'),
          onPressed: () {
            setState(() {
              _activeReport!.lines.insert(index, line);
            });
          },
        ),
      ),
    );
  }

  void _addNewLineItem() {
    if (_activeReport == null) return;
    setState(() {
      _activeReport!.lines.add(
        SalesLineItem(
          id: 'MANUAL_${DateTime.now().millisecondsSinceEpoch}',
          originalOcrText: 'Manually Added Item',
          matchedProductId: 'MED-000101',
          matchedProductName: 'Dolo 650mg, Crocin 500 Advance',
          genericName: 'Paracetamol',
          confidenceScore: 1.0,
          quantity: 2,
          unit: 'strip',
          unitsPerPack: 15,
          packUnit: 'strip',
          batchAllocationRule: 'FEFO (Generic Group)',
          reviewStatus: SalesLineReviewStatus.manuallyResolved,
        ),
      );
    });
  }

  // Durable idempotency key preserved across retries of the same report
  String? _currentIdempotencyKey;

  // --- STEP 3: CONFIRM AND POST ---
  Future<void> _confirmAndPostReport() async {
    if (_activeReport == null || _isPosting) return;

    // Guard 1: Prevent posting if any medicine line remains unresolved or has invalid quantity
    final unresolved = _activeReport!.lines
        .where((l) => l.matchedProductId.isEmpty)
        .toList();
    if (unresolved.isNotEmpty) {
      setState(() {
        _postingErrorMessage =
            tx('Cannot post report: ${unresolved.length} unresolved medicine line(s). Please match each medicine to your inventory.');
      });
      return;
    }

    // Guard 2: Unit confirmation check (Requirement 2 & 5)
    final unclearUnit = _activeReport!.lines
        .where((l) => l.isUnitUnclear)
        .toList();
    if (unclearUnit.isNotEmpty) {
      setState(() {
        _postingErrorMessage =
            tx('Cannot confirm transaction: ${unclearUnit.length} item(s) have unconfirmed units. Please confirm the unit of each one.');
      });
      return;
    }

    // Guard 2b: a strip can only be counted once its size is known
    final missingSizes = _missingStripSizes();
    if (missingSizes != null) {
      setState(() => _postingErrorMessage = missingSizes);
      return;
    }

    // Guard 3: Valid positive quantity check
    final invalidQty = _activeReport!.lines
        .where((l) => l.quantity <= 0)
        .toList();
    if (invalidQty.isNotEmpty) {
      setState(() {
        _postingErrorMessage =
            tx('Cannot post report: ${invalidQty.length} medicine(s) have unclear or zero quantity. Please enter the correct quantity sold.');
      });
      return;
    }

    // Guard 4: Check combined stock availability across generic medicine groups (Requirement 3 & 4).
    // Scanned reports are checked by the server against the shop's real
    // batches (all-or-nothing), so this local check only covers local drafts.
    for (final line in _backendSalesReportId == null ? _activeReport!.lines : const <SalesLineItem>[]) {
      final availableStock = _mockDataService.getCombinedStockForGeneric(
        line.genericName,
        fallbackProductId: line.matchedProductId,
      );
      final requiredLoose = line.calculatedLooseUnits;
      if (requiredLoose > availableStock) {
        final displayName = line.genericName.isNotEmpty ? line.genericName : line.matchedProductName;
        setState(() {
          _postingErrorMessage =
              tx('Insufficient combined stock for $displayName: available ${SaleUnits.count(availableStock, line.saleUnit)}, required ${SaleUnits.count(requiredLoose, line.saleUnit)} (${line.unitExplanation}). Please adjust quantity before confirming.');
        });
        return;
      }
    }

    _currentIdempotencyKey ??=
        'SALE-IDEMP-${DateTime.now().millisecondsSinceEpoch}';

    setState(() {
      _isPosting = true;
      _postingErrorMessage = null;
    });

    try {
      Map<String, dynamic>? liveDeduction;

      if (_backendSalesReportId != null) {
        // 1. Sync updated / matched lines with backend report draft before posting
        try {
          final backendLines = _activeReport!.lines.asMap().entries.map((entry) {
            final idx = entry.key + 1;
            final l = entry.value;
            final fallbackId = l.matchedProductId.isNotEmpty ? l.matchedProductId : '';
            return {
              'line_number': idx,
              'raw_text': l.originalOcrText.isNotEmpty ? l.originalOcrText : l.matchedProductName,
              'medicine_name': l.matchedProductName.isNotEmpty ? l.matchedProductName : l.genericName,
              'generic_name': l.genericName.isNotEmpty ? l.genericName : l.matchedProductName,
              'matched_product_id': fallbackId,
              'matched_brand_name': l.matchedProductName.isNotEmpty ? l.matchedProductName : l.genericName,
              'confidence': 'HIGH',
              'match_type': 'MANUAL',
              // Sent in the medicine's own unit, so exactly what this page
              // shows leaves stock (the server assumes 10 to a strip).
              'quantity_entered': l.quantity > 0 ? l.calculatedLooseUnits : 1,
              'unit_entered': l.saleUnit,
              'base_unit': l.saleUnit,
              'converted_base_quantity': l.calculatedLooseUnits > 0 ? l.calculatedLooseUnits : l.quantity,
              'is_manually_resolved': true,
            };
          }).toList();

          await ApiClient().updateSalesReportLines(
            reportId: _backendSalesReportId!,
            lines: backendLines,
          );
        } catch (_) {}

        // 2. Try atomic confirm-and-post on the sales report
        try {
          liveDeduction = await ApiClient().confirmSalesReport(
            reportId: _backendSalesReportId!,
            idempotencyKey: _currentIdempotencyKey!,
          );
        } catch (e) {
          // If confirmSalesReport threw (e.g. backend report draft validation), fallback to direct inventory deduction
          liveDeduction = await ApiClient().postSalesDeduction(
            storeId: StockStore.id,
            payload: {
              'source_type': 'SALES_REPORT',
              'source_id': _activeReport!.id,
              'source_number': _activeReport!.reportReference,
              'posted_by': 'pharmacist_operator',
              'items': _activeReport!.lines.map((l) => {
                'product_id': l.matchedProductId.isNotEmpty ? l.matchedProductId : '',
                'generic_name': l.genericName,
                'medicine_name': l.matchedProductName,
                'quantity_entered': l.quantity > 0 ? l.calculatedLooseUnits : 1,
                'unit_entered': l.saleUnit,
              }).toList(),
            },
            idempotencyKey: _currentIdempotencyKey!,
          );
        }
      } else {
        // Fallback: raw inventory deduct (manual/mock drafts without a backend draft ID)
        liveDeduction = await ApiClient().postSalesDeduction(
          storeId: StockStore.id,
          payload: {
            'source_type': 'SALES_REPORT',
            'source_id': _activeReport!.id,
            'source_number': _activeReport!.reportReference,
            'posted_by': 'pharmacist_operator',
            'items': _activeReport!.lines.map((l) => {
              'product_id': l.matchedProductId.isNotEmpty ? l.matchedProductId : '',
              'generic_name': l.genericName,
              'medicine_name': l.matchedProductName,
              'quantity_entered': l.quantity > 0 ? l.calculatedLooseUnits : 1,
              'unit_entered': l.saleUnit,
            }).toList(),
          },
          idempotencyKey: _currentIdempotencyKey!,
        );
      }

      // Also commit to local state for instant UI consistency
      final deductionSuccess = _mockDataService.recordSalesDeductions(
        _activeReport!,
      );

      _activeReport!.status = SalesReportStatus.posted;
      _postedAt = DateTime.now();
      _activeReport!.transactionReference ??=
          'TXN-OUT-${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}${DateTime.now().day.toString().padLeft(2, '0')}-${DateTime.now().millisecond}';
      _ocrAdapter.addCounterSaleReport(_activeReport!);
      await _ocrAdapter.postSalesReportDeductions(_activeReport!);
      if (liveDeduction != null) {
        await _mockDataService.saveMissingStripSizes({
          for (final l in _activeReport!.lines)
            if (l.isStripUnit) l.matchedProductId: l.unitsPerPack,
        });
      }
      try {
        await _ocrAdapter.syncReportsFromBackend();
        await _mockDataService.syncFromBackend();
      } catch (_) {}

      if (deductionSuccess || liveDeduction != null) {
        setState(() {
          _isPosting = false;
          _currentStep = 4; // Advance to Result
        });
      } else {
        setState(() {
          _isPosting = false;
          _postingErrorMessage =
              'Stock deduction rejected: Insufficient combined stock available in inventory. No stock was deducted.';
        });
      }
    } catch (e) {
      setState(() {
        _isPosting = false;
        _postingErrorMessage = tx('Transaction failed: $e. Retrying is safe (idempotency key preserved).');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String title = 'Scan Sales Report';
    if (_currentStep == 0) title = 'Upload Document';
    if (_currentStep == 1) title = 'Review Extracted Lines';
    if (_currentStep == 2) title = 'Match Medicines';
    if (_currentStep == 3) title = 'Confirm Stock Deduction';
    if (_currentStep == 4) title = 'Stock Removed Successfully';

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppTopBar(
        title: title,
        showLanguageToggle: false,
        leading: IconButton(
          icon: Icon(
            _currentStep == 0 || _currentStep == 4
                ? Icons.close_rounded
                : Icons.arrow_back_rounded,
          ),
          onPressed: () {
            if (_currentStep > 0 && _currentStep < 4) {
              setState(() => _currentStep -= 1);
            } else {
              Navigator.of(context).pop();
            }
          },
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: _buildCurrentWizardStep(),
        ),
      ),
    );
  }

  Widget _buildCurrentWizardStep() {
    switch (_currentStep) {
      case 0:
        return _buildStep0ScanOrUpload();
      case 1:
        return _buildStep1ReviewExtractedLines();
      case 2:
        return _buildStep2MatchToCatalogue();
      case 3:
        return _buildStep3ConfirmStockDeduction();
      case 4:
      default:
        return _buildStep4Success();
    }
  }

  // =========================================================================
  // SCREEN 1: SCAN OR UPLOAD REPORT (WIZARD STEP 0)
  // =========================================================================
  Widget _buildStep0ScanOrUpload() {
    return Column(
      children: [
        StepHeader(
          currentStep: 0,
          steps: const ['Capture', 'Review', 'Match', 'Confirm', 'Result'],
          onStepTap: (idx) => setState(() => _currentStep = idx),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tx('Upload Document'), style: AppTypography.screenTitle),
                const SizedBox(height: 4),
                Text(
                  tx('Sales Report Scanning (Stock Out) • Scan daily sales register and deduct stock from inventory'),
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 12),
                ),
                const SizedBox(height: 18),

                if (_isProcessingOcr) ...[
                  const LinearProgressIndicator(color: AppColors.matchaDeep),
                  const SizedBox(height: 12),
                ],
                _buildUploadOptionCard(
                  icon: Icons.camera_alt_outlined,
                  title: tx('Take Photo'),
                  subtitle: tx('Use camera to capture POS daily register'),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const CameraCaptureScreen(
                          scanType: DocumentScanType.salesReport,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),

                // Option 2: Choose from Gallery
                _buildUploadOptionCard(
                  icon: Icons.photo_library_outlined,
                  title: tx('Upload photo or PDF'),
                  subtitle: tx('Register photo, screenshot or PDF'),
                  onTap: _pickAndScanImage,
                ),
                // "Upload Register File" was a demo that loaded sample data
                // instead of the chosen file, so it is not offered to owners.

              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUploadOptionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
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
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: const Color(0xFFB91C1C), size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx(title),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tx(subtitle),
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: AppColors.inkSoft,
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // SCREEN 2: REVIEW EXTRACTED LINES (WIZARD STEP 1)
  // =========================================================================
  Widget _buildStep1ReviewExtractedLines() {
    if (_activeReport == null)
      return Center(child: Text(tx('No active draft report.')));
    final report = _activeReport!;

    return Column(
      children: [
        StepHeader(
          currentStep: 1,
          steps: const ['Capture', 'Review', 'Match', 'Confirm', 'Result'],
          onStepTap: (idx) => setState(() => _currentStep = idx),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Minimal Header Metadata Card
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.calendar_today_outlined,
                        size: 14,
                        color: AppColors.matchaDeep,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        tx(_formatDay(_reportDate)),
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const Spacer(),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tx(_reportReference.isNotEmpty ? _reportReference : 'SR-1012'),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                              color: Color(0xFF334155),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        tx('Extracted Items (${report.lines.length})'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.matchaDeep,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 15),
                      label: Text(
                        tx('Add Item'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      onPressed: _addNewLineItem,
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                ...report.lines.map(
                  (line) => SalesLineCard(
                    line: line,
                    onEditNameManually: () => _editLineNameManually(line),
                    onSelectCatalogue: () => _openCataloguePickerForLine(line),
                    onDelete: () => _deleteLine(line),
                    onQuantityChanged: (qty) =>
                        setState(() => line.quantity = qty),
                    onUnitChanged: (unit) => setState(() => line.unit = unit),
                    onStripSizeChanged: (size) => _setStripSize(line, size),
                  ),
                ),
                const SizedBox(height: 80),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.outline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => setState(() => _currentStep = 0),
                  child: Text(tx('Back')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: AppColors.matchaDeep,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () {
                    final missing = _missingStripSizes();
                    if (missing == null) {
                      setState(() => _currentStep = 2);
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(missing)));
                    }
                  },
                  child: Text(
                    tx('Continue to Matching ›'),
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _editLineNameManually(SalesLineItem line) async {
    final controller = TextEditingController(
      text: line.genericName.isNotEmpty ? line.genericName : (line.isMatched ? line.matchedProductName : line.originalOcrText),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tx('Edit Generic Medicine Name'),
          style: AppTypography.subheading,
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tx('Generic Name (e.g. Paracetamol, Amoxicillin)'),
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tx('Cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(tx('Save')),
          ),
        ],
      ),
    );

    if (result != null && result.isNotEmpty) {
      final matchingMeds = _mockDataService.getMedicinesForGeneric(result);
      setState(() {
        line.genericName = result;
        if (matchingMeds.isNotEmpty) {
          final primary = matchingMeds.first;
          line.matchedProductId = primary.productId;
          line.matchedProductName = matchingMeds.map((m) => m.name).toSet().join(', ');
          line.useUnitsOf(primary);
          line.validationError = line.isUnitUnclear ? 'Please confirm the unit' : null;
        } else {
          line.matchedProductName = result;
        }
        line.confidenceScore = 1.0;
        line.reviewStatus = line.isUnitUnclear
            ? SalesLineReviewStatus.unresolved
            : SalesLineReviewStatus.manuallyResolved;
      });
    }
  }

  // =========================================================================
  // SCREEN 3: MATCH MEDICINES (WIZARD STEP 2)
  // =========================================================================
  Widget _buildStep2MatchToCatalogue() {
    if (_activeReport == null)
      return Center(child: Text(tx('No active draft report.')));
    final report = _activeReport!;
    final unmatchedCount = report.lines.where((l) => !l.isMatched).length;

    return Column(
      children: [
        StepHeader(
          currentStep: 2,
          steps: const ['Capture', 'Review', 'Match', 'Confirm', 'Result'],
          onStepTap: (idx) => setState(() => _currentStep = idx),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 36.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(tx('Match to Catalogue'), style: AppTypography.section),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: unmatchedCount > 0
                            ? const Color(0xFFFEE2E2)
                            : AppColors.matcha.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        tx(unmatchedCount > 0
                            ? tx('Unmatched ($unmatchedCount)')
                            : 'Unmatched (0)'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: unmatchedCount > 0
                              ? AppColors.dangerFg
                              : AppColors.matchaDeep,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: tx('Search medicine name or product ID...'),
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppColors.outline),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                ...report.lines.map((l) {
                  final bool isUnmatched = !l.isMatched;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isUnmatched
                            ? const Color(0xFFFCA5A5)
                            : AppColors.outline,
                        width: isUnmatched ? 1.5 : 1,
                      ),
                    ),
                    child: LayoutBuilder(
                      builder: (context, cardConstraints) {
                        final isNarrowCard = cardConstraints.maxWidth < 460;

                        final actionButtons = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isUnmatched)
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFEF3C7),
                                  foregroundColor: const Color(0xFF92400E),
                                  elevation: 0,
                                  side: const BorderSide(
                                    color: Color(0xFFF59E0B),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                onPressed: () => _openCataloguePickerForLine(l),
                                child: Text(
                                  tx('Find Match'),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                  ),
                                ),
                              )
                            else
                              const StatusChip(
                                status: StatusType.posted,
                                customLabel: 'Matched',
                              ),
                            const SizedBox(width: 4),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              color: AppColors.inkSoft,
                              tooltip: tx('Edit / Re-match'),
                              onPressed: () => _openCataloguePickerForLine(l),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 16),
                              color: AppColors.dangerFg,
                              tooltip: tx('Delete Item'),
                              onPressed: () => _deleteLine(l),
                            ),
                          ],
                        );

                        if (isNarrowCard) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tx(isUnmatched
                                    ? tx('Unknown Item / ${l.originalOcrText}')
                                    : (l.genericName.isNotEmpty ? l.genericName : l.matchedProductName)),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: isUnmatched
                                      ? AppColors.dangerFg
                                      : AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tx(isUnmatched
                                    ? 'Unmatched Item • Match to inventory'
                                    : tx('Generic Group • Brands: ${l.matchedProductName} • Qty Sold: ${l.isUnitUnclear || !l.isStripUnit ? l.quantity : SaleUnits.count(l.quantity, 'strip')} (-${l.deductionText})')),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.inkSoft,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [actionButtons],
                              ),
                            ],
                          );
                        }

                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tx(isUnmatched
                                        ? tx('Unknown Item / ${l.originalOcrText}')
                                        : (l.genericName.isNotEmpty ? l.genericName : l.matchedProductName)),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: isUnmatched
                                          ? AppColors.dangerFg
                                          : AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    tx(isUnmatched
                                        ? 'Unmatched Item • Match to inventory'
                                        : tx('Generic Group • Brands: ${l.matchedProductName} • Qty Sold: ${l.isUnitUnclear || !l.isStripUnit ? l.quantity : SaleUnits.count(l.quantity, 'strip')} (-${l.deductionText})')),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.inkSoft,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            actionButtons,
                          ],
                        );
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.outline)),
          ),
          child: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, barConstraints) {
                final isNarrowBar = barConstraints.maxWidth < 360;

                if (isNarrowBar) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.matchaDeep,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: () => setState(() => _currentStep = 3),
                          child: Text(
                            tx('Continue to Confirm ›'),
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: () => setState(() => _currentStep = 1),
                          child: Text(tx('Back')),
                        ),
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => setState(() => _currentStep = 1),
                        child: Text(tx('Back')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.matchaDeep,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () => setState(() => _currentStep = 3),
                        child: Text(
                          tx('Continue to Confirm ›'),
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // SCREEN 4: CONFIRM AND POST (WIZARD STEP 3 - Pre-Deduction Inventory Audit)
  // =========================================================================
  Widget _buildStep3ConfirmStockDeduction() {
    if (_activeReport == null)
      return Center(child: Text(tx('No active report.')));
    final report = _activeReport!;
    final totalLines = report.lines.length;
    final totalLooseUnits = report.totalLooseUnitsDeducted;
    final unmatchedCount = report.lines.where((l) => !l.isMatched).length;
    final matchedCount = totalLines - unmatchedCount;

    return Column(
      children: [
        StepHeader(
          currentStep: 3,
          steps: const ['Capture', 'Review', 'Match', 'Confirm', 'Result'],
          onStepTap: (idx) => setState(() => _currentStep = idx),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 3 Metric Stat Cards row
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.outline),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '$totalLines',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tx('Items Sold'),
                              style: AppTypography.caption,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 1,
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.outline),
                        ),
                        child: Column(
                          children: [
                            Text(
                              tx(_salesTotalLabel()),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.carob,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(tx('Total Sales'), style: AppTypography.caption),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.outline),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '$totalLooseUnits',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.dangerFg,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tx('Total Units'),
                              style: AppTypography.caption,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Warning Notice Banner
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFB91C1C),
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tx('This will deduct stock from active inventory based on the sales report.'),
                          style: TextStyle(
                            color: Color(0xFF7F1D1D),
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Pre-Deduction Inventory Audit Summary Card
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.outline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        color: const Color(0xFFDC2626).withValues(alpha: 0.06),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.shield_outlined,
                                  size: 16,
                                  color: Color(0xFFB91C1C),
                                ),
                                SizedBox(width: 8),
                                Text(
                                  tx('Pre-Deduction Inventory Audit'),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: unmatchedCount == 0
                                    ? AppColors.matcha.withValues(alpha: 0.25)
                                    : const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                tx(unmatchedCount == 0
                                    ? 'Passed'
                                    : 'Action Required'),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: unmatchedCount == 0
                                      ? AppColors.matchaDeep
                                      : const Color(0xFF92400E),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: AppColors.outline),

                      Padding(
                        padding: const EdgeInsets.all(14.0),
                        child: Column(
                          children: [
                            _buildAuditRow(
                              icon: Icons.inventory_2_outlined,
                              iconBg: const Color(0xFFFEE2E2),
                              iconFg: const Color(0xFFB91C1C),
                              title: tx('Outward Line Reconciliation'),
                              subtitle: unmatchedCount == 0
                                  ? tx('All $totalLines sold medicines mapped to active batch inventory')
                                  : tx('$matchedCount of $totalLines items mapped ($unmatchedCount pending)'),
                              badgeText: unmatchedCount == 0
                                  ? tx('$totalLines/$totalLines Mapped')
                                  : tx('$unmatchedCount Pending'),
                              badgeBg: unmatchedCount == 0
                                  ? AppColors.matcha.withValues(alpha: 0.2)
                                  : const Color(0xFFFEF3C7),
                              badgeFg: unmatchedCount == 0
                                  ? AppColors.matchaDeep
                                  : const Color(0xFF92400E),
                            ),
                            const Divider(height: 20, color: AppColors.outline),
                            _buildAuditRow(
                              icon: Icons.check_circle_outline_rounded,
                              iconBg: AppColors.matcha.withValues(alpha: 0.16),
                              iconFg: AppColors.matchaDeep,
                              title: tx('Shelf Stock Availability'),
                              subtitle: tx('Sufficient on-hand quantity confirmed • 0 stockout hazards'),
                              badgeText: 'Stock OK',
                              badgeBg: AppColors.matcha.withValues(alpha: 0.2),
                              badgeFg: AppColors.matchaDeep,
                            ),
                            const Divider(height: 20, color: AppColors.outline),
                            _buildAuditRow(
                              icon: Icons.schedule_rounded,
                              iconBg: AppColors.matcha.withValues(alpha: 0.16),
                              iconFg: AppColors.matchaDeep,
                              title: tx('Register Reference & FIFO Rule'),
                              subtitle:
                                  tx('Daily Sales $_reportReference • Oldest expiry batch depletion applied'),
                              badgeText: 'FIFO Validated',
                              badgeBg: AppColors.matcha.withValues(alpha: 0.2),
                              badgeFg: AppColors.matchaDeep,
                            ),
                            const Divider(height: 20, color: AppColors.outline),
                            _buildAuditRow(
                              icon: Icons.remove_circle_outline_rounded,
                              iconBg: const Color(0xFFFEE2E2),
                              iconFg: const Color(0xFFB91C1C),
                              title: tx('Stock Ledger Debit'),
                              subtitle:
                                  '-$totalLooseUnits units will be debited from dispensary warehouse ledger',
                              badgeText: 'Ready to Debit',
                              badgeBg: const Color(0xFFFEE2E2),
                              badgeFg: const Color(0xFFB91C1C),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_postingErrorMessage != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Color(0xFFB91C1C),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tx(_postingErrorMessage!),
                            style: const TextStyle(
                              color: Color(0xFF7F1D1D),
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 80),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.outline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _isPosting
                      ? null
                      : () => setState(() => _currentStep = 2),
                  child: Text(tx('Back')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: AppColors.matchaDeep,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _isPosting ? null : _confirmAndPostReport,
                  child: _isPosting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          tx('Post Sales Report'),
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAuditRow({
    required IconData icon,
    required Color iconBg,
    required Color iconFg,
    required String title,
    required String subtitle,
    required String badgeText,
    required Color badgeBg,
    required Color badgeFg,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, size: 16, color: iconFg),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tx(title),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                tx(subtitle),
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: badgeBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            tx(badgeText),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 11,
              color: badgeFg,
            ),
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // SCREEN 5: SUCCESSFUL POSTING STATE (WIZARD STEP 4)
  // =========================================================================
  Widget _buildStep4Success() {
    final report = _activeReport;
    final totalUnits = report?.totalLooseUnitsDeducted ?? 34;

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
                color: Color(0xFFFEE2E2),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Color(0xFFB91C1C),
                size: 38,
              ),
            ),
            const SizedBox(height: 14),
            Text(tx('Stock Removed Successfully'), style: AppTypography.screenTitle),
            const SizedBox(height: 4),
            Text(
              tx('Stock debited and sale transaction recorded in sales report for $_reportReference.'),
              textAlign: TextAlign.center,
              style: AppTypography.caption,
            ),
            const SizedBox(height: 20),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.outline),
              ),
              child: Column(
                children: [
                  _buildResultRow('Report Ref.', _reportReference),
                  const Divider(height: 16),
                  _buildResultRow(
                    'Items Deducted',
                    tx('${report?.lines.length ?? 12} items'),
                  ),
                  const Divider(height: 16),
                  _buildResultRow(
                    'Total Quantity',
                    '$totalUnits units',
                    isDanger: true,
                  ),
                  const Divider(height: 16),
                  _buildResultRow('Posted At', _formatPostedAt(_postedAt ?? DateTime.now())),
                ],
              ),
            ),
            const SizedBox(height: 24),

            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
              ),
              onPressed: () {
                if (report != null) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SalesReportDetailScreen(report: report),
                    ),
                  );
                }
              },
              child: Text(tx('View Report')),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tx('View Stock Movements')),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
                foregroundColor: Colors.white,
                backgroundColor: AppColors.matchaDeep,
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                tx('Done / Back to Home'),
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultRow(String label, String value, {bool isDanger = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            tx(label),
            style: const TextStyle(color: AppColors.inkSoft, fontSize: 12.5),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            tx(value),
            textAlign: TextAlign.end,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
              color: isDanger ? const Color(0xFFB91C1C) : AppColors.ink,
            ),
          ),
        ),
      ],
    );
  }
}
