import 'dart:async';
import '../../l10n/catalog.dart';
import 'dart:convert';
import 'dart:typed_data';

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

/// The server's answer about a bill being checked.
class BillReply {
  final Map<String, dynamic>? data;

  /// The error's own details, such as the check that refused an approval.
  final Map<String, dynamic>? detail;
  final String? errorMessage;

  const BillReply({this.data, this.detail, this.errorMessage});

  bool get success => data != null;
  String? get code => detail?['code']?.toString();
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

  // ── Checking a bill ────────────────────────────────────────────────────────

  Future<BillReply> _bill(String method, String path, {Object? body, int seconds = 30}) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$path');
    try {
      final request = http.Request(method, uri);
      if (body != null) {
        request.headers['content-type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await http.Response.fromStream(await _client.send(request)).timeout(Duration(seconds: seconds));
      return _billReply(response);
    } on TimeoutException {
      return const BillReply(errorMessage: 'The server took too long. Please try again.');
    } catch (_) {
      return const BillReply(errorMessage: 'Could not reach the server. Check your connection and retry.');
    }
  }

  static BillReply _billReply(http.Response response) {
    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {}
    if (response.statusCode == 200 && json is Map<String, dynamic>) return BillReply(data: json);
    final detail = json is Map ? json['detail'] : null;
    // Values the form refused come as a list; show the first one's wording.
    final first = detail is List && detail.isNotEmpty ? detail.first : null;
    return BillReply(
      detail: detail is Map<String, dynamic> ? detail : null,
      errorMessage: (detail is Map ? detail['message'] : first is Map ? first['msg'] : null)?.toString() ??
          _detailMessage(response.body) ??
          'Something went wrong. Please try again.',
    );
  }

  static List<Map<String, String>> _reasons(Map<String, String> accepted) =>
      [for (final e in accepted.entries) {'key': e.key, 'reason': e.value}];

  /// Adds another page to an uploaded bill that is not read yet.
  Future<BillReply> addPage(String invoiceId, InvoiceFileItem page) async {
    final uri = Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/pages');
    try {
      final request = http.MultipartRequest('POST', uri)
        ..files.add(http.MultipartFile.fromBytes('file', page.bytes!, filename: page.fileName));
      final response = await http.Response.fromStream(await _client.send(request)).timeout(const Duration(seconds: 60));
      return _billReply(response);
    } catch (_) {
      return const BillReply(errorMessage: 'Could not reach the server. Check your connection and retry.');
    }
  }

  /// Reads the bill. Doubtful photos can take most of a minute.
  Future<BillReply> scanBill(String invoiceId) => _bill('POST', '$invoiceId/scan', seconds: 120);
  Future<BillReply> fetchBill(String invoiceId) => _bill('GET', '$invoiceId/bill');
  Future<BillReply> checkBill(String invoiceId, Map<String, dynamic> form) =>
      _bill('POST', '$invoiceId/check', body: {'form': form});
  Future<BillReply> saveBill(String invoiceId, Map<String, dynamic> form, Map<String, String> accepted) =>
      _bill('PUT', '$invoiceId/bill', body: {'form': form, 'accepted': _reasons(accepted)});
  Future<BillReply> approveBill(String invoiceId, Map<String, dynamic> form, Map<String, String> accepted) =>
      _bill('POST', '$invoiceId/approve', body: {'form': form, 'accepted': _reasons(accepted)}, seconds: 60);
  Future<BillReply> rejectBill(String invoiceId, Map<String, dynamic> form, String reason) =>
      _bill('POST', '$invoiceId/reject', body: {'form': form, 'reason': reason});
  Future<BillReply> billHistory(String invoiceId) => _bill('GET', '$invoiceId/history');

  /// The shop's check limits; with [save], stores new ones first.
  Future<BillReply> billSettings({Map<String, num?>? save}) =>
      _bill(save == null ? 'GET' : 'PUT', 'bill-check-settings', body: save);

  /// One page of the bill as a picture, or null when it cannot be loaded.
  Future<Uint8List?> billPage(String invoiceId, int page) async {
    try {
      final response = await _client
          .get(Uri.parse('$baseUrl/api/v1/stores/$storeId/purchase-invoices/$invoiceId/pages/$page'))
          .timeout(const Duration(seconds: 30));
      return response.statusCode == 200 ? response.bodyBytes : null;
    } catch (_) {
      return null;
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

