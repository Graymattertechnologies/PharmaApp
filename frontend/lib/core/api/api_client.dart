import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../server_address.dart';
import '../stock_store.dart';
import '../../api_session.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

class ApiException implements Exception {
  final String message;
  final String? code;
  final int? statusCode;

  const ApiException(this.message, {this.code, this.statusCode});

  @override
  String toString() => message;
}

/// Central cross-platform API client used by all modules.
/// Handles base URL routing, timeout, auth tokens, JSON serialization, and error mapping.
class ApiClient {
  static final ApiClient _instance = ApiClient._internal();
  factory ApiClient({http.Client? client}) {
    if (client != null) {
      final custom = ApiClient._internal();
      custom._client = client;
      return custom;
    }
    return _instance;
  }
  ApiClient._internal();

  String _baseUrl = ServerAddress.v1;
  http.Client _client = http.Client();
  String? _authToken;

  String get baseUrl => _baseUrl;
  String? get authToken => _authToken;

  void setBaseUrl(String url) {
    _baseUrl = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  void setClient(http.Client client) {
    _client = client;
  }

  void setAuthToken(String? token) {
    _authToken = token;
  }

  Map<String, String> _buildHeaders({
    Map<String, String>? headers,
    String? idempotencyKey,
  }) {
    final map = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (_authToken != null && _authToken!.isNotEmpty)
        'Authorization': 'Bearer $_authToken',
      if (idempotencyKey != null && idempotencyKey.isNotEmpty)
        'Idempotency-Key': idempotencyKey,
    };
    if (headers != null) {
      map.addAll(headers);
    }
    return map;
  }

  Uri _buildUri(String path, [Map<String, dynamic>? queryParameters]) {
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final url = path.startsWith('http://') || path.startsWith('https://')
        ? path
        : '$_baseUrl/$cleanPath';
    final parsed = Uri.parse(url);
    if (queryParameters != null && queryParameters.isNotEmpty) {
      final query = Map<String, dynamic>.from(parsed.queryParameters);
      queryParameters.forEach((key, value) {
        if (value != null) {
          query[key] = value.toString();
        }
      });
      return parsed.replace(queryParameters: query);
    }
    return parsed;
  }

