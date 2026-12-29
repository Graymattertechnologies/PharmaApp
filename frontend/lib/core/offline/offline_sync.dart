import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../api_session.dart';
import 'offline_storage.dart';
import '../../l10n/catalog.dart';
import 'package:pharmacy_app/core/search_match.dart';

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
    this.userKey = '',
    this.attempts = 0,
    this.error,
  });

  final String id;
  final String method;
  String url;
  final Map<String, String> headers;
  String body; // base64 of the request body
  final DateTime createdAt;
  final String label;

  /// Who made it, in which shop ("user@shop"). It is only ever sent with
  /// that person's sign-in, never with whoever signs in next on the device.
  final String userKey;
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
        'userKey': userKey,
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
        userKey: json['userKey'] as String? ?? '',
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
        error: json['error'] as String?,
      );

  /// The JSON the screen sent, when it was JSON.
  Map<String, dynamic> get json {
    try {
      final decoded = jsonDecode(utf8.decode(base64Decode(body)));
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }
}

class _Cached {
  _Cached(this.body, this.contentType, this.savedAt);
  final List<int> body;
  final String contentType;
  final DateTime savedAt;

  String encode() => jsonEncode({'b': base64Encode(body), 'c': contentType, 't': savedAt.toIso8601String()});
  static _Cached? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return _Cached(base64Decode(j['b'] as String), j['c'] as String? ?? 'application/json',
          DateTime.parse(j['t'] as String));
    } catch (_) {
      return null;
    }
  }
}

