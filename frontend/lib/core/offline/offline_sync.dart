import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../api_session.dart';
import 'offline_storage.dart';
import '../../l10n/catalog.dart';

/// One action the app could not send because the server was unreachable.
class PendingAction {
  PendingAction({
    required this.id,
    required this.method,
    required this.url,
    required this.headers,
    required this.body,
    required this.createdAt,
    required this.label,
    this.attempts = 0,
    this.error,
  });

  final String id;
  final String method;
  final String url;
  final Map<String, String> headers;
  final String body; // base64 of the request body
  final DateTime createdAt;
  final String label;
  int attempts;
  String? error;

  Map<String, dynamic> toJson() => {
        'id': id,
        'method': method,
        'url': url,
        'headers': headers,
        'body': body,
        'createdAt': createdAt.toIso8601String(),
        'label': label,
        'attempts': attempts,
        'error': error,
      };

  factory PendingAction.fromJson(Map<String, dynamic> json) => PendingAction(
        id: json['id'] as String,
        method: json['method'] as String,
        url: json['url'] as String,
        headers: Map<String, String>.from(json['headers'] as Map),
        body: json['body'] as String? ?? '',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
        label: json['label'] as String? ?? 'Saved action',
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
        error: json['error'] as String?,
      );
}

class _Cached {
  _Cached(this.body, this.contentType, this.savedAt);
  final String body; // base64
  final String contentType;
  final DateTime savedAt;

  Map<String, dynamic> toJson() => {'b': body, 'c': contentType, 't': savedAt.toIso8601String()};
  factory _Cached.fromJson(Map<String, dynamic> j) =>
      _Cached(j['b'] as String, j['c'] as String? ?? 'application/json', DateTime.parse(j['t'] as String));
}

/// Keeps the app working without a connection and syncs when it returns.
///
/// * Saves (bills, stock changes, customers, payments, …) made while the
///   server is unreachable are queued on the device, in order.
/// * The last successful read of every screen is cached, so screens still
///   show data while offline.
/// * The queue is sent automatically as soon as the server is reachable
///   again (checked every few seconds and after any successful request), or
///   with "Sync now". Actions the server rejects are kept with the reason.
class OfflineSync extends ChangeNotifier {
  OfflineSync._();
  static final OfflineSync instance = OfflineSync._();

  /// A separate instance for tests (no timer, no stored data).
  @visibleForTesting
  OfflineSync.forTest(http.Client network) : _network = network;

  static const _queueKey = 'pharmacy_offline_queue_v1';
  static const _failedKey = 'pharmacy_offline_failed_v1';
  static const _cacheKey = 'pharmacy_offline_cache_v1';
  static const _syncedKey = 'pharmacy_offline_last_synced_v1';
  static const _maxCacheEntries = 150;
  static const _maxCachedBodyBytes = 300 * 1024;
  static const _maxAttempts = 3;

  /// Shows "saved offline" / "synced" messages from anywhere in the app.
  final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

  final OfflineStorage _storage = const OfflineStorage();
  http.Client? _network;
  Timer? _timer;
  bool _started = false;

  final List<PendingAction> _pending = [];
  final List<PendingAction> _failed = [];
  final Map<String, _Cached> _cache = {};

  bool _online = true;
  bool _syncing = false;
  DateTime? _lastSyncedAt;
  int _lastSyncedCount = 0;

  bool get isOnline => _online;
  bool get isSyncing => _syncing;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  int get lastSyncedCount => _lastSyncedCount;
  List<PendingAction> get pending => List.unmodifiable(_pending);
  List<PendingAction> get failed => List.unmodifiable(_failed);
  int get pendingCount => _pending.length;

  /// [network] must be a plain client created outside the app's zone, so
  /// syncing never loops back into the offline layer.
  Future<void> start(http.Client network) async {
    if (_started) return;
    _started = true;
    _network = network;
    await _load();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _tick());
    unawaited(_tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (_pending.isNotEmpty || !_online) await syncNow(quiet: true);
  }

  // ---------------------------------------------------------------- storage

  Future<void> _load() async {
    List<PendingAction> decodeList(String? raw) {
      if (raw == null || raw.isEmpty) return [];
      try {
        return (jsonDecode(raw) as List)
            .whereType<Map<String, dynamic>>()
            .map(PendingAction.fromJson)
            .toList();
      } catch (_) {
        return [];
      }
    }

    _pending
      ..clear()
      ..addAll(decodeList(await _storage.read(_queueKey)));
    _failed
      ..clear()
      ..addAll(decodeList(await _storage.read(_failedKey)));
    final rawCache = await _storage.read(_cacheKey);
    if (rawCache != null && rawCache.isNotEmpty) {
      try {
        (jsonDecode(rawCache) as Map<String, dynamic>).forEach((key, value) {
          _cache[key] = _Cached.fromJson(value as Map<String, dynamic>);
        });
      } catch (_) {}
    }
    _lastSyncedAt = DateTime.tryParse(await _storage.read(_syncedKey) ?? '');
    notifyListeners();
  }

