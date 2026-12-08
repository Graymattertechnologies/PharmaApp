import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:pharmacy_app/core/api/api_client.dart';
import '../../../core/stock_store.dart';

class SalesReportApiService {
  final ApiClient _apiClient = ApiClient();
  final http.Client _client = http.Client();

  String get _baseUrl => _apiClient.baseUrl;

  Map<String, String> _headers([String? idempotencyKey]) => {
        'content-type': 'application/json',
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'Idempotency-Key': idempotencyKey,
      };

  /// List sales reports with optional status and pagination
  Future<List<Map<String, dynamic>>> listReports({
    String? status,
    String? storeId,
    int skip = 0,
    int limit = 100,
  }) async {
    storeId ??= StockStore.id;
    final params = <String, String>{
      'store_id': storeId,
      'skip': skip.toString(),
      'limit': limit.toString(),
      if (status != null && status.isNotEmpty) 'status': status,
    };
    final uri = Uri.parse('$_baseUrl/sales-reports').replace(queryParameters: params);
    final response = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final decoded = jsonDecode(response.body);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    }
    return [];
  }

  /// Get single report by ID
  Future<Map<String, dynamic>?> getReport(String reportId) async {
    final uri = Uri.parse('$_baseUrl/sales-reports/$reportId');
    final response = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    }
    return null;
  }

  /// Scan / upload report draft
  Future<Map<String, dynamic>> scanReport({
    required String fileName,
    required String reportReference,
    required DateTime reportDate,
    String scenario = 'standard',
    String? storeId,
    String createdBy = 'pharmacist',
  }) async {
    storeId ??= StockStore.id;
    final uri = Uri.parse('$_baseUrl/sales-reports/scan');
    final payload = {
      'file_name': fileName,
      'report_reference': reportReference,
      'report_date': reportDate.toIso8601String().split('T')[0],
      'scenario': scenario,
      'store_id': storeId,
      'created_by': createdBy,
    };
    final response = await _client
        .post(uri, headers: _headers(), body: jsonEncode(payload))
        .timeout(const Duration(seconds: 20));
    final decoded = jsonDecode(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException(
      decoded is Map && decoded['detail'] != null ? decoded['detail'].toString() : 'Failed to scan report',
      statusCode: response.statusCode,
    );
  }

  /// Update lines
  Future<Map<String, dynamic>> updateReportLines(
    String reportId,
    List<Map<String, dynamic>> lines,
  ) async {
    final uri = Uri.parse('$_baseUrl/sales-reports/$reportId/lines');
    final response = await _client
        .put(uri, headers: _headers(), body: jsonEncode({'lines': lines}))
        .timeout(const Duration(seconds: 15));
    final decoded = jsonDecode(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException(
      decoded is Map && decoded['detail'] != null ? decoded['detail'].toString() : 'Failed to update report lines',
      statusCode: response.statusCode,
    );
  }

  /// Confirm and post with FEFO stock deduction
  Future<Map<String, dynamic>> confirmAndPost(
    String reportId, {
    String? idempotencyKey,
  }) async {
    final uri = Uri.parse('$_baseUrl/sales-reports/$reportId/confirm-and-post');
    final response = await _client
        .post(uri, headers: _headers(idempotencyKey))
        .timeout(const Duration(seconds: 25));
    final decoded = jsonDecode(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException(
      decoded is Map && decoded['detail'] != null ? decoded['detail'].toString() : 'Failed to post sales report',
      statusCode: response.statusCode,
    );
  }

  /// Soft delete a report draft
  Future<Map<String, dynamic>> softDeleteReport(
    String reportId, {
    String deletedBy = 'operator',
  }) async {
    final uri = Uri.parse('$_baseUrl/sales-reports/$reportId?deleted_by=$deletedBy');
    final response = await _client.delete(uri, headers: _headers()).timeout(const Duration(seconds: 15));
    final decoded = jsonDecode(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException(
      decoded is Map && decoded['detail'] != null ? decoded['detail'].toString() : 'Failed to soft delete report',
      statusCode: response.statusCode,
    );
  }

  /// Get audit trail
  Future<List<Map<String, dynamic>>> getAuditTrail(String reportId) async {
    final uri = Uri.parse('$_baseUrl/sales-reports/$reportId/audit-trail');
    final response = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    }
    return [];
  }
}
