import 'dart:async';
import '../core/offline/offline_sync.dart';
import '../l10n/catalog.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  final String message;
  final String code;
  final int? statusCode;
  final Map<String, String> fieldErrors;

  ApiException(
    this.message, {
    this.code = 'ERROR',
    this.statusCode,
    Map<String, String>? fieldErrors,
  }) : fieldErrors = fieldErrors ?? const {};

  bool get isOffline => code == 'OFFLINE';
  bool get isDuplicate => code == 'DUPLICATE_MOBILE';
  bool get isValidation => statusCode == 422;

  @override
  String toString() {
    final status = statusCode == null ? '' : '$statusCode ';
    return '$status$code: $message';
  }
}

class ApiClient {
  ApiClient({required this.baseUrl, required this.headers, http.Client? client})
    : _client = client ?? http.Client();

  final String baseUrl;
  final Map<String, String> headers;
  final http.Client _client;
  final Random _random = Random();

  // Upper bound for Random.nextInt. Must stay <= 2^32 AND avoid the expression
  // `1 << 32`: on the web (dart2js) bitwise shifts are 32-bit, so `1 << 32`
  // evaluates to 0 and nextInt(0) throws RangeError. 2^31 - 1 is safe on every
  // platform.
  static const int _maxRandomInt = 0x7fffffff;

