import 'dart:async';
import '../../../l10n/catalog.dart';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:pharmacy_app/api/api_client.dart';

import 'special_order_models.dart';

/// HTTP client for the special-orders API.
///
/// Mirrors `lib/api/api_client.dart` (same base URL, `X-*` headers, 15s timeout,
/// `Idempotency-Key` on writes, [ApiException] for errors) but lives in this
/// module so the shared client does not have to change. Build it from the app's
/// client with [SpecialOrdersApi.fromApiClient].
class SpecialOrdersApi {
  SpecialOrdersApi({required this.baseUrl, required this.headers, http.Client? client})
    : _client = client ?? http.Client();

  factory SpecialOrdersApi.fromApiClient(ApiClient api, {http.Client? client}) =>
      SpecialOrdersApi(baseUrl: api.baseUrl, headers: api.headers, client: client);

  final String baseUrl;
  final Map<String, String> headers;
  final http.Client _client;
  final Random _random = Random();

  static const int _maxRandomInt = 0x7fffffff; // see ApiClient: 1 << 32 is 0 on web.
  static const _timeout = Duration(seconds: 15);

  /// New idempotency key. Callers keep it for a retry of the same action.
  String newIdempotencyKey(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(_maxRandomInt)}';

  String _base(String storeId) => '/stores/$storeId/special-orders';

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? idempotencyKey,
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query == null || query.isEmpty ? null : query);
    final requestHeaders = <String, String>{
      'Content-Type': 'application/json',
      ...headers,
      if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
    };
    final encoded = body == null ? null : jsonEncode(body);
    try {
      final Future<http.Response> pending;
      if (method == 'GET') {
        pending = _client.get(uri, headers: requestHeaders);
      } else if (method == 'POST') {
        pending = _client.post(uri, headers: requestHeaders, body: encoded);
      } else {
        pending = _client.patch(uri, headers: requestHeaders, body: encoded);
      }
      final response = await pending.timeout(_timeout);
      return _decode(response);
    } on TimeoutException {
      throw ApiException('Connection timed out. Check your network and try again.', code: 'TIMEOUT');
    } on http.ClientException catch (error) {
      throw ApiException(
        tx('Could not reach the backend at $baseUrl. Check that it is running. (${error.message})'),
        code: 'BACKEND_UNAVAILABLE',
      );
    } catch (error) {
      if (error is ApiException) rethrow;
      throw ApiException(tx('The request could not be completed: $error'), code: 'REQUEST_FAILED');
    }
  }

  dynamic _decode(http.Response response) {
    dynamic decoded;
    if (response.body.isNotEmpty) {
      try {
        decoded = jsonDecode(utf8.decode(response.bodyBytes));
      } catch (_) {
        decoded = null;
      }
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300) return decoded;

    var message = 'Something went wrong. Please try again.';
    var code = 'ERROR';
    final fieldErrors = <String, String>{};
    if (decoded is Map<String, dynamic>) {
      if (decoded['code'] is String) code = decoded['code'] as String;
      final detail = decoded['detail'];
      if (detail is String) {
        message = detail;
      } else if (detail is List && detail.isNotEmpty) {
        for (final entry in detail) {
          if (entry is Map) {
            final msg = (entry['msg'] ?? 'Invalid value').toString();
            final loc = entry['loc'];
            if (loc is List && loc.isNotEmpty) fieldErrors[loc.last.toString()] = msg;
          }
        }
        final first = detail.first;
        if (first is Map && first['msg'] != null) message = first['msg'].toString();
        code = 'VALIDATION_ERROR';
      }
    }
    throw ApiException(message, code: code, statusCode: status, fieldErrors: fieldErrors);
  }

  Future<List<SpecialOrder>> listOrders(String storeId, {String? status, String? customerId}) async {
    final data = await _request('GET', _base(storeId), query: {
      if (status != null) 'status': status,
      if (customerId != null) 'customer_id': customerId,
    });
    return (((data as Map<String, dynamic>)['items'] as List?) ?? const [])
        .map((item) => SpecialOrder.fromJson(item as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<SpecialOrder> getOrder(String storeId, String orderId) async {
    final data = await _request('GET', '${_base(storeId)}/$orderId');
    return SpecialOrder.fromJson(data as Map<String, dynamic>);
  }

  Future<SpecialOrder> createOrder(
    String storeId, {
    required String customerId,
    required List<SpecialOrderItemDraft> items,
    String? poRef,
    String? note,
    required String idempotencyKey,
  }) async {
    final data = await _request(
      'POST',
      _base(storeId),
      idempotencyKey: idempotencyKey,
      body: {
        'customer_id': customerId,
        if (poRef != null && poRef.trim().isNotEmpty) 'po_ref': poRef.trim(),
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        'items': items.map((item) => item.toJson()).toList(),
      },
    );
    return SpecialOrder.fromJson(data as Map<String, dynamic>);
  }

  /// [changes] may hold `po_ref`, `note` and/or `status` (`collected` | `cancelled`).
  Future<SpecialOrder> updateOrder(String storeId, String orderId, Map<String, dynamic> changes) async {
    final data = await _request('PATCH', '${_base(storeId)}/$orderId', body: changes);
    return SpecialOrder.fromJson(data as Map<String, dynamic>);
  }

  /// Hands medicines to the customer: [itemIds], or every verified medicine when null.
  /// The order closes only when no medicine is left; a repeated call changes nothing.
  Future<SpecialOrder> collect(String storeId, String orderId, {List<String>? itemIds}) async {
    final data = await _request(
      'POST',
      '${_base(storeId)}/$orderId/collect',
      body: {if (itemIds != null) 'item_ids': itemIds},
    );
    return SpecialOrder.fromJson(data as Map<String, dynamic>);
  }

  /// [changes] may hold `status`, `eta_days` (null clears it) and/or `delay_note`.
  Future<SpecialOrderItem> updateItem(
    String storeId,
    String orderId,
    String itemId,
    Map<String, dynamic> changes,
  ) async {
    final data = await _request('PATCH', '${_base(storeId)}/$orderId/items/$itemId', body: changes);
    return SpecialOrderItem.fromJson(data as Map<String, dynamic>);
  }

  Future<MessagePreview> previewMessage(String storeId, String orderId, MessageKind kind, {String? language}) async {
    final data = await _request(
      'GET',
      '${_base(storeId)}/$orderId/messages/${kind.wire}/preview',
      query: {if (language != null) 'language': language},
    );
    return MessagePreview.fromJson(data as Map<String, dynamic>);
  }

  Future<SpecialOrderMessage> recordMessage(
    String storeId,
    String orderId, {
    required MessageKind kind,
    required String language,
    required String text,
    required String idempotencyKey,
  }) async {
    final data = await _request(
      'POST',
      '${_base(storeId)}/$orderId/messages',
      idempotencyKey: idempotencyKey,
      body: {'kind': kind.wire, 'language': language, 'text': text},
    );
    return SpecialOrderMessage.fromJson(data as Map<String, dynamic>);
  }

  Future<List<SpecialOrderMessage>> listMessages(String storeId, String orderId) async {
    final data = await _request('GET', '${_base(storeId)}/$orderId/messages');
    return (((data as Map<String, dynamic>)['items'] as List?) ?? const [])
        .map((item) => SpecialOrderMessage.fromJson(item as Map<String, dynamic>))
        .toList(growable: false);
  }
}
