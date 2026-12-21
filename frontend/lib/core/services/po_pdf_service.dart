import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../api_session.dart';
import '../../app_config.dart';
import '../models/purchase_order.dart' as core_po;
import '../models/supplier.dart' as core_sup;
import '../../l10n/catalog.dart';

@immutable
class PharmacyProfileInfo {
  final String name;
  final String? address;
  final String? phone;
  final String? email;
  final String? gstNumber;
  final String? drugLicenseNumber;
  final Uint8List? logoBytes;

  const PharmacyProfileInfo({
    required this.name,
    this.address,
    this.phone,
    this.email,
    this.gstNumber,
    this.drugLicenseNumber,
    this.logoBytes,
  });
}

@immutable
class PoPdfLineItemData {
  final int serialNumber;
  final String productName;
  final String? productCode;
  final int orderedQuantity;
  final String unit;
  final double unitRateRupees;
  final double lineTotalRupees;

  const PoPdfLineItemData({
    required this.serialNumber,
    required this.productName,
    this.productCode,
    required this.orderedQuantity,
    required this.unit,
    required this.unitRateRupees,
    required this.lineTotalRupees,
  });
}

@immutable
class PoPdfDocumentData {
  final String poId;
  final String poNumber;
  final String statusLabel;
  final DateTime orderDate;
  final DateTime? sentAt;
  final DateTime? expectedDeliveryDate;

  final PharmacyProfileInfo pharmacy;

  final String supplierName;
  final String? supplierCode;
  final String? supplierContactPerson;
  final String? supplierPhone;
  final String? supplierEmail;
  final String? supplierAddress;
  final String? supplierGstNumber;
  final String? paymentTerms;

  final List<PoPdfLineItemData> items;
  final double subtotalRupees;
  final double? discountRupees;
  final double? taxRupees;
  final double grandTotalRupees;

  final String? deliveryInstructions;
  final String? notes;

  const PoPdfDocumentData({
    required this.poId,
    required this.poNumber,
    required this.statusLabel,
    required this.orderDate,
    this.sentAt,
    this.expectedDeliveryDate,
    required this.pharmacy,
    required this.supplierName,
    this.supplierCode,
    this.supplierContactPerson,
    this.supplierPhone,
    this.supplierEmail,
    this.supplierAddress,
    this.supplierGstNumber,
    this.paymentTerms,
    required this.items,
    required this.subtotalRupees,
    this.discountRupees,
    this.taxRupees,
    required this.grandTotalRupees,
    this.deliveryInstructions,
    this.notes,
  });

  int get totalOrderedUnits =>
      items.fold<int>(0, (sum, item) => sum + item.orderedQuantity);
}

@immutable
class GeneratedPoPdf {
  final String poId;
  final String poNumber;
  final String fileName;
  final Uint8List bytes;
  final int pageCount;
  final DateTime generatedAt;
  final String? filePath;
  final PoPdfDocumentData data;

  const GeneratedPoPdf({
    required this.poId,
    required this.poNumber,
    required this.fileName,
    required this.bytes,
    required this.pageCount,
    required this.generatedAt,
    required this.data,
    this.filePath,
  });
}

/// Centralized service for generating, caching, previewing, and downloading
/// official A4 Supplier Purchase Order PDFs.
///
/// Strictly read-only with respect to inventory, batches, GRNs, stock ledger,
/// and PO status transitions.
class PurchaseOrderPdfService extends ChangeNotifier {
  static final PurchaseOrderPdfService _instance =
      PurchaseOrderPdfService._internal();
  factory PurchaseOrderPdfService() => _instance;
  PurchaseOrderPdfService._internal() {
    // Another shop means another name, address and licence on the order.
    ApiSession.shopInUse.addListener(() {
      _cacheByPoId.clear();
      _cachedPharmacyProfile = null;
    });
  }

  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  final Map<String, GeneratedPoPdf> _cacheByPoId = <String, GeneratedPoPdf>{};
  PharmacyProfileInfo? _cachedPharmacyProfile;

  /// Test hooks for deterministic verification without OS dialogs or forced errors.
  @visibleForTesting
  static bool debugForceGenerationFailure = false;

  @visibleForTesting
  static bool debugDisablePdfCompression = false;

  @visibleForTesting
  static Future<void> Function(String fileName, Uint8List bytes)?
      debugSaveFileOverride;