  String _idempotencyKey() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(_maxRandomInt)}';

  Map<String, String> _mergeHeaders({
    bool idempotent = false,
    String? idempotencyKey,
  }) {
    final merged = <String, String>{
      'Content-Type': 'application/json',
      ...headers,
    };
    if (idempotent || idempotencyKey != null) {
      merged['Idempotency-Key'] = idempotencyKey ?? _idempotencyKey();
    }
    return merged;
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool idempotent = false,
    String? idempotencyKey,
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final requestHeaders = _mergeHeaders(
      idempotent: idempotent,
      idempotencyKey: idempotencyKey,
    );
    try {
      http.Response response;
      if (method == 'GET') {
        response = await _client
            .get(uri, headers: requestHeaders)
            .timeout(const Duration(seconds: 15));
      } else if (method == 'POST') {
        response = await _client
            .post(
              uri,
              headers: requestHeaders,
              body: body == null ? null : jsonEncode(body),
            )
            .timeout(const Duration(seconds: 15));
      } else {
        response = await _client
            .patch(
              uri,
              headers: requestHeaders,
              body: body == null ? null : jsonEncode(body),
            )
            .timeout(const Duration(seconds: 15));
      }
      return _decode(response);
    } on TimeoutException {
      throw ApiException(
        'Connection timed out. Check your network and try again.',
        code: 'TIMEOUT',
      );
    } on http.ClientException catch (error) {
      throw ApiException(
        tx('Could not reach the backend at $baseUrl. Check that it is running and that browser access is allowed. (${error.message})'),
        code: 'BACKEND_UNAVAILABLE',
      );
    } catch (error) {
      if (error is ApiException) rethrow;
      throw ApiException(
        tx('The request could not be completed: $error'),
        code: 'REQUEST_FAILED',
      );
    }
  }

  dynamic _decode(http.Response response) {
    final status = response.statusCode;
    dynamic decoded;
    if (response.body.isNotEmpty) {
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        decoded = null;
      }
    }
    if (status >= 200 && status < 300) {
      return decoded;
    }
    String message = 'Something went wrong. Please try again.';
    String code = 'ERROR';
    final fieldErrors = <String, String>{};
    if (decoded is Map<String, dynamic>) {
      if (decoded['code'] is String) {
        code = decoded['code'] as String;
      }
      final detail = decoded['detail'];
      if (detail is String) {
        message = detail;
      } else if (detail is List && detail.isNotEmpty) {
        final messages = <String>[];
        for (final entry in detail) {
          if (entry is Map) {
            final msg = (entry['msg'] ?? 'Invalid value').toString();
            messages.add(msg);
            final loc = entry['loc'];
            if (loc is List && loc.isNotEmpty) {
              fieldErrors[loc.last.toString()] = msg;
            }
          }
        }
        if (messages.isNotEmpty) {
          message = messages.first;
        }
      } else if (detail is Map) {
        if (detail.containsKey('message')) {
          message = detail['message'].toString();
        }
        if (detail.containsKey('msg')) {
          message = detail['msg'].toString();
        }
        if (detail['code'] is String) {
          code = detail['code'] as String;
        }
      }
      if (decoded['message'] is String && detail is! String) {
        message = decoded['message'] as String;
      }
    }
    throw ApiException(
      message,
      code: code,
      statusCode: status,
      fieldErrors: fieldErrors,
    );
  }

  Future<CustomerListResult> listCustomers(
    String storeId, {
    String? search,
    String filter = 'all',
  }) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/customers',
      query: {
        if (search != null && search.isNotEmpty) 'search': search,
        'filter': filter,
      },
    );
    return CustomerListResult.fromJson(data as Map<String, dynamic>);
  }

  Future<List<MedicineOption>> listMedicines(String storeId) async {
    final data = await _request('GET', '/stores/$storeId/medicines');
    return ((data as List?) ?? const [])
        .map((item) => MedicineOption.fromJson(item as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<Customer> getCustomer(String storeId, String customerId) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/customers/$customerId',
    );
    return Customer.fromJson(data as Map<String, dynamic>);
  }

  Future<Customer> updateCustomer(
    String storeId,
    String customerId,
    Map<String, dynamic> payload,
  ) async {
    final data = await _request(
      'PATCH',
      '/stores/$storeId/customers/$customerId',
      body: payload,
      idempotent: true,
    );
    return Customer.fromJson(data as Map<String, dynamic>);
  }

  Future<Customer> createCustomer(
    String storeId,
    Map<String, dynamic> payload,
  ) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/customers',
      body: payload,
      idempotent: true,
    );
    return Customer.fromJson(data as Map<String, dynamic>);
  }

  Future<List<PrescriptionRecord>> listCustomerPrescriptions(
    String storeId,
    String customerId,
  ) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/customers/$customerId/prescriptions',
    );
    return ((data as List?) ?? const [])
        .map(
          (entry) => PrescriptionRecord.fromJson(entry as Map<String, dynamic>),
        )
        .toList(growable: false);
  }

  Future<PrescriptionRecord> uploadCustomerPrescription(
    String storeId,
    String customerId, {
    required String filename,
    required List<int> bytes,
  }) async {
    final uri = Uri.parse(
      '$baseUrl/stores/$storeId/customers/$customerId/prescriptions/photo',
    );
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(headers)
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          Uint8List.fromList(bytes),
          filename: filename,
        ),
      );
    try {
      final streamed = await _client
          .send(request)
          .timeout(const Duration(minutes: 2));
      final response = await http.Response.fromStream(streamed);
      if (OfflineSync.wasQueued(response)) {
        // Kept on this device: it uploads by itself once the connection is back.
        final data = _decode(response) as Map<String, dynamic>;
        return PrescriptionRecord(
          id: data['id'].toString(),
          customerId: customerId,
          photoRef: null,
          photoUploadEnabled: true,
          status: 'waiting_to_sync',
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        );
      }
      return PrescriptionRecord.fromJson(
        _decode(response) as Map<String, dynamic>,
      );
    } on TimeoutException {
      throw ApiException(
        'Prescription upload timed out. Try again.',
        code: 'TIMEOUT',
      );
    } on http.ClientException catch (error) {
      throw ApiException(
        tx('Could not reach the backend at $baseUrl. (${error.message})'),
        code: 'BACKEND_UNAVAILABLE',
      );
    }
  }

  Future<void> deleteCustomerPrescription(
    String storeId,
    String customerId,
    String prescriptionId,
  ) async {
    final uri = Uri.parse(
      '$baseUrl/stores/$storeId/customers/$customerId/prescriptions/$prescriptionId',
    );
    try {
      final response = await _client
          .delete(uri, headers: _mergeHeaders())
          .timeout(const Duration(seconds: 15));
      _decode(response);
    } on TimeoutException {
      throw ApiException('Prescription removal timed out. Try again.', code: 'TIMEOUT');
    } on http.ClientException catch (error) {
      throw ApiException(tx('Could not reach the backend at $baseUrl. (${error.message})'), code: 'BACKEND_UNAVAILABLE');
    }
  }

  Future<Uint8List> getCustomerPrescriptionPhoto(
    String storeId,
    String customerId,
  ) async {
    final uri = Uri.parse(
      '$baseUrl/stores/$storeId/customers/$customerId/prescriptions/photo',
    );
    try {
      final response = await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _decode(response);
      }
      return response.bodyBytes;
    } on TimeoutException {
      throw ApiException('Prescription download timed out.', code: 'TIMEOUT');
    } on http.ClientException catch (error) {
      throw ApiException(
        tx('Could not reach the backend at $baseUrl. (${error.message})'),
        code: 'BACKEND_UNAVAILABLE',
      );
    }
  }

  Future<Customer> archiveCustomer(String storeId, String customerId) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/customers/$customerId/archive',
    );
    return Customer.fromJson(data as Map<String, dynamic>);
  }

  Future<Customer> restoreCustomer(String storeId, String customerId) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/customers/$customerId/restore',
    );
    return Customer.fromJson(data as Map<String, dynamic>);
  }

  Future<Refill> createRefill(
    String storeId,
    String customerId,
    Map<String, dynamic> payload,
  ) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/customers/$customerId/refills',
      body: payload,
      idempotent: true,
    );
    return Refill.fromJson(data as Map<String, dynamic>);
  }

  Future<List<Refill>> listCustomerRefills(
    String storeId,
    String customerId,
  ) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/customers/$customerId/refills',
    );
    return ((data as List?) ?? const [])
        .map((e) => Refill.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<Refill>> listDueRefills(
    String storeId, {
    String bucket = 'due',
  }) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/refills/due',
      query: {'bucket': bucket},
    );
    return ((data as List?) ?? const [])
        .map((e) => Refill.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Refill> getRefill(String storeId, String refillId) async {
    final data = await _request('GET', '/stores/$storeId/refills/$refillId');
    return Refill.fromJson(data as Map<String, dynamic>);
  }

  Future<Refill> markDelivered(String storeId, String refillId) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/refills/$refillId/delivered',
      idempotent: true,
    );
    return Refill.fromJson(data as Map<String, dynamic>);
  }

  Future<Refill> stopRefill(String storeId, String refillId) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/refills/$refillId/stop',
      idempotent: true,
    );
    return Refill.fromJson(data as Map<String, dynamic>);
  }

  Future<void> sendReminderNow(String storeId, String refillId) async {
    await _request(
      'POST',
      '/stores/$storeId/refills/$refillId/reminders/send-now',
      idempotent: true,
    );
  }

  Future<void> recordManualReminder(
    String storeId,
    String refillId,
    String language,
    String idempotencyKey, [
    String reminderTime = '10:00',
  ]) async {
    await _request(
      'POST',
      '/stores/$storeId/refills/$refillId/reminders/manual-sent',
      query: {'language': language, 'reminder_time': reminderTime},
      idempotencyKey: idempotencyKey,
    );
  }

  Future<void> recordManualCustomerReminder(
    String storeId,
    String customerId,
    List<String> refillIds,
    String language,
    String idempotencyKey,
    String reminderTime,
  ) async {
    await _request(
      'POST',
      '/stores/$storeId/customers/$customerId/reminder-logs/manual-sent',
      query: {'reminder_time': reminderTime},
      body: {'refill_ids': refillIds, 'language': language},
      idempotencyKey: idempotencyKey,
    );
  }

  Future<void> logCall(String storeId, String refillId) async {
    await _request('POST', '/stores/$storeId/refills/$refillId/reminders/call');
  }

  Future<List<ReminderEvent>> listReminders(
    String storeId,
    String refillId,
  ) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/refills/$refillId/reminders',
    );
    return ((data as List?) ?? const [])
        .map((e) => ReminderEvent.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<UdhaarListResult> listUdhaar(String storeId) async {
    final data = await _request('GET', '/stores/$storeId/udhaar');
    return UdhaarListResult.fromJson(data as Map<String, dynamic>);
  }

  Future<UdhaarLedger> getUdhaarLedger(
    String storeId,
    String customerId,
  ) async {
    final data = await _request('GET', '/stores/$storeId/udhaar/$customerId');
    return UdhaarLedger.fromJson(data as Map<String, dynamic>);
  }

  Future<List<Map<String, dynamic>>> listCollectionHistory(
    String storeId,
  ) async {
    final data = await _request('GET', '/stores/$storeId/udhaar/payments');
    return (data as List).cast<Map<String, dynamic>>();
  }

  Future<UdhaarMutation> createUdhaar(
    String storeId,
    String customerId,
    Map<String, dynamic> payload,
  ) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/udhaar',
      body: {'customer_id': customerId, ...payload},
      idempotent: true,
    );
    return UdhaarMutation.fromJson(data as Map<String, dynamic>);
  }

  Future<UdhaarMutation> recordUdhaarPayment(
    String storeId,
    String customerId,
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/udhaar/$customerId/payments',
      body: payload,
      idempotent: true,
      idempotencyKey: idempotencyKey,
    );
    return UdhaarMutation.fromJson(data as Map<String, dynamic>);
  }

  Future<Map<String, DateTime>> listUdhaarReminderStatus(String storeId) async {
    final data = await _request(
      'GET',
      '/stores/$storeId/udhaar/reminders/status',
    ) as Map<String, dynamic>;
    final result = <String, DateTime>{};
    for (final raw in (data['items'] as List? ?? const [])) {
      final row = raw as Map<String, dynamic>;
      final sentAt = DateTime.tryParse(row['sent_at'] as String? ?? '');
      final customerId = row['customer_id'] as String?;
      if (customerId != null && sentAt != null) result[customerId] = sentAt;
    }
    return result;
  }

  Future<Map<String, dynamic>> recordUdhaarReminder(
    String storeId,
    String customerId, {
    required String idempotencyKey,
  }) async {
    final data = await _request(
      'POST',
      '/stores/$storeId/udhaar/$customerId/reminder',
      idempotencyKey: idempotencyKey,
    );
    return (data as Map<String, dynamic>);
  }
}
