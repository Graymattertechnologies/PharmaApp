import 'dart:async';
import '../../l10n/catalog.dart';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_upload_models.dart';
import '../../core/stock_store.dart';

class InvoiceUploadResult {
  final bool success;
  final String? invoiceId;
  final String? invoiceStatus;
  final String? fileHash;
  final String? previewUrl;
  final bool isDuplicate;
  final String? warning;
  final String? errorMessage;
  final int statusCode;

  const InvoiceUploadResult({
    required this.success,
    this.invoiceId,
    this.invoiceStatus,
    this.fileHash,
    this.previewUrl,
    this.isDuplicate = false,
    this.warning,
    this.errorMessage,
    this.statusCode = 200,
  });
}

class ManualInvoiceResult {
  final bool success;
  final String? invoiceId;
  final String? invoiceStatus;
  final String? errorMessage;
  final int statusCode;

  const ManualInvoiceResult({
    required this.success,
    this.invoiceId,
    this.invoiceStatus,
    this.errorMessage,
    this.statusCode = 0,
  });
}

class InvoiceProcessResult {
  final bool success;
  final Map<String, dynamic>? invoiceData;
  final String? errorCode;
  final String? errorMessage;
  final bool isUnreadable;
  final int statusCode;

  const InvoiceProcessResult({
    required this.success,
    this.invoiceData,
    this.errorCode,
    this.errorMessage,
    this.isUnreadable = false,
    this.statusCode = 200,
  });
}

class InvoiceValidationResult {
  final bool isValid;
  final bool canConfirm;
  final List<String> errors;
  final List<String> warnings;
  final int statusCode;

  const InvoiceValidationResult({
    required this.isValid,
    required this.canConfirm,
    this.errors = const [],
    this.warnings = const [],
    this.statusCode = 200,
  });
}

class InvoiceConfirmResult {
  final bool success;
  final String? errorMessage;
  final int statusCode;

  const InvoiceConfirmResult({
    required this.success,
    this.errorMessage,
    this.statusCode = 200,
  });
}

class InvoicePostInventoryResult {
  final bool success;
  final String? transactionId;
  final int itemsAdded;
  final int totalBaseUnitsAdded;
  final String? errorMessage;
  final int statusCode;

  const InvoicePostInventoryResult({
    required this.success,
    this.transactionId,
    this.itemsAdded = 0,
    this.totalBaseUnitsAdded = 0,
    this.errorMessage,
    this.statusCode = 200,
  });
}

/// One master-catalogue medicine suggested for a bill line.
class CatalogueSuggestion {
  final String id;
  final String name;
  final String manufacturer;
  final String composition;
  final String pack;

  const CatalogueSuggestion({
    required this.id,
    required this.name,
    this.manufacturer = '',
    this.composition = '',
    this.pack = '',
  });

  factory CatalogueSuggestion.fromJson(Map<String, dynamic> json) => CatalogueSuggestion(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        manufacturer: json['manufacturer']?.toString() ?? '',
        composition: json['composition']?.toString() ?? '',
        pack: json['pack']?.toString() ?? '',
      );

  /// "USV Ltd · Metformin 850mg · strip of 10 tablets"
  String get details =>
      [manufacturer, composition, pack].where((part) => part.trim().isNotEmpty).join(' · ');
}

/// Catalogue suggestions for one bill line, best first.
class CatalogueMatch {
  final String input;
  /// The best suggestion clearly wins, so it can be pre-selected.
  final bool autoSelect;
  final List<CatalogueSuggestion> suggestions;

  const CatalogueMatch({required this.input, this.autoSelect = false, this.suggestions = const []});

  factory CatalogueMatch.fromJson(Map<String, dynamic> json) => CatalogueMatch(
        input: json['input']?.toString() ?? '',
        autoSelect: json['autoSelect'] == true,
        suggestions: [
          for (final s in (json['suggestions'] as List? ?? const []))
            if (s is Map<String, dynamic>) CatalogueSuggestion.fromJson(s),
        ],
      );
}

class InvoiceApiService {
  final String baseUrl;
  final String storeId;
  final http.Client _client;

  InvoiceApiService({
    this.baseUrl = 'http://127.0.0.1:8000',
    String? storeId,
    http.Client? client,
  })  : storeId = storeId ?? StockStore.idOr('default_store'),
        _client = client ?? http.Client();

  void close() => _client.close();