  dynamic _handleResponse(http.Response response) {
    dynamic decoded;
    if (response.body.isNotEmpty) {
      try {
        decoded = jsonDecode(response.body);
      } catch (e) {
        if (response.statusCode >= 200 && response.statusCode < 300) {
          throw ApiException('Failed to parse response JSON: $e', statusCode: response.statusCode);
        }
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded;
    }

    throw parseError(decoded, response.statusCode, response.body);
  }

  static ApiException parseError(dynamic decoded, int statusCode, String rawBody) {
    String message = 'The backend rejected the request.';
    String? code;

    if (decoded is Map<String, dynamic>) {
      code = decoded['code']?.toString();
      final detail = decoded['detail'];
      if (detail is Map<String, dynamic>) {
        code ??= detail['code']?.toString();
        message = detail['message']?.toString() ?? detail.toString();
      } else if (detail is String && detail.isNotEmpty) {
        message = detail;
      } else if (decoded['message'] != null) {
        message = decoded['message'].toString();
      }
    } else if (rawBody.isNotEmpty) {
      message = rawBody;
    }

    return ApiException(message, code: code, statusCode: statusCode);
  }

  // ---------------------------------------------------------------------------
  // GENERIC HTTP METHODS
  // ---------------------------------------------------------------------------
  Future<dynamic> get(
    String path, {
    Map<String, String>? headers,
    Map<String, dynamic>? queryParameters,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final uri = _buildUri(path, queryParameters);
      final response = await _client.get(uri, headers: _buildHeaders(headers: headers)).timeout(timeout);
      return _handleResponse(response);
    } on TimeoutException {
      throw const ApiException('The request timed out. Please check your connectivity and try again.');
    }
  }

  Future<dynamic> post(
    String path, {
    dynamic body,
    Map<String, String>? headers,
    String? idempotencyKey,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _client
          .post(
            uri,
            headers: _buildHeaders(headers: headers, idempotencyKey: idempotencyKey),
            body: encodedBody,
          )
          .timeout(timeout);
      return _handleResponse(response);
    } on TimeoutException {
      throw const ApiException('The request timed out. Please check your connectivity and try again.');
    }
  }

  Future<dynamic> patch(
    String path, {
    dynamic body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _client
          .patch(
            uri,
            headers: _buildHeaders(headers: headers),
            body: encodedBody,
          )
          .timeout(timeout);
      return _handleResponse(response);
    } on TimeoutException {
      throw const ApiException('The request timed out. Please check your connectivity and try again.');
    }
  }

  Future<dynamic> put(
    String path, {
    dynamic body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _client
          .put(
            uri,
            headers: _buildHeaders(headers: headers),
            body: encodedBody,
          )
          .timeout(timeout);
      return _handleResponse(response);
    } on TimeoutException {
      throw const ApiException('The request timed out. Please check your connectivity and try again.');
    }
  }

  Future<dynamic> delete(
    String path, {
    dynamic body,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final uri = _buildUri(path);
      final encodedBody = body != null ? jsonEncode(body) : null;
      final response = await _client
          .delete(
            uri,
            headers: _buildHeaders(headers: headers),
            body: encodedBody,
          )
          .timeout(timeout);
      return _handleResponse(response);
    } on TimeoutException {
      throw const ApiException('The request timed out. Please check your connectivity and try again.');
    }
  }

  // ---------------------------------------------------------------------------
  // EXISTING FEATURE-SPECIFIC HELPERS (Preserved for backwards compatibility)
  // ---------------------------------------------------------------------------
  Future<bool> isBackendReachable() async {
    final urls = [
      '$_baseUrl/health',
      if (_baseUrl.contains('127.0.0.1'))
        '${_baseUrl.replaceAll('127.0.0.1', 'localhost')}/health'
      else if (_baseUrl.contains('localhost'))
        '${_baseUrl.replaceAll('localhost', '127.0.0.1')}/health',
    ];
    for (final url in urls) {
      try {
        final response = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 5));
        if (response.statusCode == 200) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<List<Map<String, dynamic>>> getProducts({int limit = 100}) async {
    try {
      final res = await get('products', queryParameters: {'limit': limit});
      if (res is List) {
        return res.whereType<Map<String, dynamic>>().toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>?> getStockBalance({
    required String storeId,
    required String productId,
  }) async {
    try {
      return await getStockBalanceStrict(storeId: storeId, productId: productId);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> createMedicine(Map<String, dynamic> payload) async {
    try {
      return await createMedicineStrict(payload);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> createMedicineStrict(Map<String, dynamic> payload) async {
    final res = await post('products', body: payload);
    return res is Map<String, dynamic> ? res : {};
  }

  Future<Map<String, dynamic>> updateMedicineStrict({
    required String productId,
    required Map<String, dynamic> payload,
  }) async {
    final res = await patch('products/$productId', body: payload);
    return res is Map<String, dynamic> ? res : {};
  }

  Future<List<Map<String, dynamic>>> getSuppliers({
    String? storeId,
    bool activeOnly = false,
  }) async {
    storeId ??= StockStore.id;
    try {
      final res = await get(
        'stores/$storeId/suppliers',
        headers: {'X-Store-Id': storeId},
        queryParameters: {'active_only': activeOnly},
      );
      if (res is List) {
        return res.whereType<Map<String, dynamic>>().toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> createSupplierStrict({
    String? storeId,
    required Map<String, dynamic> payload,
  }) async {
    storeId ??= StockStore.id;
    final res = await post(
      'stores/$storeId/suppliers',
      headers: {'X-Store-Id': storeId},
      body: payload,
    );
    return res is Map<String, dynamic> ? res : {};
  }

  Future<Map<String, dynamic>> updateSupplierStrict({
    String? storeId,
    required String supplierId,
    required Map<String, dynamic> payload,
  }) async {
    storeId ??= StockStore.id;
    final res = await patch(
      'stores/$storeId/suppliers/$supplierId',
      headers: {'X-Store-Id': storeId},
      body: payload,
    );
    return res is Map<String, dynamic> ? res : {};
  }

  Future<Map<String, dynamic>?> getSupplier({
    String? storeId,
    required String supplierId,
  }) async {
    storeId ??= StockStore.id;
    try {
      final res = await get(
        'stores/$storeId/suppliers/$supplierId',
        headers: {'X-Store-Id': storeId},
      );
      if (res is Map<String, dynamic>) return res;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> getPurchaseOrders({
    String? storeId,
    String? status,
  }) async {
    storeId ??= StockStore.id;
    try {
      final res = await get(
        'stores/$storeId/purchase-orders',
        headers: {'X-Store-Id': storeId},
        queryParameters: status != null ? {'status': status} : null,
      );
      if (res is List) {
        return res.whereType<Map<String, dynamic>>().toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> createPurchaseOrderStrict({
    String? storeId,
    required Map<String, dynamic> payload,
  }) async {
    storeId ??= StockStore.id;
    final res = await post(
      'stores/$storeId/purchase-orders',
      headers: {'X-Store-Id': storeId},
      body: payload,
    );
    return res is Map<String, dynamic> ? res : {};
  }

  Future<Map<String, dynamic>> sendPurchaseOrderStrict({
    String? storeId,
    required String poId,
  }) async {
    storeId ??= StockStore.id;
    final res = await post(
      'stores/$storeId/purchase-orders/$poId/send',
      headers: {'X-Store-Id': storeId},
      body: const {},
    );
    return res is Map<String, dynamic> ? res : {};
  }

  /// Checks in the goods delivered against a purchase order. The server adds
  /// the stock; sending the same [idempotencyKey] again does not add it twice.
  Future<Map<String, dynamic>> receivePurchaseOrderStrict({
    required String storeId,
    required String poId,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
  }) async {
    final res = await post(
      'stores/$storeId/purchase-orders/$poId/receipts',
      headers: {'X-Store-Id': storeId},
      body: payload,
      idempotencyKey: idempotencyKey,
      timeout: const Duration(seconds: 20),
    );
    if (res is! Map<String, dynamic>) {
      throw const ApiException('The server did not confirm the receipt.');
    }
    return res;
  }

  Future<Map<String, dynamic>> cancelPurchaseOrderStrict({
    String? storeId,
    required String poId,
  }) async {
    storeId ??= StockStore.id;
    final res = await post(
      'stores/$storeId/purchase-orders/$poId/cancel',
      headers: {'X-Store-Id': storeId},
      body: const {},
    );
    return res is Map<String, dynamic> ? res : {};
  }

  Future<List<Map<String, dynamic>>> getSalesReports({String? status}) async {
    try {
      final res = await get('sales-reports', queryParameters: status != null ? {'status': status} : null);
      if (res is List) {
        return res.whereType<Map<String, dynamic>>().toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>?> getSalesReport(String reportId) async {
    try {
      final res = await get('sales-reports/$reportId');
      if (res is Map<String, dynamic>) return res;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Calls PUT /sales-reports/{reportId}/lines to sync resolved lines with the backend
  Future<Map<String, dynamic>?> updateSalesReportLines({
    required String reportId,
    required List<Map<String, dynamic>> lines,
  }) async {
    try {
      final res = await put('sales-reports/$reportId/lines', body: {'lines': lines});
      if (res is Map<String, dynamic>) return res;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Calls POST /sales-reports/{reportId}/confirm-and-post which deducts stock
  /// AND marks the backend sales report as POSTED in a single atomic operation.
  Future<Map<String, dynamic>?> confirmSalesReport({
    required String reportId,
    required String idempotencyKey,
  }) async {
    try {
      final res = await post(
        'sales-reports/$reportId/confirm-and-post',
        body: {},
        idempotencyKey: idempotencyKey,
        timeout: const Duration(seconds: 30),
      );
      if (res is Map<String, dynamic>) return res;
      return null;
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('Could not confirm sales report: $e');
    }
  }

  Future<Map<String, dynamic>> getStockBalanceStrict({
    required String storeId,
    required String productId,
  }) async {
    final res = await get('stores/$storeId/inventory/$productId/balance');
    return res is Map<String, dynamic> ? res : {};
  }

  Future<Map<String, dynamic>?> postGoodsReceipt({
    required String storeId,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
  }) async {
    try {
      return await postGoodsReceiptStrict(
        storeId: storeId,
        payload: payload,
        idempotencyKey: idempotencyKey,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> postGoodsReceiptStrict({
    required String storeId,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
  }) async {
    final res = await post(
      'stores/$storeId/inventory/receive',
      body: payload,
      idempotencyKey: idempotencyKey,
      timeout: const Duration(seconds: 20),
    );
    return res is Map<String, dynamic> ? res : {};
  }

  Future<Map<String, dynamic>?> postSalesDeduction({
    required String storeId,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
  }) async {
    try {
      return await postSalesDeductionStrict(
        storeId: storeId,
        payload: payload,
        idempotencyKey: idempotencyKey,
      );
    } catch (_) {
      return null;
    }
  }

  /// Strict variant used by Manual Transaction. It preserves backend errors
  /// and always completes with either a result or a recoverable exception.
  Future<Map<String, dynamic>> postSalesDeductionStrict({
    required String storeId,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
  }) async {
    try {
      final res = await post(
        'stores/$storeId/inventory/deduct',
        body: payload,
        idempotencyKey: idempotencyKey,
        timeout: const Duration(seconds: 30),
      );
      return res is Map<String, dynamic> ? res : {};
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(
        'The server did not respond in time. The transaction status is uncertain; retrying is safe because the same idempotency key is preserved.',
      );
    } catch (error) {
      throw ApiException('Transaction request failed: $error');
    }
  }

  Future<Map<String, dynamic>?> scanDocumentImage({
    required List<int> imageBytes,
    required String fileName,
    required String mimeType,
    required String documentType,
  }) async {
    final candidateBases = <String>[
      _baseUrl,
      if (_baseUrl.contains('127.0.0.1'))
        _baseUrl.replaceAll('127.0.0.1', 'localhost')
      else if (_baseUrl.contains('localhost'))
        _baseUrl.replaceAll('localhost', '127.0.0.1'),
    ];

    ApiException? lastApiException;
    dynamic lastNetworkException;

    for (final base in candidateBases) {
      final uri = Uri.parse('$base/ocr/scan-image').replace(queryParameters: {'document_type': documentType});
      final request = http.MultipartRequest('POST', uri);
      // Signed-in scans are matched against this shop's own stock.
      final token = (_authToken?.isNotEmpty ?? false) ? _authToken : ApiSession.accessToken;
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        imageBytes,
        filename: fileName,
        contentType: MediaType.parse(mimeType),
      ));

      try {
        final streamed = await _client.send(request).timeout(const Duration(seconds: 75));
        final response = await http.Response.fromStream(streamed);
        if (response.statusCode == 201) return _decodeMap(response.body);

        final decoded = _decodeAny(response.body);
        final msg = parseError(decoded, response.statusCode, response.body).message;
        throw ApiException('OCR failed (HTTP ${response.statusCode}): $msg', statusCode: response.statusCode);
      } on ApiException catch (e) {
        lastApiException = e;
        break;
      } catch (e) {
        lastNetworkException = e;
      }
    }

    if (lastApiException != null) {
      throw lastApiException;
    }
    throw ApiException('Could not reach the backend OCR service: $lastNetworkException');
  }

  Map<String, dynamic> _decodeMap(String body) {
    final value = _decodeAny(body);
    if (value is Map<String, dynamic>) return value;
    throw const ApiException('The backend returned an invalid JSON object.');
  }

  dynamic _decodeAny(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }
}
