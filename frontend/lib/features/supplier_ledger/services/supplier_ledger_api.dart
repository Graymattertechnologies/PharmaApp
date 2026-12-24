import 'dart:convert';
import '../../../l10n/catalog.dart';

import 'package:http/http.dart' as http;

import '../../../api_session.dart';
import '../models/supplier_ledger_models.dart';

/// Error from the supplier ledger API, carrying the server's message.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// HTTP client for the supplier ledger endpoints under /api/supplier-ledger.
///
/// The shop comes from the signed-in session: owners are scoped by the server,
/// and the super admin's chosen shop is sent as `storeId`.
class SupplierLedgerApi {
  SupplierLedgerApi({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? _defaultBaseUrl;

  static const String _defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  final http.Client _client;
  final String _baseUrl;

  Uri _uri(String path, [Map<String, String>? params]) {
    // Owners are scoped to their own shop by the server from the sign-in.
    final query = <String, String>{...?params};
    return Uri.parse('$_baseUrl/api/supplier-ledger$path')
        .replace(queryParameters: query.isEmpty ? null : query);
  }

  Map<String, String> _headers({String? idempotencyKey}) {
    return {
      ...ApiSession.headers,
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (idempotencyKey != null && idempotencyKey.isNotEmpty)
        'Idempotency-Key': idempotencyKey,
    };
  }

  String _extractError(http.Response res) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        if (decoded['message'] != null) return decoded['message'].toString();
        final detail = decoded['detail'];
        if (detail is Map<String, dynamic> && detail['message'] != null) {
          return detail['message'].toString();
        }
        if (detail != null) return detail.toString();
      }
    } catch (_) {}
    return tx('Request failed (${res.statusCode})');
  }

  Future<CentralSupplierLedgerModel> fetchCentralLedger({
    String filter = 'all',
    String? search,
  }) async {
    final params = <String, String>{'filter': filter};
    if (search != null && search.trim().isNotEmpty) {
      params['search'] = search.trim();
    }
    final uri = _uri('', params);
    final res = await _client
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return CentralSupplierLedgerModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<SupplierStatementModel> fetchSupplierStatement(
    String supplierId, {
    String? fromDate,
    String? toDate,
  }) async {
    final params = <String, String>{};
    if (fromDate != null && fromDate.isNotEmpty) params['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) params['to_date'] = toDate;
    final uri = _uri('/suppliers/$supplierId/statement', params);
    final res = await _client
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return SupplierStatementModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<AllocationSuggestionResponseModel> suggestAllocation(
    String supplierId,
    double amount,
  ) async {
    final uri = _uri('/suppliers/$supplierId/payments/suggest-allocation');
    final res = await _client
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({'amount': amount.toStringAsFixed(2)}),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return AllocationSuggestionResponseModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<SupplierPaymentModel> recordPayment({
    required String supplierId,
    required String paymentType,
    required String paymentDate,
    required double amount,
    required String paymentMode,
    String? referenceNumber,
    String? notes,
    String? supplierName,
    List<Map<String, dynamic>> allocations = const [],
    bool retainExcessAsAdvance = true,
    bool confirmAsAdvance = false,
    String? idempotencyKey,
  }) async {
    final uri = _uri('/suppliers/$supplierId/payments');
    final payload = {
      'payment_type': paymentType,
      'payment_date': paymentDate,
      'amount': amount.toStringAsFixed(2),
      'payment_mode': paymentMode,
      if (referenceNumber != null && referenceNumber.trim().isNotEmpty)
        'reference_number': referenceNumber.trim(),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      if (supplierName != null && supplierName.trim().isNotEmpty)
        'supplier_name': supplierName.trim(),
      'allocations': allocations,
      'retain_excess_as_advance': retainExcessAsAdvance,
      'confirm_as_advance': confirmAsAdvance,
      if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
    };
    final res = await _client
        .post(
          uri,
          headers: _headers(idempotencyKey: idempotencyKey),
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return SupplierPaymentModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<SupplierPaymentModel> allocateExistingPayment({
    required String supplierId,
    required String paymentId,
    required String allocationDate,
    required List<Map<String, dynamic>> allocations,
  }) async {
    final uri = _uri('/suppliers/$supplierId/payments/$paymentId/allocate');
    final res = await _client
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({
            'allocation_date': allocationDate,
            'allocations': allocations,
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return SupplierPaymentModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<SupplierPaymentModel> reversePayment({
    required String supplierId,
    required String paymentId,
    required String reason,
  }) async {
    final uri = _uri('/suppliers/$supplierId/payments/$paymentId/reverse');
    final res = await _client
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({'reason': reason.trim()}),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return SupplierPaymentModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<OpeningBalanceModel> createOpeningBalance({
    required String supplierId,
    required String balanceType,
    required double amount,
    required String effectiveDate,
    String? referenceNumber,
    String? description,
    String? notes,
    String? supplierName,
  }) async {
    final uri = _uri('/suppliers/$supplierId/opening-balances');
    final res = await _client
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({
            'balance_type': balanceType,
            'amount': amount.toStringAsFixed(2),
            'effective_date': effectiveDate,
            if (referenceNumber != null && referenceNumber.trim().isNotEmpty)
              'reference_number': referenceNumber.trim(),
            if (description != null && description.trim().isNotEmpty)
              'description': description.trim(),
            if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
            if (supplierName != null && supplierName.trim().isNotEmpty)
              'supplier_name': supplierName.trim(),
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return OpeningBalanceModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<List<SupplierPayableInvoiceModel>> fetchOutstandingInvoicesReport({
    bool overdueOnly = false,
    String? supplierId,
  }) async {
    final params = <String, String>{
      'overdue_only': overdueOnly.toString(),
      if (supplierId != null && supplierId.isNotEmpty) 'supplier_id': supplierId,
    };
    final uri = _uri('/reports/outstanding-invoices', params);
    final res = await _client
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final raw = jsonDecode(res.body) as List<dynamic>;
      return raw
          .whereType<Map<String, dynamic>>()
          .map(SupplierPayableInvoiceModel.fromJson)
          .toList();
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  /// Supplier bills past their due date, most overdue first.
  Future<List<SupplierPayableInvoiceModel>> fetchOverdueInvoicesReport({
    String? supplierId,
  }) async {
    final params = <String, String>{
      if (supplierId != null && supplierId.isNotEmpty) 'supplier_id': supplierId,
    };
    final uri = _uri('/reports/overdue', params);
    final res = await _client
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final raw = jsonDecode(res.body) as List<dynamic>;
      final list = raw
          .whereType<Map<String, dynamic>>()
          .map(SupplierPayableInvoiceModel.fromJson)
          .toList()
        ..sort((a, b) => b.daysOverdue.compareTo(a.daysOverdue));
      return list;
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  /// Suppliers holding money paid ahead of their bills (an advance).
  Future<CentralSupplierLedgerModel> fetchAdvancesReport({String? search}) async {
    final params = <String, String>{
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    final uri = _uri('/reports/advances', params);
    final res = await _client
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return CentralSupplierLedgerModel.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }

  Future<List<SupplierPaymentModel>> fetchPaymentHistoryReport({
    String? supplierId,
  }) async {
    final params = <String, String>{
      if (supplierId != null && supplierId.isNotEmpty) 'supplier_id': supplierId,
    };
    final uri = _uri('/reports/payments', params);
    final res = await _client
        .get(uri, headers: _headers())
        .timeout(const Duration(seconds: 12));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final raw = jsonDecode(res.body) as List<dynamic>;
      return raw
          .whereType<Map<String, dynamic>>()
          .map(SupplierPaymentModel.fromJson)
          .toList();
    }
    throw ApiException(_extractError(res), statusCode: res.statusCode);
  }
}