  Future<InvoiceUploadResult> uploadInvoiceFile(InvoiceFileItem item) async {
    final uri = Uri.parse(
      '$baseUrl/api/v1/stores/$storeId/purchase-invoices/upload',
    );

    try {
      final request = http.MultipartRequest('POST', uri);

      if (item.bytes != null && item.bytes!.isNotEmpty) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            item.bytes!,
            filename: item.fileName,
          ),
        );
      } else {
        return const InvoiceUploadResult(
          success: false,
          errorMessage:
              'No file data available to upload',
          statusCode: 400,
        );
      }

      if (item.supplierName != null && item.supplierName!.isNotEmpty) {
        request.fields['supplier_name'] = item.supplierName!;
      }
      if (item.invoiceNumber != null && item.invoiceNumber!.isNotEmpty) {
        request.fields['invoice_number'] = item.invoiceNumber!;
      }

      final streamedResponse = await _client
          .send(request)
          .timeout(const Duration(seconds: 60));
      final responseBody = await streamedResponse.stream.bytesToString();
      final statusCode = streamedResponse.statusCode;

      if (statusCode == 201) {
        final data = jsonDecode(responseBody) as Map<String, dynamic>;
        final invoiceId = data['invoice_id'] as String?;
        final invoiceStatus = data['status'] as String?;
        if (invoiceId == null ||
            invoiceId.isEmpty ||
            invoiceStatus != 'UPLOADED') {
          return const InvoiceUploadResult(
            success: false,
            errorMessage:
                'The server did not confirm an uploaded invoice draft.',
            statusCode: 201,
          );
        }
        return InvoiceUploadResult(
          success: true,
          invoiceId: invoiceId,
          invoiceStatus: invoiceStatus,
          fileHash: data['file_hash'] as String?,
          previewUrl: data['preview_url'] as String?,
          isDuplicate: data['is_duplicate'] as bool? ?? false,
          warning: data['warning'] as String?,
          statusCode: 201,
        );
      } else {
        try {
          final errData = jsonDecode(responseBody) as Map<String, dynamic>;
          final detail = errData['detail'];
          final message = detail is Map ? detail['message'] : detail.toString();
          return InvoiceUploadResult(
            success: false,
            errorMessage: message ?? tx('Upload rejected by server ($statusCode)'),
            invoiceId: detail is Map ? detail['invoice_id'] as String? : null,
            isDuplicate:
                detail is Map &&
                (detail['code'] == 'DUPLICATE_INVOICE_FILE' ||
                    detail['code'] == 'DUPLICATE_INVOICE_REFERENCE'),
            statusCode: statusCode,
          );
        } catch (_) {
          return InvoiceUploadResult(
            success: false,
            errorMessage: tx('Upload failed with HTTP $statusCode'),
            statusCode: statusCode,
          );
        }
      }
    } on TimeoutException {
      return InvoiceUploadResult(
        success: false,
        errorMessage: 'Upload timed out. Check your connection and retry.',
        statusCode: 0,
      );
    } on http.ClientException {
      return const InvoiceUploadResult(
        success: false,
        errorMessage:
            'Could not reach the server. Check your connection and retry.',
        statusCode: 0,
      );
    } on FormatException {
      return const InvoiceUploadResult(
        success: false,
        errorMessage: 'The server returned an unreadable upload response.',
        statusCode: 0,
      );
    } catch (e) {
      return const InvoiceUploadResult(
        success: false,
        errorMessage: 'Upload failed unexpectedly. Please retry.',
        statusCode: 0,
      );
    }
  }

  Future<ManualInvoiceResult> createManualDraft(
    Map<String, dynamic> invoice,
  ) async {
    final uri = Uri.parse(
      '$baseUrl/api/v1/stores/$storeId/purchase-invoices/manual',
    );

    try {
      final response = await _client
          .post(
            uri,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode(invoice),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 201) {
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic>) {
          return const ManualInvoiceResult(
            success: false,
            errorMessage: 'The server returned an unreadable draft response.',
            statusCode: 201,
          );
        }
        final invoiceId = decoded['id'];
        final invoiceStatus = decoded['status'];
        if (invoiceId == null ||
            invoiceId is! String ||
            invoiceId.isEmpty ||
            invoiceStatus is! String ||
            invoiceStatus != 'REVIEW_REQUIRED') {
          return const ManualInvoiceResult(
            success: false,
            errorMessage: 'The server did not confirm the invoice draft.',
            statusCode: 201,
          );
        }
        return ManualInvoiceResult(
          success: true,
          invoiceId: invoiceId,
          invoiceStatus: invoiceStatus,
          statusCode: 201,
        );
      }

      try {
        final decoded = jsonDecode(response.body);
        final detail = decoded is Map<String, dynamic>
            ? decoded['detail']
            : null;
        final message = detail is Map
            ? detail['message']?.toString()
            : detail?.toString();
        return ManualInvoiceResult(
          success: false,
          errorMessage:
              message ?? tx('Draft rejected by server (${response.statusCode})'),
          statusCode: response.statusCode,
        );
      } on FormatException {
        return ManualInvoiceResult(
          success: false,
          errorMessage: 'The server returned an unreadable draft response.',
          statusCode: response.statusCode,
        );
      }
    } on TimeoutException {
      return const ManualInvoiceResult(
        success: false,
        errorMessage:
            'Saving the draft timed out. Check your connection and retry.',
      );
    } on http.ClientException {
      return const ManualInvoiceResult(
        success: false,
        errorMessage:
            'Could not reach the server. Check your connection and retry.',
      );
    } on FormatException {
      return const ManualInvoiceResult(
        success: false,
        errorMessage: 'The server returned an unreadable draft response.',
      );
    }
  }

  Future<InvoiceProcessResult> processOcr(String invoiceId) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/process');
    try {
      final response = await _client.post(uri).timeout(const Duration(seconds: 90));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return InvoiceProcessResult(
          success: true,
          invoiceData: data,
          statusCode: 200,
        );
      }
      final errData = jsonDecode(response.body);
      final detail = errData is Map ? errData['detail'] : null;
      final code = detail is Map ? detail['code']?.toString() : null;
      final message = detail is Map ? detail['message']?.toString() : detail?.toString();
      final isUnreadable = code == 'UNREADABLE_IMAGE';
      return InvoiceProcessResult(
        success: false,
        errorCode: code,
        errorMessage: message ?? tx('OCR extraction unavailable (${response.statusCode})'),
        isUnreadable: isUnreadable,
        statusCode: response.statusCode,
      );
    } catch (e) {
      return InvoiceProcessResult(
        success: false,
        errorMessage: tx('Could not reach server for OCR extraction: $e'),
        statusCode: 0,
      );
    }
  }

  Future<InvoiceProcessResult> updateDraft(String invoiceId, Map<String, dynamic> updatePayload) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId');
    try {
      final response = await _client.put(
        uri,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode(updatePayload),
      ).timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return InvoiceProcessResult(success: true, invoiceData: data, statusCode: 200);
      }
      try {
        final errData = jsonDecode(response.body);
        final detail = errData is Map ? errData['detail'] : null;
        if (detail is Map) {
          final errs = detail['errors'] as List?;
          if (errs != null && errs.isNotEmpty) {
            final joined = errs.map((e) => e.toString()).join('\n');
            return InvoiceProcessResult(
              success: false,
              errorMessage: joined,
              statusCode: response.statusCode,
            );
          }
          final msg = detail['message']?.toString();
          if (msg != null && msg.isNotEmpty) {
            return InvoiceProcessResult(
              success: false,
              errorMessage: msg,
              statusCode: response.statusCode,
            );
          }
        } else if (detail != null) {
          return InvoiceProcessResult(
            success: false,
            errorMessage: detail.toString(),
            statusCode: response.statusCode,
          );
        }
      } catch (_) {}
      return InvoiceProcessResult(
        success: false,
        errorMessage: tx('Update failed with HTTP ${response.statusCode}'),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return InvoiceProcessResult(
        success: false,
        errorMessage: tx('Failed to update draft: $e'),
        statusCode: 0,
      );
    }
  }

  Future<InvoiceValidationResult> validateDraft(String invoiceId) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/validate');
    try {
      final response = await _client.post(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final errors = ((data['errors'] as List?) ?? [])
            .map((e) => (e is Map ? e['message']?.toString() : e.toString()) ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
        final warnings = ((data['warnings'] as List?) ?? [])
            .map((w) => (w is Map ? w['message']?.toString() : w.toString()) ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
        return InvoiceValidationResult(
          isValid: data['is_valid'] == true,
          canConfirm: data['can_confirm'] == true,
          errors: errors,
          warnings: warnings,
          statusCode: 200,
        );
      }
      return const InvoiceValidationResult(isValid: false, canConfirm: false, errors: ['Validation endpoint failed']);
    } catch (e) {
      return InvoiceValidationResult(isValid: false, canConfirm: false, errors: [tx('Validation error: $e')]);
    }
  }

  Future<InvoiceConfirmResult> confirmInvoice(String invoiceId, String idempotencyKey) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/confirm');
    try {
      final response = await _client.post(
        uri,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({'idempotency_key': idempotencyKey}),
      ).timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        return const InvoiceConfirmResult(success: true, statusCode: 200);
      }
      final errData = jsonDecode(response.body);
      final detail = errData is Map ? errData['detail'] : null;
      final msg = detail is Map ? detail['message']?.toString() : detail?.toString();
      return InvoiceConfirmResult(
        success: false,
        errorMessage: msg ?? tx('Confirmation failed (${response.statusCode})'),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return InvoiceConfirmResult(success: false, errorMessage: tx('Confirmation error: $e'), statusCode: 0);
    }
  }

  Future<InvoicePostInventoryResult> postToInventory(String invoiceId) async {
    final uri = Uri.parse(
      '$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/post-inventory',
    );
    try {
      final response = await _client.post(
        uri,
        headers: const {'content-type': 'application/json'},
      ).timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return InvoicePostInventoryResult(
          success: true,
          transactionId: data['transaction_id']?.toString(),
          itemsAdded: (data['items_added'] as num?)?.toInt() ?? 0,
          totalBaseUnitsAdded: (data['total_base_units_added'] as num?)?.toInt() ?? 0,
          statusCode: 200,
        );
      }
      final errData = jsonDecode(response.body);
      final detail = errData is Map ? errData['detail'] : null;
      final msg = detail is Map ? detail['message']?.toString() : detail?.toString();
      return InvoicePostInventoryResult(
        success: false,
        errorMessage: msg ?? tx('Posting to inventory failed (${response.statusCode})'),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return InvoicePostInventoryResult(
        success: false,
        errorMessage: tx('Failed to post stock inward: $e'),
        statusCode: 0,
      );
    }
  }

  /// Loads one saved bill (header and medicines) by its id.
  Future<InvoiceProcessResult> fetchInvoice(String invoiceId) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId');
    try {
      final response = await _client.get(uri).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return InvoiceProcessResult(
          success: true,
          invoiceData: jsonDecode(response.body) as Map<String, dynamic>,
        );
      }
      return InvoiceProcessResult(
        success: false,
        errorMessage: _detailMessage(response.body) ?? tx('Could not load the saved bill (${response.statusCode})'),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return InvoiceProcessResult(
        success: false,
        errorMessage: tx('Could not reach the server: $e'),
        statusCode: 0,
      );
    }
  }

  /// Deletes a saved bill that was never confirmed. The server refuses confirmed bills.
  Future<InvoiceConfirmResult> deleteInvoice(String invoiceId) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId');
    try {
      final response = await _client.delete(uri).timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return const InvoiceConfirmResult(success: true);
      }
      return InvoiceConfirmResult(
        success: false,
        errorMessage: _detailMessage(response.body) ?? tx('Could not delete the bill (${response.statusCode})'),
        statusCode: response.statusCode,
      );
    } catch (e) {
      return InvoiceConfirmResult(
        success: false,
        errorMessage: tx('Could not reach the server: $e'),
        statusCode: 0,
      );
    }
  }

  /// Suggest master-catalogue medicines for bill line names (same order).
  /// Returns null when the server cannot be reached; the review then simply
  /// keeps the bill's own text.
  Future<List<CatalogueMatch>?> matchCatalogue(List<String> names) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/catalogue-matches');
    try {
      final response = await _client
          .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode({'names': names}))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      final matches = data is Map ? data['matches'] : null;
      if (matches is! List) return null;
      return [
        for (final m in matches)
          if (m is Map<String, dynamic>) CatalogueMatch.fromJson(m),
      ];
    } catch (_) {
      return null;
    }
  }

  static String? _detailMessage(String body) {
    try {
      final data = jsonDecode(body);
      final detail = data is Map ? data['detail'] : null;
      if (detail is Map) return detail['message']?.toString();
      if (detail != null) return detail.toString();
      if (data is Map && data['message'] != null) return data['message'].toString();
    } catch (_) {}
    return null;
  }

  Future<void> cancelTempUpload(String invoiceId) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/cancel');
    try {
      await _client.post(uri).timeout(const Duration(seconds: 10));
    } catch (_) {
      // Best-effort cleanup
    }
  }
}

