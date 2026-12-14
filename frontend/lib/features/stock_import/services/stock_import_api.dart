import 'dart:convert';
import '../../../l10n/catalog.dart';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../api_session.dart';

/// Error from the bulk stock import API, carrying the server's message.
class StockImportException implements Exception {
  StockImportException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}

/// HTTP client for /api/stock-imports (the "Bulk stock" button).
///
/// Nothing reaches the shop's stock until [confirm]: upload, column matching,
/// edits and skips only change the import under review.
class StockImportApi {
  StockImportApi({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      _baseUrl = baseUrl ?? _defaultBaseUrl;

  static const String _defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  final http.Client _client;
  final String _baseUrl;

  // Big files are checked on the server; allow for it.
  static const Duration _shortWait = Duration(seconds: 30);
  static const Duration _longWait = Duration(seconds: 180);

  Uri _uri(String path, [Map<String, String>? params]) {
    final query = <String, String>{...?params};
    return Uri.parse(
      '$_baseUrl/api/stock-imports$path',
    ).replace(queryParameters: query.isEmpty ? null : query);
  }

  Map<String, String> get _headers => {
    ...ApiSession.headers,
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  Map<String, dynamic> _import(http.Response res) {
    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}
    if (res.statusCode >= 200 && res.statusCode < 300 && body != null) {
      final job = body['import'];
      if (job is Map<String, dynamic>) return job;
    }
    var message = tx('Request failed (${res.statusCode})');
    String? code;
    if (body != null) {
      code = body['code']?.toString();
      final detail = body['detail'];
      if (body['message'] != null) {
        message = body['message'].toString();
      } else if (detail is Map && detail['message'] != null) {
        message = detail['message'].toString();
        code ??= detail['code']?.toString();
      }
    }
    throw StockImportException(message, statusCode: res.statusCode, code: code);
  }

  /// Most recent imports for the shop, newest first.
  Future<List<Map<String, dynamic>>> recent() async {
    final res = await _client
        .get(_uri(''), headers: _headers)
        .timeout(_shortWait);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = (jsonDecode(res.body) as Map<String, dynamic>)['imports'];
      return (list as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
    }
    _import(res);
    return const [];
  }

  Future<Map<String, dynamic>> upload(String fileName, Uint8List bytes) async {
    final request = http.MultipartRequest('POST', _uri(''));
    if (ApiSession.accessToken != null) {
      request.headers['Authorization'] = 'Bearer ${ApiSession.accessToken}';
    }
    request.files.add(
      http.MultipartFile.fromBytes('file', bytes, filename: fileName),
    );
    final streamed = await _client.send(request).timeout(_longWait);
    return _import(await http.Response.fromStream(streamed));
  }

  Future<Map<String, dynamic>> fetch(
    String id, {
    String? status,
    String? search,
    int page = 1,
    int pageSize = 50,
  }) async {
    final params = <String, String>{
      'page': '$page',
      'pageSize': '$pageSize',
      if (status != null && status.isNotEmpty) 'status': status,
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    final res = await _client
        .get(_uri('/$id', params), headers: _headers)
        .timeout(_longWait);
    return _import(res);
  }

  Future<Map<String, dynamic>> setColumns(
    String id,
    Map<String, String?> columnMap,
  ) async {
    final res = await _client
        .put(
          _uri('/$id/columns'),
          headers: _headers,
          body: jsonEncode({'columnMap': columnMap}),
        )
        .timeout(_longWait);
    return _import(res);
  }

  Future<Map<String, dynamic>> editRow(
    String id,
    int rowNo, {
    Map<String, dynamic>? values,
    bool? addToExisting,
  }) async {
    final res = await _client
        .patch(
          _uri('/$id/rows/$rowNo'),
          headers: _headers,
          body: jsonEncode({
            'values': ?values,
            'addToExisting': ?addToExisting,
          }),
        )
        .timeout(_longWait);
    return _import(res);
  }

  Future<Map<String, dynamic>> editRows(
    String id,
    List<int> rowNos,
    Map<String, dynamic> values,
  ) async {
    final res = await _client
        .patch(
          _uri('/$id/rows'),
          headers: _headers,
          body: jsonEncode({'rowNos': rowNos, 'values': values}),
        )
        .timeout(_longWait);
    return _import(res);
  }

  /// Skip (or bring back) [rowNos], or every row with [status].
  Future<Map<String, dynamic>> skip(
    String id, {
    List<int>? rowNos,
    String? status,
    bool skipped = true,
  }) async {
    final res = await _client
        .post(
          _uri('/$id/rows/skip'),
          headers: _headers,
          body: jsonEncode({
            'rowNos': ?rowNos,
            'status': ?status,
            'skipped': skipped,
          }),
        )
        .timeout(_longWait);
    return _import(res);
  }

  Future<Map<String, dynamic>> confirm(String id) async {
    final res = await _client
        .post(_uri('/$id/confirm'), headers: _headers)
        .timeout(_longWait);
    return _import(res);
  }

  Future<Map<String, dynamic>> cancel(String id) async {
    final res = await _client
        .post(_uri('/$id/cancel'), headers: _headers)
        .timeout(_shortWait);
    return _import(res);
  }

  /// The blank template file ("xlsx" or "csv").
  Future<Uint8List> template(String format) async {
    final res = await _client
        .get(_uri('/template', {'format': format}), headers: _headers)
        .timeout(_shortWait);
    if (res.statusCode >= 200 && res.statusCode < 300) return res.bodyBytes;
    _import(res);
    return Uint8List(0);
  }
}