  /// Returns the already-generated PDF associated with [poId], if available.
  /// Can also be reused directly by WhatsApp sharing or download flows so
  /// every flow shares the exact same PDF file/bytes for a given PO.
  GeneratedPoPdf? getCachedPdf(String poId) => _cacheByPoId[poId];

  bool hasPdf(String poId) => _cacheByPoId.containsKey(poId);

  @visibleForTesting
  void clearCacheForTesting() {
    _cacheByPoId.clear();
    _cachedPharmacyProfile = null;
    notifyListeners();
  }

  /// Sanitizes a PO number into a safe `<PO-NUMBER>.pdf` filename base.
  static String sanitizeBaseFileName(String poNumber) {
    final trimmed = poNumber.trim();
    final safe = trimmed
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '-')
        .replaceAll(RegExp(r'\s+'), '_');
    return safe.isEmpty ? 'Purchase_Order' : safe;
  }

  static String buildFileName(String poNumber) =>
      '${sanitizeBaseFileName(poNumber)}.pdf';

  static String formatCurrency(double amount) {
    final negative = amount < 0;
    final fixed = amount.abs().toStringAsFixed(2);
    final parts = fixed.split('.');
    final whole = parts[0];
    final decimals = parts[1];

    String formattedWhole;
    if (whole.length <= 3) {
      formattedWhole = whole;
    } else {
      final last3 = whole.substring(whole.length - 3);
      var rest = whole.substring(0, whole.length - 3);
      final groups = <String>[];
      while (rest.length > 2) {
        groups.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) groups.insert(0, rest);
      formattedWhole = '${groups.join(',')},$last3';
    }
    return '${negative ? '-' : ''}Rs. $formattedWhole.$decimals';
  }

  static String formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

  /// Normalizes common Unicode symbols (₹, em-dash, bullet) so built-in
  /// PDF Helvetica renders every character cleanly without missing glyphs.
  static String pdfSafe(String input) {
    return input
        .replaceAll('₹', 'Rs. ')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('•', '|')
        .replaceAll('·', '|')
        .replaceAll(RegExp(r'[^\x20-\x7E\r\n\t]'), '');
  }

  /// Resolves Pharmacy details from `/api/shops/me` when authenticated,
  /// gracefully falling back to `ApiSession.user` and `AppConfig` without
  /// inventing missing values.
  Future<PharmacyProfileInfo> resolvePharmacyProfile({
    bool refresh = false,
  }) async {
    if (!refresh && _cachedPharmacyProfile != null) {
      return _cachedPharmacyProfile!;
    }

    String? nonEmpty(Object? raw) {
      final s = raw?.toString().trim() ?? '';
      return s.isEmpty ? null : s;
    }

    Uint8List? tryDecodeDataUrlLogo(Object? raw) {
      final str = raw?.toString().trim() ?? '';
      if (!str.startsWith('data:image/')) return null;
      final commaIdx = str.indexOf(',');
      if (commaIdx == -1 || commaIdx + 1 >= str.length) return null;
      try {
        return base64Decode(str.substring(commaIdx + 1));
      } catch (_) {
        return null;
      }
    }

    if ((ApiSession.accessToken ?? '').isNotEmpty) {
      try {
        final response = await http
            .get(
              Uri.parse('$_apiBaseUrl/api/shops/me'),
              headers: ApiSession.headers,
            )
            .timeout(const Duration(seconds: 3));
        if (response.statusCode == 200) {
          final decoded = jsonDecode(response.body);
          if (decoded is Map && decoded['shop'] is Map) {
            final shop = Map<String, dynamic>.from(decoded['shop'] as Map);
            final addrMap = shop['address'] is Map
                ? Map<String, dynamic>.from(shop['address'] as Map)
                : const <String, dynamic>{};
            final addrParts = [
              nonEmpty(addrMap['line1']),
              nonEmpty(addrMap['line2']),
              nonEmpty(addrMap['city']),
              nonEmpty(addrMap['state']),
              nonEmpty(addrMap['postalCode']),
            ].whereType<String>().toList();

            final profile = PharmacyProfileInfo(
              name: nonEmpty(shop['shopName']) ??
                  nonEmpty(ApiSession.user['shopName']) ??
                  nonEmpty(AppConfig.storeName) ??
                  'Pharmacy Store',
              address: addrParts.isEmpty ? null : addrParts.join(', '),
              phone: nonEmpty(shop['phoneE164']) ??
                  nonEmpty(shop['phone']) ??
                  nonEmpty(ApiSession.user['phoneE164']),
              email: nonEmpty(shop['emailNormalized']) ??
                  nonEmpty(ApiSession.user['emailNormalized']),
              gstNumber: nonEmpty(shop['gstin']) ?? nonEmpty(shop['gstNumber']),
              drugLicenseNumber: nonEmpty(
                shop['licenceDetails'] is Map
                    ? (shop['licenceDetails'] as Map)['number']
                    : null,
              ),
              logoBytes: tryDecodeDataUrlLogo(shop['logo']),
            );
            _cachedPharmacyProfile = profile;
            return profile;
          }
        }
      } catch (_) {
        // Gracefully fallback to local session metadata below.
      }
    }

    final fallback = PharmacyProfileInfo(
      name: nonEmpty(ApiSession.user['shopName']) ??
          nonEmpty(ApiSession.user['storeName']) ??
          nonEmpty(AppConfig.storeName) ??
          'Pharmacy Store',
      address: nonEmpty(ApiSession.user['shopAddress']) ??
          nonEmpty(ApiSession.user['address']),
      phone: nonEmpty(ApiSession.user['phoneE164']) ??
          nonEmpty(ApiSession.user['phone']),
      email: nonEmpty(ApiSession.user['emailNormalized']),
      gstNumber: nonEmpty(ApiSession.user['gstin']),
      drugLicenseNumber: nonEmpty(ApiSession.user['drugLicenseNumber']),
      logoBytes: tryDecodeDataUrlLogo(ApiSession.user['shopLogo']),
    );
    return fallback;
  }

  static String _statusLabelForCore(core_po.POStatus status) {
    switch (status) {
      case core_po.POStatus.draft:
        return 'Draft';
      case core_po.POStatus.sent:
        return 'Sent';
      case core_po.POStatus.partiallyReceived:
        return 'Partially Received';
      case core_po.POStatus.received:
        return 'Received';
      case core_po.POStatus.cancelled:
        return 'Cancelled';
    }
  }

  /// Generates (or returns cached) PDF from a saved [core_po.PurchaseOrder].
  /// Rejects unconfirmed/Draft or empty POs so a final PDF is never created
  /// for an unsent or rejected submission.
  Future<GeneratedPoPdf> generateAndStoreFromCorePo({
    required core_po.PurchaseOrder po,
    core_sup.Supplier? supplier,
    PharmacyProfileInfo? pharmacy,
    bool forceRegenerate = false,
  }) async {
    if (po.id.trim().isEmpty || po.purchaseOrderNumber.trim().isEmpty) {
      throw StateError('Cannot generate PDF for an unsaved Purchase Order.');
    }
    if (po.status == core_po.POStatus.draft ||
        po.status == core_po.POStatus.cancelled) {
      throw StateError(
        'Final Purchase Order PDF can only be generated for Sent or Received orders.',
      );
    }
    if (po.items.isEmpty) {
      throw StateError(
        'Purchase Order must contain at least one medicine item.',
      );
    }

    if (!forceRegenerate && _cacheByPoId.containsKey(po.id)) {
      return _cacheByPoId[po.id]!;
    }

    final resolvedPharmacy = pharmacy ?? await resolvePharmacyProfile();

    String? nonEmpty(String? v) =>
        (v == null || v.trim().isEmpty) ? null : v.trim();

    final supplierAddressParts = [
      nonEmpty(supplier?.address),
      nonEmpty(supplier?.city),
    ].whereType<String>().toList();

    final code = nonEmpty(supplier?.supplierCode);
    final cleanCode = (code != null && code != 'SUP-000000') ? code : null;

    final items = <PoPdfLineItemData>[
      for (var i = 0; i < po.items.length; i++)
        PoPdfLineItemData(
          serialNumber: i + 1,
          productName: po.items[i].productName,
          productCode: nonEmpty(po.items[i].productId),
          orderedQuantity: po.items[i].orderedQuantity,
          unit: po.items[i].unitOfPurchase,
          unitRateRupees: po.items[i].expectedUnitRate,
          lineTotalRupees: po.items[i].lineTotal,
        ),
    ];

    final subtotal =
        items.fold<double>(0.0, (sum, item) => sum + item.lineTotalRupees);
    final grandTotal = po.totalAmount > 0 ? po.totalAmount : subtotal;

    final docData = PoPdfDocumentData(
      poId: po.id,
      poNumber: po.purchaseOrderNumber,
      statusLabel: _statusLabelForCore(po.status),
      orderDate: po.orderDate,
      sentAt: po.sentAt,
      expectedDeliveryDate: po.expectedDeliveryDate,
      pharmacy: resolvedPharmacy,
      supplierName: po.supplierName,
      supplierCode: cleanCode,
      supplierContactPerson: nonEmpty(supplier?.contactPerson),
      supplierPhone: nonEmpty(supplier?.phone),
      supplierEmail: nonEmpty(supplier?.email),
      supplierAddress:
          supplierAddressParts.isEmpty ? null : supplierAddressParts.join(', '),
      supplierGstNumber: nonEmpty(supplier?.gstNumber),
      paymentTerms: nonEmpty(supplier?.paymentTerms),
      items: items,
      subtotalRupees: subtotal,
      grandTotalRupees: grandTotal,
      notes: nonEmpty(po.notes),
    );

    return generateAndStore(docData, forceRegenerate: forceRegenerate);
  }

  /// Generates (or reuses cached) A4 PDF for [data] and associates it with [data.poId].
  Future<GeneratedPoPdf> generateAndStore(
    PoPdfDocumentData data, {
    bool forceRegenerate = false,
  }) async {
    if (data.poId.trim().isEmpty || data.poNumber.trim().isEmpty) {
      throw StateError('Purchase Order ID and PO Number are required.');
    }
    if (data.items.isEmpty) {
      throw StateError('Purchase Order must have at least one line item.');
    }
    if (!forceRegenerate && _cacheByPoId.containsKey(data.poId)) {
      return _cacheByPoId[data.poId]!;
    }
    if (debugForceGenerationFailure) {
      throw Exception('Simulated PDF generation failure');
    }

    final document = _buildPdfDocument(data);
    final pageCount = document.document.pdfPageList.pages.length;
    final bytes = await document.save();
    final fileName = buildFileName(data.poNumber);

    String? savedPath;
    if (!kIsWeb) {
      try {
        final dir = Directory(
          '${Directory.systemTemp.path}${Directory.systemTemp.path.contains('\\') ? '\\' : '/'}pharmacy_app_po_pdfs',
        );
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
        }
        final sep = dir.path.contains('\\') ? '\\' : '/';
        final file = File('${dir.path}$sep$fileName');
        file.writeAsBytesSync(bytes, flush: true);
        savedPath = file.path;
      } catch (_) {
        // Non-fatal if temp directory is read-only; in-memory bytes remain intact.
      }
    }

    final generated = GeneratedPoPdf(
      poId: data.poId,
      poNumber: data.poNumber,
      fileName: fileName,
      bytes: bytes,
      pageCount: pageCount > 0 ? pageCount : 1,
      generatedAt: DateTime.now(),
      filePath: savedPath,
      data: data,
    );

    _cacheByPoId[data.poId] = generated;
    notifyListeners();
    return generated;
  }

  /// Downloads [pdf] using its exact `<PO-NUMBER>.pdf` filename without
  /// regenerating or altering the cached bytes.
  Future<String> downloadPdf(GeneratedPoPdf pdf) async {
    final override = debugSaveFileOverride;
    if (override != null) {
      await override(pdf.fileName, pdf.bytes);
      return pdf.fileName;
    }

    final baseName = sanitizeBaseFileName(pdf.poNumber);
    await FileSaver.instance.saveFile(
      name: baseName,
      bytes: pdf.bytes,
      fileExtension: 'pdf',
      mimeType: MimeType.pdf,
    );
    return pdf.fileName;
  }

  static const PdfColor _brandGreen = PdfColor.fromInt(0xFF0B4F3A);
  static const PdfColor _brandTint = PdfColor.fromInt(0xFFE6F4EF);
  static const PdfColor _borderGrey = PdfColor.fromInt(0xFFCBD5E1);
  static const PdfColor _slateDark = PdfColor.fromInt(0xFF0F172A);
  static const PdfColor _slateMuted = PdfColor.fromInt(0xFF475569);
  static const PdfColor _rowAlt = PdfColor.fromInt(0xFFF8FAFC);

  pw.Document _buildPdfDocument(PoPdfDocumentData data) {
    final doc = pw.Document(
      title: 'Purchase Order ${data.poNumber}',
      author: data.pharmacy.name,
      subject: 'Supplier Purchase Order ${data.poNumber}',
      compress: !debugDisablePdfCompression,
    );

    pw.ImageProvider? logoImage;
    if (data.pharmacy.logoBytes != null &&
        data.pharmacy.logoBytes!.isNotEmpty) {
      try {
        logoImage = pw.MemoryImage(data.pharmacy.logoBytes!);
      } catch (_) {
        logoImage = null;
      }
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 28, 32, 32),
        header: (context) => _buildPageHeader(
          context: context,
          data: data,
          logoImage: logoImage,
        ),
        footer: (context) => pw.Container(
          margin: const pw.EdgeInsets.only(top: 10),
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(color: _borderGrey, width: 0.6),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                pdfSafe(
                  '${data.pharmacy.name} - Official Purchase Order (${data.poNumber})',
                ),
                style: const pw.TextStyle(fontSize: 8, color: _slateMuted),
              ),
              pw.Text(
                'Page ${context.pageNumber} of ${context.pagesCount}',
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                  color: _slateMuted,
                ),
              ),
            ],
          ),
        ),
        build: (context) => [
          pw.SizedBox(height: 12),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 6,
                child: _buildSupplierBox(data),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                flex: 5,
                child: _buildOrderInfoBox(data),
              ),
            ],
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            tx('ORDERED MEDICINES & ITEMS'),
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: _brandGreen,
              letterSpacing: 0.5,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            border: pw.TableBorder.all(color: _borderGrey, width: 0.6),
            headerDecoration: const pw.BoxDecoration(color: _brandGreen),
            oddRowDecoration: const pw.BoxDecoration(color: _rowAlt),
            headerHeight: 24,
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 5,
            ),
            headerStyle: pw.TextStyle(
              fontSize: 8.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8.5, color: _slateDark),
            columnWidths: {
              0: const pw.FixedColumnWidth(26),
              1: const pw.FlexColumnWidth(3.4),
              2: const pw.FlexColumnWidth(1.5),
              3: const pw.FixedColumnWidth(42),
              4: const pw.FixedColumnWidth(46),
              5: const pw.FixedColumnWidth(68),
              6: const pw.FixedColumnWidth(76),
            },
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerLeft,
              3: pw.Alignment.centerRight,
              4: pw.Alignment.center,
              5: pw.Alignment.centerRight,
              6: pw.Alignment.centerRight,
            },
            headers: const [
              '#',
              'Medicine Name',
              'SKU / Code',
              'Qty',
              'Unit',
              'Unit Rate',
              'Line Total',
            ],
            data: [
              for (final item in data.items)
                [
                  '${item.serialNumber}',
                  item.productName,
                  item.productCode ?? '-',
                  '${item.orderedQuantity}',
                  item.unit,
                  formatCurrency(item.unitRateRupees),
                  formatCurrency(item.lineTotalRupees),
                ],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 6,
                child: _buildAdditionalDetailsBlock(data),
              ),
              pw.SizedBox(width: 14),
              pw.Expanded(
                flex: 5,
                child: _buildFinancialSummaryBox(data),
              ),
            ],
          ),
          pw.SizedBox(height: 24),
          _buildSignatureSection(data.pharmacy.name),
        ],
      ),
    );

    return doc;
  }

  pw.Widget _buildPageHeader({
    required pw.Context context,
    required PoPdfDocumentData data,
    required pw.ImageProvider? logoImage,
  }) {
    if (context.pageNumber > 1) {
      return pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: _brandGreen, width: 1),
          ),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              data.pharmacy.name,
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: _brandGreen,
              ),
            ),
            pw.Text(
              'Purchase Order ${data.poNumber} (Continued)',
              style: const pw.TextStyle(fontSize: 9, color: _slateMuted),
            ),
          ],
        ),
      );
    }

    return pw.Container(
      padding: const pw.EdgeInsets.all(14),
      decoration: const pw.BoxDecoration(
        color: _brandGreen,
        borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            flex: 6,
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (logoImage != null)
                  pw.Container(
                    width: 34,
                    height: 34,
                    margin: const pw.EdgeInsets.only(right: 10),
                    decoration: const pw.BoxDecoration(
                      color: PdfColors.white,
                      borderRadius: pw.BorderRadius.all(pw.Radius.circular(5)),
                    ),
                    padding: const pw.EdgeInsets.all(3),
                    child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                  )
                else
                  pw.Container(
                    width: 32,
                    height: 32,
                    margin: const pw.EdgeInsets.only(right: 10),
                    alignment: pw.Alignment.center,
                    decoration: const pw.BoxDecoration(
                      color: PdfColors.white,
                      borderRadius: pw.BorderRadius.all(pw.Radius.circular(5)),
                    ),
                    child: pw.Text(
                      '+',
                      style: pw.TextStyle(
                        fontSize: 20,
                        fontWeight: pw.FontWeight.bold,
                        color: _brandGreen,
                      ),
                    ),
                  ),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        data.pharmacy.name,
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                      if (data.pharmacy.address != null)
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 2),
                          child: pw.Text(
                            data.pharmacy.address!,
                            style: const pw.TextStyle(
                              fontSize: 8.5,
                              color: _brandTint,
                            ),
                          ),
                        ),
                      if (data.pharmacy.phone != null ||
                          data.pharmacy.email != null)
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 2),
                          child: pw.Text(
                            [
                              if (data.pharmacy.phone != null)
                                'Tel: ${data.pharmacy.phone}',
                              if (data.pharmacy.email != null)
                                'Email: ${data.pharmacy.email}',
                            ].join('  |  '),
                            style: const pw.TextStyle(
                              fontSize: 8.5,
                              color: _brandTint,
                            ),
                          ),
                        ),
                      if (data.pharmacy.gstNumber != null ||
                          data.pharmacy.drugLicenseNumber != null)
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 2),
                          child: pw.Text(
                            [
                              if (data.pharmacy.gstNumber != null)
                                'GSTIN: ${data.pharmacy.gstNumber}',
                              if (data.pharmacy.drugLicenseNumber != null)
                                'DL: ${data.pharmacy.drugLicenseNumber}',
                            ].join('  |  '),
                            style: const pw.TextStyle(
                              fontSize: 8,
                              color: _brandTint,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                tx('PURCHASE ORDER'),
                style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white,
                  letterSpacing: 0.8,
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                data.poNumber,
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                  color: _brandTint,
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: const pw.BoxDecoration(
                  color: PdfColors.white,
                  borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
                ),
                child: pw.Text(
                  'STATUS: ${data.statusLabel.toUpperCase()}',
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                    color: _brandGreen,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  pw.Widget _buildSupplierBox(PoPdfDocumentData data) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _borderGrey, width: 0.7),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            tx('SUPPLIER / DISTRIBUTOR'),
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: _brandGreen,
              letterSpacing: 0.5,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            data.supplierName,
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: _slateDark,
            ),
          ),
          if (data.supplierCode != null)
            pw.Text(
              'Supplier Code: ${data.supplierCode}',
              style: const pw.TextStyle(fontSize: 8.5, color: _slateMuted),
            ),
          if (data.supplierContactPerson != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2),
              child: pw.Text(
                'Attn: ${data.supplierContactPerson}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateDark),
              ),
            ),
          if (data.supplierAddress != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2),
              child: pw.Text(
                data.supplierAddress!,
                style: const pw.TextStyle(fontSize: 8.5, color: _slateMuted),
              ),
            ),
          if (data.supplierPhone != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2),
              child: pw.Text(
                'Phone: ${data.supplierPhone}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateDark),
              ),
            ),
          if (data.supplierEmail != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 1),
              child: pw.Text(
                'Email: ${data.supplierEmail}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateMuted),
              ),
            ),
          if (data.supplierGstNumber != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 1),
              child: pw.Text(
                'GSTIN: ${data.supplierGstNumber}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateMuted),
              ),
            ),
        ],
      ),
    );
  }

  pw.Widget _buildOrderInfoBox(PoPdfDocumentData data) {
    pw.Widget metaRow(String label, String value) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                label,
                style: const pw.TextStyle(fontSize: 8.5, color: _slateMuted),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                child: pw.Text(
                  value,
                  textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                    color: _slateDark,
                  ),
                ),
              ),
            ],
          ),
        );

    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _borderGrey, width: 0.7),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            tx('PURCHASE ORDER DETAILS'),
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: _brandGreen,
              letterSpacing: 0.5,
            ),
          ),
          pw.SizedBox(height: 4),
          metaRow('PO Number:', data.poNumber),
          metaRow('Order Date:', formatDate(data.orderDate)),
          if (data.sentAt != null)
            metaRow('Sent Date:', formatDate(data.sentAt!)),
          if (data.expectedDeliveryDate != null)
            metaRow(
              'Expected Delivery:',
              formatDate(data.expectedDeliveryDate!),
            ),
          metaRow('Order Status:', data.statusLabel),
          if (data.paymentTerms != null)
            metaRow('Payment Terms:', data.paymentTerms!),
        ],
      ),
    );
  }

  pw.Widget _buildAdditionalDetailsBlock(PoPdfDocumentData data) {
    final hasAny = data.paymentTerms != null ||
        data.deliveryInstructions != null ||
        data.notes != null;

    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _borderGrey, width: 0.6),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            tx('TERMS & INSTRUCTIONS'),
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: _slateDark,
            ),
          ),
          pw.SizedBox(height: 4),
          if (data.paymentTerms != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Text(
                'Payment Terms: ${data.paymentTerms}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateDark),
              ),
            ),
          if (data.deliveryInstructions != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Text(
                'Delivery Instructions: ${data.deliveryInstructions}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateDark),
              ),
            ),
          if (data.notes != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Text(
                'Purchase Notes: ${data.notes}',
                style: const pw.TextStyle(fontSize: 8.5, color: _slateDark),
              ),
            ),
          if (!hasAny)
            pw.Text(
              tx('Please supply medicines with valid batch numbers and standard shelf life as per order quantities above.'),
              style: const pw.TextStyle(fontSize: 8, color: _slateMuted),
            ),
        ],
      ),
    );
  }

  pw.Widget _buildFinancialSummaryBox(PoPdfDocumentData data) {
    pw.Widget summaryRow(String label, String value, {bool bold = false}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2.5),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                label,
                style: pw.TextStyle(
                  fontSize: bold ? 9.5 : 8.5,
                  fontWeight:
                      bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                  color: _slateDark,
                ),
              ),
              pw.Text(
                value,
                style: pw.TextStyle(
                  fontSize: bold ? 10 : 8.5,
                  fontWeight:
                      bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                  color: bold ? _brandGreen : _slateDark,
                ),
              ),
            ],
          ),
        );

    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: _brandTint,
        border: pw.Border.all(color: _borderGrey, width: 0.7),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          summaryRow('Total Line Items:', '${data.items.length}'),
          summaryRow('Total Ordered Qty:', '${data.totalOrderedUnits} units'),
          summaryRow(
            'Subtotal:',
            formatCurrency(data.subtotalRupees),
          ),
          if (data.discountRupees != null)
            summaryRow(
              'Discount:',
              '-${formatCurrency(data.discountRupees!)}',
            ),
          if (data.taxRupees != null)
            summaryRow('Tax:', formatCurrency(data.taxRupees!)),
          pw.Divider(color: _brandGreen, thickness: 0.7, height: 10),
          summaryRow(
            'Grand Total:',
            formatCurrency(data.grandTotalRupees),
            bold: true,
          ),
        ],
      ),
    );
  }

  pw.Widget _buildSignatureSection(String pharmacyName) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Expanded(
          child: pw.Text(
            tx('Note: Inventory stock is updated only upon physical verification and Goods Receipt Note (GRN) entry.'),
            style: const pw.TextStyle(fontSize: 7.5, color: _slateMuted),
          ),
        ),
        pw.SizedBox(width: 24),
        pw.Container(
          width: 190,
          padding: const pw.EdgeInsets.only(top: 28),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Container(height: 0.8, color: _borderGrey),
              pw.SizedBox(height: 4),
              pw.Text(
                tx('Authorized Signatory'),
                style: pw.TextStyle(
                  fontSize: 8.5,
                  fontWeight: pw.FontWeight.bold,
                  color: _slateDark,
                ),
              ),
              pw.Text(
                'For $pharmacyName',
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 8, color: _slateMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