/// Keeps the app working without a connection and syncs when it returns.
///
/// * Saves (bills, stock changes, customers, payments, …) made while the
///   server is unreachable are queued on the device, in order, and show on
///   the screens straight away (stock goes down after an offline bill, a new
///   customer or supplier appears in its list).
/// * The last successful read of every screen is kept on the device
///   (IndexedDB in the browser, files on phones), so screens show data while
///   offline. While online the shop's main lists are also downloaded in the
///   background ("Download for offline"), so screens never opened before
///   work offline too.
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
  static const _oldCacheKey = 'pharmacy_offline_cache_v1';
  static const _indexKey = 'pharmacy_offline_index_v2';
  static const _pagePrefix = 'pharmacy_offline_page_v2|';
  static const _syncedKey = 'pharmacy_offline_last_synced_v1';
  static const _downloadedKey = 'pharmacy_offline_downloaded_v1';

  /// Saved pages: plenty for every screen of a shop (Stock & batches alone
  /// reads two pages per medicine).
  static const _maxCacheEntries = 5000;
  static const _maxCachedBodyBytes = 8 * 1024 * 1024;
  static const _maxTotalBytes = 200 * 1024 * 1024;
  static const _maxMemoryBytes = 24 * 1024 * 1024;
  static const _maxAttempts = 3;

  /// How often the shop's lists are downloaded again while online.
  static const downloadEvery = Duration(minutes: 15);

  /// Shows "saved offline" / "synced" messages from anywhere in the app.
  final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

  final OfflineStorage _storage = const OfflineStorage();
  http.Client? _network;
  Timer? _timer;
  Timer? _indexTimer;
  bool _started = false;
  bool _persist = false;

  final List<PendingAction> _pending = [];
  final List<PendingAction> _failed = [];

  /// Every saved page: key → (saved at, size). Bodies live in storage; the
  /// most recent ones are also kept in [_memory].
  final Map<String, ({DateTime savedAt, int size})> _index = {};
  final Map<String, _Cached> _memory = {};
  int _memoryBytes = 0;

  bool _online = true;
  bool _syncing = false;
  bool _downloading = false;
  DateTime? _lastSyncedAt;
  int _lastSyncedCount = 0;
  final Map<String, DateTime> _downloadedAt = {};

  /// Called during "Download for offline": addresses to keep fresh on the
  /// device for the signed-in shop (set up in main).
  List<Uri> Function()? downloadAddresses;

  /// Screens whose offline pages are worked out on the device (e.g. a stock
  /// count: any page, filter or search, with counts entered offline). Each
  /// returns the page, or null to fall back to the saved copy.
  final List<Future<List<int>?> Function(Uri url)> offlineAnswers = [];

  /// Told about every page loaded fresh from the server (online).
  final List<void Function(Uri url)> afterFreshRead = [];

  /// Called during "Download for offline": extra loaders (e.g. Stock &
  /// batches) whose requests are saved as they go through the app.
  final List<Future<void> Function()> downloadSteps = [];

  bool get isOnline => _online;
  bool get isSyncing => _syncing;
  bool get isDownloading => _downloading;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  int get lastSyncedCount => _lastSyncedCount;

  /// Pending and failed actions of the person and shop in use.
  List<PendingAction> get pending => List.unmodifiable(_pending.where(_mine));
  List<PendingAction> get failed => List.unmodifiable(_failed.where(_mine));
  int get pendingCount => _pending.where(_mine).length;

  /// When the shop in use was last downloaded for offline use.
  DateTime? get offlineDataAt => _downloadedAt[_userKey];

  // ------------------------------------------------------------- identity

  static String get _userKey =>
      '${ApiSession.user['_id'] ?? ApiSession.user['id'] ?? ''}@${ApiSession.openShopId ?? ApiSession.user['ownerStoreId'] ?? ''}';

  static bool _mine(PendingAction a) => a.userKey.isEmpty || a.userKey == _userKey;

  /// [network] must be a plain client created outside the app's zone, so
  /// syncing never loops back into the offline layer.
  Future<void> start(http.Client network) async {
    if (_started) return;
    _started = true;
    _persist = true;
    _network = network;
    await _load();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _tick());
    unawaited(_tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _indexTimer?.cancel();
    _batchProductTimer?.cancel();
    super.dispose();
  }

  DateTime? _nextOfflineCheck;
  int _offlineChecks = 0;

  Future<void> _tick() async {
    if (!_online) {
      final now = DateTime.now();
      if (_nextOfflineCheck != null && now.isBefore(_nextOfflineCheck!)) return;
      _offlineChecks++;
      final wait = (8 * (1 << (_offlineChecks.clamp(1, 4) - 1))).clamp(8, 60);
      _nextOfflineCheck = now.add(Duration(seconds: wait));
    }
    if (pendingCount > 0 || !_online) await syncNow(quiet: true);
    if (_online && pendingCount == 0 && _dueForDownload()) await downloadForOffline();
  }

  bool _dueForDownload() {
    if (!ApiSession.isSignedIn || _downloading) return false;
    final last = offlineDataAt;
    return last == null || DateTime.now().difference(last) > downloadEvery;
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
    try {
      final raw = await _storage.read(_indexKey);
      if (raw != null && raw.isNotEmpty) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((key, value) {
          final v = value as List;
          _index[key] = (
            savedAt: DateTime.fromMillisecondsSinceEpoch((v[0] as num).toInt()),
            size: (v[1] as num).toInt(),
          );
        });
      }
    } catch (_) {}
    await _importOldCache();
    try {
      final raw = await _storage.read(_downloadedKey);
      if (raw != null && raw.isNotEmpty) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) {
          final at = DateTime.tryParse(v.toString());
          if (at != null) _downloadedAt[k] = at;
        });
      }
    } catch (_) {}
    try {
      final raw = await _storage.read(_batchProductKey);
      if (raw != null && raw.isNotEmpty) {
        _batchProduct.addAll(Map<String, String>.from(jsonDecode(raw) as Map));
      }
    } catch (_) {}
    _lastSyncedAt = DateTime.tryParse(await _storage.read(_syncedKey) ?? '');
    notifyListeners();
  }

  /// Pages saved by the previous version (one blob in localStorage).
  Future<void> _importOldCache() async {
    final raw = await _storage.read(_oldCacheKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final old = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in old.entries) {
        final v = entry.value as Map<String, dynamic>;
        final cached = _Cached(base64Decode(v['b'] as String), v['c'] as String? ?? 'application/json',
            DateTime.parse(v['t'] as String));
        if (_index.containsKey(entry.key)) continue;
        await _storage.write('$_pagePrefix${entry.key}', cached.encode());
        _index[entry.key] = (savedAt: cached.savedAt, size: cached.body.length);
      }
      _scheduleIndexSave();
    } catch (_) {}
    await _storage.delete(_oldCacheKey);
  }

  Future<void> _saveQueue() async {
    if (!_persist) return;
    await _storage.write(_queueKey, jsonEncode(_pending.map((a) => a.toJson()).toList()));
    await _storage.write(_failedKey, jsonEncode(_failed.map((a) => a.toJson()).toList()));
  }

  void _scheduleIndexSave() {
    if (!_persist) return;
    _indexTimer?.cancel();
    _indexTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_storage.write(
        _indexKey,
        jsonEncode(_index.map((k, v) => MapEntry(k, [v.savedAt.millisecondsSinceEpoch, v.size]))),
      ));
    });
  }

  void _keepInMemory(String key, _Cached cached) {
    final old = _memory.remove(key);
    if (old != null) _memoryBytes -= old.body.length;
    _memory[key] = cached; // newest last
    _memoryBytes += cached.body.length;
    while (_memoryBytes > _maxMemoryBytes && _memory.length > 1) {
      final oldest = _memory.keys.first;
      _memoryBytes -= _memory.remove(oldest)!.body.length;
    }
  }

  void _evictIfNeeded() {
    var total = _index.values.fold<int>(0, (sum, v) => sum + v.size);
    if (_index.length <= _maxCacheEntries && total <= _maxTotalBytes) return;
    final oldest = _index.entries.toList()..sort((a, b) => a.value.savedAt.compareTo(b.value.savedAt));
    for (final entry in oldest) {
      if (_index.length <= _maxCacheEntries && total <= _maxTotalBytes) break;
      _index.remove(entry.key);
      total -= entry.value.size;
      final mem = _memory.remove(entry.key);
      if (mem != null) _memoryBytes -= mem.body.length;
      if (_persist) unawaited(_storage.delete('$_pagePrefix${entry.key}'));
    }
  }

  // ------------------------------------------------------------ cached reads

  static String _cacheKeyFor(Uri url) => '$_userKey|$url';

  void rememberRead(Uri url, List<int> body, String? contentType) {
    if (body.length > _maxCachedBodyBytes) return;
    final key = _cacheKeyFor(url);
    final cached = _Cached(body, contentType ?? 'application/json', DateTime.now());
    _keepInMemory(key, cached);
    _learnBatches(url, body);
    _index[key] = (savedAt: cached.savedAt, size: body.length);
    _evictIfNeeded();
    if (_persist) unawaited(_storage.write('$_pagePrefix$key', cached.encode()));
    _scheduleIndexSave();
  }

  Future<_Cached?> _readPage(String key) async {
    final hit = _memory[key];
    if (hit != null) return hit;
    if (!_index.containsKey(key) || !_persist) return null;
    final stored = _Cached.decode(await _storage.read('$_pagePrefix$key'));
    if (stored != null) _keepInMemory(key, stored);
    return stored;
  }

  /// The saved copy of [url] for the person and shop in use, with offline
  /// actions still waiting applied to it.
  Future<({List<int> body, String contentType, DateTime savedAt})?> cachedRead(Uri url) async {
    for (final answer in List.of(offlineAnswers)) {
      try {
        final body = await answer(url);
        if (body != null) return (body: body, contentType: 'application/json', savedAt: offlineDataAt ?? DateTime.now());
      } catch (_) {}
    }
    final hit = await _readPage(_cacheKeyFor(url));
    if (hit != null) {
      return (body: applyPending(url, hit.body), contentType: hit.contentType, savedAt: hit.savedAt);
    }
    // A search (e.g. ?search=dolo) that was never loaded online: answer it
    // from the saved full list of the same page, filtered on the device.
    if (!url.hasQuery) return null;
    final base = await _readPage(_cacheKeyFor(Uri.parse(url.toString().split('?').first)));
    if (base == null) return null;
    final term = (url.queryParameters['search'] ?? url.queryParameters['q'] ?? '').trim();
    final bytes = applyPending(url.replace(query: ''), base.body);
    if (term.isEmpty) return (body: bytes, contentType: base.contentType, savedAt: base.savedAt);
    try {
      final data = jsonDecode(utf8.decode(bytes));
      bool matches(dynamic item) =>
          item is Map && matchesSearch(term, item.values.whereType<String>());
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

  /// The saved copy of [url] (as the server sent it), for the person and shop
  /// in use.
  Future<List<int>?> savedPage(Uri url) async => (await _readPage(_cacheKeyFor(url)))?.body;

  /// Loads [url] from the server in the background and keeps it for offline use.
  Future<bool> fetchAndSave(Uri url) async {
    final network = _network;
    if (network == null || !ApiSession.isSignedIn) return false;
    try {
      final response = await network.get(url, headers: ApiSession.headers).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return false;
      rememberRead(url, response.bodyBytes, response.headers['content-type']);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------ offline changes on screen

  /// Lists that show offline saves before they reach the server: the stock
  /// list (Home, New Bill, Stock), Stock & batches (medicine totals and each
  /// medicine's batches), bills, suppliers, customers and purchase orders.
  static final RegExp _stockList = RegExp(r'/api/inventory/items$');
  static final RegExp _stockLine = RegExp(r'/api/inventory/items/([^/]+)(/adjust)?$');
  static final RegExp _appendable = RegExp(r'/stores/[^/]+/(suppliers|customers|purchase-orders)$');
  static final RegExp _batchList = RegExp(r'/stores/[^/]+/products/([^/]+)/batches$');
  static final RegExp _summaryList = RegExp(r'/stores/[^/]+/inventory$');
  static final RegExp _billList = RegExp(r'/api/bills$');

  /// Which medicine each batch belongs to (learned from lists the server
  /// sent), so an offline bill on a batch also changes that medicine's total.
  final Map<String, String> _batchProduct = {};
  static const _batchProductKey = 'pharmacy_offline_batch_products_v1';
  Timer? _batchProductTimer;

  void _learnBatches(Uri url, List<int> body) {
    final batches = _batchList.firstMatch(url.path);
    final isStock = _stockList.hasMatch(url.path);
    if (batches == null && !isStock) return;
    try {
      final data = jsonDecode(utf8.decode(body));
      final list = data is Map ? data['items'] : data;
      if (list is! List) return;
      var learned = false;
      for (final item in list) {
        if (item is! Map) continue;
        final id = (item['id'] ?? item['_id'])?.toString();
        final product = batches != null
            ? Uri.decodeComponent(batches.group(1)!)
            : (item['productId'] ?? item['product_id'])?.toString();
        if (id == null || product == null || product.isEmpty) continue;
        if (_batchProduct[id] != product) {
          _batchProduct[id] = product;
          learned = true;
        }
      }
      if (learned && _persist) {
        _batchProductTimer?.cancel();
        _batchProductTimer = Timer(const Duration(seconds: 3), () {
          unawaited(_storage.write(_batchProductKey, jsonEncode(_batchProduct)));
        });
      }
    } catch (_) {}
  }

  /// Stock changes made offline and not yet synced, oldest first.
  List<_StockChange> _stockChanges(List<PendingAction> mine) {
    final changes = <_StockChange>[];
    for (final action in mine) {
      if (action.method != 'POST') continue;
      final path = Uri.parse(action.url).path;
      final json = action.json;
      num n(dynamic v) => v is num ? v : num.tryParse('$v') ?? 0;
      if (path.endsWith('/api/bills')) {
        for (final l in (json['items'] as List? ?? const [])) {
          if (l is Map && l['inventoryItemId'] != null) {
            changes.add(_StockChange(batchId: l['inventoryItemId'].toString(), delta: -n(l['quantity'])));
          }
        }
        continue;
      }
      final adjust = _stockLine.firstMatch(path);
      if (adjust != null && adjust.group(2) != null) {
        final q = n(json['quantity']);
        changes.add(_StockChange(batchId: Uri.decodeComponent(adjust.group(1)!), delta: json['type'] == 'OUT' ? -q : q));
        continue;
      }
      if (path.endsWith('/inventory/movements')) {
        changes.add(_StockChange(
          batchId: json['batch_id']?.toString(),
          batchNumber: json['batch_number']?.toString().toUpperCase(),
          productId: json['product_id']?.toString(),
          delta: n(json['quantity']),
        ));
        continue;
      }
      if (path.endsWith('/inventory/fefo-dispense')) {
        // Only when the quantity is already in the medicine's base unit.
        final factor = json['custom_factor'] ?? (json['unit'] == null ? 1 : null);
        if (factor == null) continue;
        changes.add(_StockChange(
          productId: json['product_id']?.toString(),
          delta: -(n(json['quantity']) * n(factor)),
          fefo: true,
        ));
        continue;
      }
      final segregate = RegExp(r'/batches/([^/]+)/segregate-expired$').firstMatch(path);
      if (segregate != null) {
        changes.add(_StockChange(batchId: Uri.decodeComponent(segregate.group(1)!), emptyBatch: true));
        continue;
      }
      final back = RegExp(r'/batches/([^/]+)/return-to-supplier$').firstMatch(path);
      if (back != null) {
        changes.add(_StockChange(batchId: Uri.decodeComponent(back.group(1)!), delta: -n(json['quantity'])));
        continue;
      }
      if (RegExp(r'/stores/[^/]+/batches$').hasMatch(path)) {
        changes.add(_StockChange(
          productId: json['product_id']?.toString(),
          delta: n(json['initial_quantity']),
          newBatch: {
            ...json,
            'id': action.id,
            'current_quantity': n(json['initial_quantity']),
            'is_expired': false,
            'created_at': action.createdAt.toUtc().toIso8601String(),
            'updated_at': action.createdAt.toUtc().toIso8601String(),
            'pendingSync': true,
          },
        ));
      }
    }
    return changes;
  }

  /// [body] (a list the server sent earlier) with this person's waiting
  /// actions applied, so the screen matches what they did offline.
  List<int> applyPending(Uri url, List<int> body) {
    final mine = _pending.where(_mine).toList();
    if (mine.isEmpty) return body;
    final path = url.path;
    final isStock = _stockList.hasMatch(path);
    final batchOf = _batchList.firstMatch(path);
    final isSummary = _summaryList.hasMatch(path);
    final isBills = _billList.hasMatch(path);
    final isAppendable = _appendable.hasMatch(path);
    if (!isStock && batchOf == null && !isSummary && !isBills && !isAppendable) return body;
    dynamic data;
    try {
      data = jsonDecode(utf8.decode(body));
    } catch (_) {
      return body;
    }
    final List items;
    if (data is Map && data['items'] is List) {
      items = List.of(data['items'] as List);
    } else if (data is List) {
      items = List.of(data);
    } else {
      return body;
    }
    var changed = false;
    var added = 0;

    Map<String, dynamic>? find(bool Function(Map item) test) {
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item is Map && test(item)) {
          final copy = Map<String, dynamic>.from(item);
          items[i] = copy;
          return copy;
        }
      }
      return null;
    }

    Map<String, dynamic>? byId(String id) =>
        find((i) => i['_id']?.toString() == id || i['id']?.toString() == id);

    void change(Map<String, dynamic>? item, String field, num delta, {bool empty = false}) {
      if (item == null) return;
      final now = (item[field] as num?) ?? 0;
      final next = empty ? 0 : now + delta;
      item[field] = next < 0 ? 0 : next;
      item['pendingSync'] = true;
      changed = true;
    }

    if (isStock || batchOf != null || isSummary) {
      final changes = _stockChanges(mine);
      final product = batchOf == null ? null : Uri.decodeComponent(batchOf.group(1)!);
      for (final c in changes) {
        if (isStock) {
          if (c.batchId != null) change(byId(c.batchId!), 'quantity', c.delta, empty: c.emptyBatch);
        } else if (product != null) {
          final belongs = c.productId == product || (c.batchId != null && _batchProduct[c.batchId] == product);
          if (!belongs && c.batchId == null) continue;
          if (c.newBatch != null) {
            if (c.productId == product) {
              items.add(c.newBatch);
              changed = true;
            }
          } else if (c.batchId != null) {
            change(byId(c.batchId!), 'current_quantity', c.delta, empty: c.emptyBatch);
          } else if (c.batchNumber != null) {
            change(find((i) => i['batch_number']?.toString().toUpperCase() == c.batchNumber), 'current_quantity', c.delta);
          } else if (c.fefo) {
            // First expiry, first out: the same order the server uses.
            final open = items
                .whereType<Map>()
                .where((b) => b['is_expired'] != true && ((b['current_quantity'] as num?) ?? 0) > 0)
                .toList()
              ..sort((a, b) => '${a['expiry_date']}'.compareTo('${b['expiry_date']}'));
            var left = -c.delta;
            for (final batch in open) {
              if (left <= 0) break;
              final have = (batch['current_quantity'] as num?) ?? 0;
              final take = have < left ? have : left;
              change(byId('${batch['id']}'), 'current_quantity', -take);
              left -= take;
            }
          }
        } else if (isSummary && !c.emptyBatch) {
          final productId = c.productId ?? (c.batchId == null ? null : _batchProduct[c.batchId]);
          if (productId == null) continue;
          change(find((i) => i['product_id']?.toString() == productId), 'total_quantity', c.delta);
        }
      }
      // New stock lines and bulk adds made offline (Home / New Bill / Stock).
      if (isStock) {
        for (final action in mine) {
          final actionPath = Uri.parse(action.url).path;
          final json = action.json;
          if (action.method == 'POST' && actionPath.endsWith('/api/inventory/items/bulk')) {
            var n = 0;
            for (final l in (json['items'] as List? ?? const [])) {
              if (l is Map) {
                final id = '${action.id}-${n++}';
                items.add({...l, '_id': id, 'id': id, 'pendingSync': true});
                changed = true;
              }
            }
          } else if (action.method == 'POST' && _stockList.hasMatch(actionPath)) {
            items.add({...json, '_id': action.id, 'id': action.id, 'pendingSync': true});
            changed = true;
          } else {
            final m = _stockLine.firstMatch(actionPath);
            if (m == null || m.group(2) != null || m.group(1) == 'bulk') continue;
            final id = Uri.decodeComponent(m.group(1)!);
            if (action.method == 'DELETE') {
              items.removeWhere((i) => i is Map && (i['_id']?.toString() == id || i['id']?.toString() == id));
              changed = true;
            } else if (action.method == 'PUT' || action.method == 'PATCH') {
              final item = byId(id);
              if (item != null) {
                item
                  ..addAll(json)
                  ..['pendingSync'] = true;
                changed = true;
              }
            }
          }
        }
      }
    } else if (isBills) {
      // Bills made offline, newest first, at the top of the first page.
      final query = url.queryParameters;
      final firstPage = (int.tryParse(query['offset'] ?? '0') ?? 0) == 0;
      final today = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final todayKey = '${today.year}-${two(today.month)}-${two(today.day)}';
      final search = (query['search'] ?? '').trim().toLowerCase();
      final rows = <Map<String, dynamic>>[];
      for (final action in mine) {
        if (action.method != 'POST' || !_billList.hasMatch(Uri.parse(action.url).path)) continue;
        final row = pendingBillRow(action);
        final made = action.createdAt;
        if (query['date'] != null && query['date'] != todayKey) continue;
        if (query['date'] != null && '${made.year}-${two(made.month)}-${two(made.day)}' != todayKey) continue;
        if (query['status'] != null && query['status'] != row['paymentStatus']) continue;
        if (search.isNotEmpty &&
            !'${row['customerName']} ${row['customerPhone'] ?? ''}'.toLowerCase().contains(search)) {
          continue;
        }
        rows.add(row);
      }
      if (firstPage && rows.isNotEmpty) {
        items.insertAll(0, rows.reversed);
        added = rows.length;
        changed = true;
      }
    } else {
      for (final action in mine) {
        if (action.method == 'POST' && Uri.parse(action.url).path == path) {
          items.add({...action.json, '_id': action.id, 'id': action.id, 'pendingSync': true});
          changed = true;
        }
      }
    }
    if (!changed) return body;
    final out = data is Map
        ? {
            ...data,
            'items': items,
            if (added > 0 && data['total'] is num) 'total': (data['total'] as num) + added,
          }
        : items;
    return utf8.encode(jsonEncode(out));
  }

  /// A bill made offline, shaped like a row of the Bills list.
  static Map<String, dynamic> pendingBillRow(PendingAction action) {
    final json = action.json;
    final lines = (json['items'] as List? ?? const []).whereType<Map>().toList();
    num n(dynamic v) => v is num ? v : num.tryParse('$v') ?? 0;
    final subtotal = lines.fold<num>(0, (sum, l) => sum + n(l['quantity']) * n(l['unitPrice']));
    final afterDiscount = subtotal - n(json['discount']);
    final total = afterDiscount + afterDiscount * n(json['taxPercent']) / 100;
    final status = (json['paymentStatus'] ?? 'PAID').toString();
    final paid = status == 'PAID' ? total : n(json['paidAmount']);
    final name = (json['customerName'] as String?)?.trim();
    return {
      'id': action.id,
      '_id': action.id,
      'invoiceNumber': null,
      'customerName': name == null || name.isEmpty ? null : name,
      'customerPhone': json['customerPhone'],
      'items': [for (final l in lines) Map<String, dynamic>.from(l)],
      'total': double.parse(total.toStringAsFixed(2)),
      'dueAmount': double.parse((total - paid < 0 ? 0 : total - paid).toStringAsFixed(2)),
      'paymentStatus': status,
      'createdAt': action.createdAt.toUtc().toIso8601String(),
      'pendingSync': true,
    };
  }

  // ------------------------------------------------------------ connectivity

  void markOnline() {
    _offlineChecks = 0;
    _nextOfflineCheck = null;
    if (_online) return;
    _online = true;
    notifyListeners();
    if (pendingCount > 0) unawaited(syncNow(quiet: true));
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

  // ------------------------------------------------------- download for offline

  /// Downloads the shop's main lists (and refreshes every page already saved)
  /// so they are on the device for offline use.
  Future<void> downloadForOffline({bool quiet = true}) async {
    final network = _network;
    if (network == null || _downloading || !ApiSession.isSignedIn) return;
    final who = _userKey;
    _downloading = true;
    notifyListeners();
    var ok = 0;
    var failed = 0;
    try {
      final addresses = <String>{};
      for (final url in downloadAddresses?.call() ?? const <Uri>[]) {
        addresses.add(url.toString());
      }
      // Pages this person already opened in this shop, newest first. Searches
      // are answered from the full lists, so they are not downloaded.
      final opened = _index.entries.where((e) => e.key.startsWith('$who|')).toList()
        ..sort((a, b) => b.value.savedAt.compareTo(a.value.savedAt));
      for (final entry in opened.take(600)) {
        final url = entry.key.substring(who.length + 1);
        final uri = Uri.tryParse(url);
        if (uri == null || uri.queryParameters.containsKey('search') || uri.queryParameters.containsKey('q')) continue;
        addresses.add(url);
      }
      final queue = addresses.toList();
      Future<void> worker() async {
        while (queue.isNotEmpty) {
          if (_userKey != who || !ApiSession.isSignedIn) return;
          final uri = Uri.parse(queue.removeLast());
          try {
            final response = await network
                .get(uri, headers: ApiSession.headers)
                .timeout(const Duration(seconds: 20));
            if (response.statusCode == 200 && _userKey == who) {
              rememberRead(uri, response.bodyBytes, response.headers['content-type']);
              ok++;
            } else {
              failed++;
            }
          } on Exception {
            failed++;
            if (failed > 5 && ok == 0) {
              queue.clear(); // server not reachable: try again later
            }
          }
        }
      }

      await Future.wait([for (var i = 0; i < 6; i++) worker()]);
      for (final step in List.of(downloadSteps)) {
        if (_userKey != who) break;
        try {
          await step().timeout(const Duration(minutes: 3));
        } catch (_) {}
      }
      if (ok > 0 && _userKey == who) {
        _downloadedAt[who] = DateTime.now();
        if (_persist) {
          await _storage.write(_downloadedKey, jsonEncode(_downloadedAt.map((k, v) => MapEntry(k, v.toIso8601String()))));
        }
      }
    } finally {
      _downloading = false;
      notifyListeners();
    }
    if (!quiet) {
      _toast(ok > 0 ? tx('Shop data saved on this device for offline use.') : tx('Could not download. Check your connection.'));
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
      userKey: _userKey,
    );
    _pending.add(action);
    unawaited(_saveQueue());
    notifyListeners();
    _toast(tx("You're offline. ${tx(action.label)} is saved and will sync automatically."));
    return action;
  }

  /// Send everything that is waiting, oldest first.
  Future<void> syncNow({bool quiet = false}) async {
    final network = _network;
    if (_syncing || network == null) return;
    _syncing = true;
    notifyListeners();
    var sent = 0;
    var needsSignIn = false;
    try {
      final mine = _pending.where(_mine).toList();
      final sample = mine.isNotEmpty ? Uri.parse(mine.first.url) : _anyApiOrigin();
      if (sample == null) return;
      if (!await _serverReachable(sample)) {
        _online = false;
        return;
      }
      _online = true;
      while (true) {
        final index = _pending.indexWhere(_mine);
        if (index < 0) break;
        final action = _pending[index];
        var outcome = await _send(network, action);
        if (outcome == _Outcome.signIn && await ApiSession.refresh()) {
          action.attempts--;
          outcome = await _send(network, action);
        }
        if (outcome == _Outcome.sent) {
          _pending.removeAt(index);
          sent++;
        } else if (outcome == _Outcome.rejected) {
          _pending.removeAt(index);
          _failed.add(action);
        } else if (outcome == _Outcome.signIn) {
          // Keep it waiting: it is sent once this person signs in again.
          action.attempts = 0;
          action.error = 'Sign in again to sync';
          needsSignIn = true;
          break;
        } else {
          // Server hiccup: try again on the next round, keep the order.
          if (action.attempts >= _maxAttempts) {
            _pending.removeAt(index);
            action.error ??= 'The server could not process this action.';
            _failed.add(action);
            continue;
          }
          break;
        }
        await _saveQueue();
      }
      if (sent > 0 || pendingCount == 0) {
        _lastSyncedAt = DateTime.now();
        _lastSyncedCount = sent;
        if (_persist) await _storage.write(_syncedKey, _lastSyncedAt!.toIso8601String());
      }
    } finally {
      _syncing = false;
      await _saveQueue();
      notifyListeners();
    }
    if (sent > 0) {
      _toast(tx('Back online. Synced $sent offline action${sent == 1 ? '' : 's'}.'));
      // Lists on the device now lag the server: refresh them.
      _downloadedAt.remove(_userKey);
    } else if (needsSignIn && !quiet) {
      _toast(tx('Sign in again to sync'));
    } else if (!quiet && pendingCount == 0 && failed.isEmpty) {
      _toast(tx('Everything is synced.'));
    }
  }

  Uri? _anyApiOrigin() {
    for (final key in _index.keys) {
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
      if (response.statusCode >= 200 && response.statusCode < 300) {
        _useServerIds(action, response);
        return _Outcome.sent;
      }
      // The server already has this exact action (an earlier send got
      // through but its reply was lost): it is synced, not failed.
      if (response.statusCode == 409 && _isAlreadyDone(response)) return _Outcome.sent;
      if (response.statusCode == 401) {
        action.error = 'Sign in again to sync';
        return _Outcome.signIn;
      }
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

  /// Something created offline (a supplier, an order, a stock line) got a
  /// temporary id on the device. Later offline actions that used that id
  /// (e.g. "send this order") now use the id the server gave it.
  void _useServerIds(PendingAction action, http.Response response) {
    if (action.method != 'POST') return;
    final temp = action.id;
    if (!_pending.any((a) => a != action && (a.url.contains(temp) || utf8.decode(base64Decode(a.body), allowMalformed: true).contains(temp)))) {
      return;
    }
    String? real;
    try {
      final data = jsonDecode(response.body);
      String? idOf(dynamic m) => m is Map ? (m['_id'] ?? m['id'])?.toString() : null;
      real = idOf(data);
      if (real == null && data is Map) {
        for (final value in data.values) {
          real = idOf(value);
          if (real != null) break;
        }
      }
    } catch (_) {}
    if (real == null || real.isEmpty) return;
    for (final other in _pending) {
      if (identical(other, action)) continue;
      other.url = other.url.replaceAll(temp, real);
      final text = utf8.decode(base64Decode(other.body), allowMalformed: true);
      if (text.contains(temp)) other.body = base64Encode(utf8.encode(text.replaceAll(temp, real)));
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
        ..showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      // No app on screen (e.g. background sync in tests): nothing to show.
    }
  }

  /// True when [response] is the app's own reply for a save that was kept on
  /// the device to send later (no connection).
  static bool wasQueued(http.Response response) => response.headers['x-offline-queued'] == '1';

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
    if (path.contains('/prescriptions')) return 'Prescription photo';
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

enum _Outcome { sent, rejected, retry, signIn }

/// One offline change to stock: on a batch / stock line, on a batch number,
/// first-expiry-first-out on a medicine, or a new batch.
class _StockChange {
  _StockChange({
    this.batchId,
    this.batchNumber,
    this.productId,
    this.delta = 0,
    this.fefo = false,
    this.emptyBatch = false,
    this.newBatch,
  });

  final String? batchId;
  final String? batchNumber;
  final String? productId;
  final num delta;
  final bool fefo;
  final bool emptyBatch;
  final Map<String, dynamic>? newBatch;
}

/// Network layer used by every request the app makes (installed with
/// http.runWithClient in main). Passes requests straight through while online.
class OfflineAwareClient extends http.BaseClient {
  OfflineAwareClient(this._network, this._sync);

  final http.Client _network;
  final OfflineSync _sync;

  static bool _isApi(Uri url) => url.path.startsWith('/api/');

  /// Saves that only make sense with a live connection are never queued:
  /// signing in, syncing, sending emails, reading photos, and confirming the
  /// day's figures (they must be the server's current ones).
  static bool _canQueue(http.BaseRequest request) => request is http.Request && _canQueuePath(request.url.path);

  /// Photo uploads kept for later must stay small enough to hold on the device.
  static const _maxQueuedUpload = 12 * 1024 * 1024;

  static bool _canQueuePath(String path) {
    return !path.startsWith('/api/auth/') &&
        !path.contains('/sync/') &&
        !path.contains('/confirm-summary') &&
        !path.startsWith('/api/emails') &&
        !path.contains('/ocr') &&
        !path.contains('scan') &&
        // Asking the server for an answer (FEFO preview, payment split, checks)
        // saves nothing: offline the screen uses its own fallback instead.
        !path.contains('preview') &&
        !path.contains('suggest') &&
        !path.endsWith('/verify') &&
        !path.endsWith('/check') &&
        !path.endsWith('/test');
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
    // A photo upload that can wait (e.g. a prescription photo): turn it into
    // plain bytes first, so it can be kept and sent later if offline. Uploads
    // the server must read straight away (bill scans, imports) are left as is.
    if (request is http.MultipartRequest && !isRead && _canQueuePath(request.url.path) &&
        !request.url.path.contains('stock-imports') && !request.url.path.contains('invoice')) {
      final bytes = await request.finalize().toBytes();
      final plain = http.Request(method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = bytes;
      plain.headers.remove('content-length');
      if (bytes.length <= _maxQueuedUpload) return send(plain);
      return _network.send(plain);
    }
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
        for (final hook in List.of(_sync.afterFreshRead)) {
          try {
            hook(request.url);
          } catch (_) {}
        }
        // Actions still waiting to sync show on the fresh list too.
        final shown = _sync.applyPending(request.url, bytes);
        return http.StreamedResponse(
          Stream.value(shown),
          response.statusCode,
          contentLength: shown.length,
          request: request,
          headers: {...response.headers, 'content-length': '${shown.length}'},
          reasonPhrase: response.reasonPhrase,
        );
      }
      return response;
    } on Exception catch (error) {
      if (error is! http.ClientException && error is! TimeoutException) rethrow;
      _sync.markOffline();
      if (method == 'GET') {
        final cached = await _sync.cachedRead(request.url);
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

  /// The reply a screen gets for a save kept on the device: 202, the fields
  /// it sent (with a temporary id), and queued: true.
  http.StreamedResponse _queued(http.Request request) {
    final action = _sync.queue(request);
    Map<String, dynamic> sent = const {};
    try {
      final decoded = jsonDecode(utf8.decode(request.bodyBytes));
      if (decoded is Map<String, dynamic>) sent = decoded;
    } catch (_) {}
    final body = utf8.encode(jsonEncode({
      ...sent,
      'id': action.id,
      '_id': action.id,
      'queued': true,
      'offline': true,
      'pendingSync': true,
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