  Future<void> _saveQueue() async {
    await _storage.write(_queueKey, jsonEncode(_pending.map((a) => a.toJson()).toList()));
    await _storage.write(_failedKey, jsonEncode(_failed.map((a) => a.toJson()).toList()));
  }

  Future<void> _saveCache() async {
    if (_cache.length > _maxCacheEntries) {
      final oldest = _cache.entries.toList()..sort((a, b) => a.value.savedAt.compareTo(b.value.savedAt));
      for (final entry in oldest.take(_cache.length - _maxCacheEntries)) {
        _cache.remove(entry.key);
      }
    }
    await _storage.write(_cacheKey, jsonEncode(_cache.map((k, v) => MapEntry(k, v.toJson()))));
  }

  // ------------------------------------------------------------ cached reads

  String _cacheKeyFor(Uri url) => '${ApiSession.user['_id'] ?? ApiSession.user['id'] ?? ''}@${ApiSession.openShopId ?? ''}|$url';

  void rememberRead(Uri url, List<int> body, String? contentType) {
    if (body.length > _maxCachedBodyBytes) return;
    _cache[_cacheKeyFor(url)] = _Cached(base64Encode(body), contentType ?? 'application/json', DateTime.now());
    unawaited(_saveCache());
  }

  ({List<int> body, String contentType, DateTime savedAt})? cachedRead(Uri url) {
    final hit = _cache[_cacheKeyFor(url)];
    if (hit != null) {
      return (body: base64Decode(hit.body), contentType: hit.contentType, savedAt: hit.savedAt);
    }
    // A search (e.g. ?search=dolo) that was never loaded online: answer it
    // from the saved full list of the same page, filtered on the device.
    if (!url.hasQuery) return null;
    final base = _cache[_cacheKeyFor(Uri.parse(url.toString().split('?').first))];
    if (base == null) return null;
    final term = (url.queryParameters['search'] ?? url.queryParameters['q'] ?? '').trim().toLowerCase();
    final bytes = base64Decode(base.body);
    if (term.isEmpty) return (body: bytes, contentType: base.contentType, savedAt: base.savedAt);
    try {
      final data = jsonDecode(utf8.decode(bytes));
      bool matches(dynamic item) =>
          item is Map && item.values.any((v) => v is String && v.toLowerCase().contains(term));
      Object? filtered;
      if (data is Map && data['items'] is List) {
        filtered = {...data, 'items': (data['items'] as List).where(matches).toList()};
      } else if (data is List) {
        filtered = data.where(matches).toList();
      }
      if (filtered == null) return null;
      return (body: utf8.encode(jsonEncode(filtered)), contentType: base.contentType, savedAt: base.savedAt);
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ connectivity

  void markOnline() {
    if (_online) return;
    _online = true;
    notifyListeners();
    if (_pending.isNotEmpty) unawaited(syncNow(quiet: true));
  }

  void markOffline() {
    if (!_online) return;
    _online = false;
    notifyListeners();
  }

  Future<bool> _serverReachable(Uri sample) async {
    final network = _network;
    if (network == null) return false;
    final health = sample.replace(path: '/health', query: null);
    try {
      final res = await network.get(health).timeout(const Duration(seconds: 4));
      return res.statusCode < 500;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------ queue

  PendingAction queue(http.Request request) {
    final headers = Map<String, String>.from(request.headers)
      ..putIfAbsent('Idempotency-Key', () => 'offline-${DateTime.now().microsecondsSinceEpoch}');
    final action = PendingAction(
      id: headers['Idempotency-Key']!,
      method: request.method.toUpperCase(),
      url: request.url.toString(),
      headers: headers,
      body: base64Encode(request.bodyBytes),
      createdAt: DateTime.now(),
      label: describe(request.method, request.url, request.bodyBytes),
    );
    _pending.add(action);
    unawaited(_saveQueue());
    notifyListeners();
    _toast("You're offline. ${action.label} is saved and will sync automatically.");
    return action;
  }

  /// Send everything that is waiting, oldest first.
  Future<void> syncNow({bool quiet = false}) async {
    final network = _network;
    if (_syncing || network == null) return;
    _syncing = true;
    notifyListeners();
    var sent = 0;
    try {
      final sample = _pending.isNotEmpty ? Uri.parse(_pending.first.url) : _anyApiOrigin();
      if (sample == null) return;
      if (!await _serverReachable(sample)) {
        _online = false;
        return;
      }
      _online = true;
      while (_pending.isNotEmpty) {
        final action = _pending.first;
        final outcome = await _send(network, action);
        if (outcome == _Outcome.sent) {
          _pending.removeAt(0);
          sent++;
        } else if (outcome == _Outcome.rejected) {
          _pending.removeAt(0);
          _failed.add(action);
        } else {
          // Server hiccup: try again on the next round, keep the order.
          if (action.attempts >= _maxAttempts) {
            _pending.removeAt(0);
            action.error ??= 'The server could not process this action.';
            _failed.add(action);
            continue;
          }
          break;
        }
        await _saveQueue();
      }
      if (sent > 0 || _pending.isEmpty) {
        _lastSyncedAt = DateTime.now();
        _lastSyncedCount = sent;
        await _storage.write(_syncedKey, _lastSyncedAt!.toIso8601String());
      }
    } finally {
      _syncing = false;
      await _saveQueue();
      notifyListeners();
    }
    if (sent > 0) {
      _toast('Back online. Synced $sent offline action${sent == 1 ? '' : 's'}.');
    } else if (!quiet && _pending.isEmpty && _failed.isEmpty) {
      _toast(tx('Everything is synced.'));
    }
  }

  Uri? _anyApiOrigin() {
    for (final key in _cache.keys) {
      final url = Uri.tryParse(key.substring(key.indexOf('|') + 1));
      if (url != null && url.hasAuthority) return url;
    }
    return Uri.tryParse('http://127.0.0.1:8000/health');
  }

  Future<_Outcome> _send(http.Client network, PendingAction action) async {
    action.attempts++;
    final request = http.Request(action.method, Uri.parse(action.url))
      ..headers.addAll(action.headers)
      ..bodyBytes = base64Decode(action.body);
    // Use the current sign-in, in case the saved token has expired.
    final auth = ApiSession.headers['Authorization'];
    if (auth != null && auth.isNotEmpty) request.headers['Authorization'] = auth;
    try {
      final response = await http.Response.fromStream(
        await network.send(request).timeout(const Duration(seconds: 20)),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) return _Outcome.sent;
      // The server already has this exact action (an earlier send got
      // through but its reply was lost): it is synced, not failed.
      if (response.statusCode == 409 && _isAlreadyDone(response)) return _Outcome.sent;
      if (response.statusCode >= 500) {
        action.error = 'Server error ${response.statusCode}';
        return _Outcome.retry;
      }
      action.error = _messageOf(response);
      return _Outcome.rejected;
    } catch (_) {
      action.error = 'Could not reach the server';
      return _Outcome.retry;
    }
  }

  static bool _isAlreadyDone(http.Response response) {
    final text = response.body.toLowerCase();
    return text.contains('already executed') ||
        text.contains('already posted') ||
        text.contains('already applied') ||
        text.contains('idempotency');
  }

  String _messageOf(http.Response response) {
    try {
      final data = jsonDecode(response.body);
      if (data is Map) {
        final message = data['message'] ?? (data['detail'] is Map ? data['detail']['message'] : data['detail']);
        if (message != null) return message.toString();
      }
    } catch (_) {}
    return 'Rejected by the server (${response.statusCode})';
  }

  Future<void> retryFailed(PendingAction action) async {
    _failed.remove(action);
    action
      ..attempts = 0
      ..error = null;
    _pending.add(action);
    await _saveQueue();
    notifyListeners();
    await syncNow();
  }

  Future<void> discard(PendingAction action) async {
    _failed.remove(action);
    _pending.remove(action);
    await _saveQueue();
    notifyListeners();
  }

  void _toast(String message) {
    try {
      messengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tx(message))));
    } catch (_) {
      // No app on screen (e.g. background sync in tests): nothing to show.
    }
  }

  /// Plain-language name for a queued action, shown on the Sync status page.
  static String describe(String method, Uri url, List<int> body) {
    final path = url.path;
    Map<String, dynamic> json = const {};
    try {
      final decoded = jsonDecode(utf8.decode(body));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {}
    final m = method.toUpperCase();
    if (path.endsWith('/api/bills') && m == 'POST') {
      final items = (json['items'] as List?)?.length ?? 0;
      final who = (json['customerName'] as String?)?.trim();
      return 'New bill · $items item${items == 1 ? '' : 's'}${who == null || who.isEmpty ? '' : ' · $who'}';
    }
    if (path.endsWith('/adjust')) {
      return 'Stock ${json['type'] == 'OUT' ? 'out' : 'in'} · ${json['quantity'] ?? ''}';
    }
    if (path.endsWith('/api/inventory/items') && m == 'POST') {
      return 'Add stock · ${json['medicineName'] ?? 'medicine'}';
    }
    if (path.contains('/inventory/items/')) return 'Stock line update';
    if (path.contains('/customers')) return m == 'POST' ? 'New customer' : 'Customer update';
    if (path.contains('/udhaar')) return 'Udhaar entry';
    if (path.contains('/refills')) return 'Refill update';
    if (path.contains('/special-orders')) return 'Special order update';
    if (path.contains('/suppliers')) return 'Supplier update';
    if (path.contains('/purchase-orders')) return 'Purchase order update';
    if (path.contains('/fefo-dispense')) {
      return 'Stock out (sale) · ${json['quantity'] ?? ''}'.trim();
    }
    if (path.contains('/inventory/movements')) return 'Stock movement';
    if (path.endsWith('/batches') && m == 'POST') return 'New batch';
    if (path.contains('/audits') || path.contains('/reconciliations')) return 'Stock count';
    if (path.contains('/thresholds')) return 'Reorder level';
    if (path.contains('/purchase-invoices')) return 'Supplier bill';
    if (path.contains('/sales-reports')) return 'Sales register';
    if (path.contains('/segregate-expired')) return 'Expired stock removed';
    if (path.contains('/return-to-supplier')) return 'Return to supplier';
    if (path.contains('/inventory/deduct')) return 'Stock out';
    if (path.contains('/inventory/receive')) return 'Stock in';
    // Fallback: readable words only, no ids (uuids, long codes).
    final segments = url.pathSegments
        .where((s) => s != 'api' && s != 'v1' && s != 'stores')
        .where((s) => !RegExp(r'\d').hasMatch(s) || s.length < 6)
        .map((s) => s.replaceAll('-', ' '))
        .toList();
    return '${m == 'DELETE' ? 'Delete' : 'Save'} · ${segments.take(2).join(' ')}';
  }
}

enum _Outcome { sent, rejected, retry }

/// Network layer used by every request the app makes (installed with
/// http.runWithClient in main). Passes requests straight through while online.
class OfflineAwareClient extends http.BaseClient {
  OfflineAwareClient(this._network, this._sync);

  final http.Client _network;
  final OfflineSync _sync;

  static bool _isApi(Uri url) => url.path.startsWith('/api/');

  static bool _canQueue(http.BaseRequest request) {
    if (request is! http.Request) return false; // file uploads need the file
    final path = request.url.path;
    return !path.startsWith('/api/auth/') && !path.contains('/sync/');
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!_isApi(request.url)) return _network.send(request);
    // Every screen's request carries the sign-in (and, for a Super Admin, the
    // shop they opened), whether or not that screen remembers to add it.
    for (final name in const ['Authorization', 'X-Acting-Store']) {
      final value = ApiSession.headers[name];
      if (value != null) request.headers.putIfAbsent(name, () => value);
    }
    final method = request.method.toUpperCase();
    final isRead = method == 'GET' || method == 'HEAD';
    final bodyBytes = request is http.Request ? request.bodyBytes : null;

    // While offline with actions waiting, new saves join the queue so they
    // stay in order behind the earlier ones.
    if (!isRead && !_sync.isOnline && _sync.pendingCount > 0 && _canQueue(request)) {
      return _queued(request as http.Request);
    }

    try {
      final response = await _network.send(request);
      _sync.markOnline();
      if (isRead && method == 'GET' && response.statusCode == 200) {
        final bytes = await response.stream.toBytes();
        _sync.rememberRead(request.url, bytes, response.headers['content-type']);
        return http.StreamedResponse(
          Stream.value(bytes),
          response.statusCode,
          contentLength: bytes.length,
          request: request,
          headers: response.headers,
          reasonPhrase: response.reasonPhrase,
        );
      }
      return response;
    } on Exception catch (error) {
      if (error is! http.ClientException && error is! TimeoutException) rethrow;
      _sync.markOffline();
      if (method == 'GET') {
        final cached = _sync.cachedRead(request.url);
        if (cached != null) {
          return http.StreamedResponse(
            Stream.value(cached.body),
            200,
            contentLength: cached.body.length,
            request: request,
            headers: {
              'content-type': cached.contentType,
              'x-offline-cache': cached.savedAt.toIso8601String(),
            },
          );
        }
        rethrow;
      }
      if (_canQueue(request)) {
        final copy = http.Request(request.method, request.url)
          ..headers.addAll(request.headers)
          ..bodyBytes = bodyBytes ?? const [];
        return _queued(copy);
      }
      rethrow;
    }
  }

  http.StreamedResponse _queued(http.Request request) {
    final action = _sync.queue(request);
    final body = utf8.encode(jsonEncode({
      'queued': true,
      'offline': true,
      'id': action.id,
      'message': '${action.label} saved offline. It will sync automatically.',
    }));
    return http.StreamedResponse(
      Stream.value(body),
      202,
      contentLength: body.length,
      request: request,
      headers: const {'content-type': 'application/json', 'x-offline-queued': '1'},
    );
  }
}
