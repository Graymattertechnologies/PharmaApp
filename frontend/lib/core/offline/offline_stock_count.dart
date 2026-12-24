import 'dart:async';
import 'dart:convert';

import 'offline_sync.dart';

/// Stock counts offline.
///
/// While online, opening a count also saves its whole list of batches in the
/// background. Offline, every page of that count (any filter, search or page)
/// is worked out on the device from the saved list, with the counts entered
/// offline applied and the status after an offline submit / approve / cancel.
/// Those actions sync in order once the connection is back.
class OfflineStockCount {
  OfflineStockCount(this._sync);

  final OfflineSync _sync;

  /// The server's largest page of count lines.
  static const pageSize = 200;

  static final RegExp _detail = RegExp(r'^(.*/inventory/reconciliations)/([^/]+)$');
  static final RegExp _list = RegExp(r'/inventory/reconciliations$');

  final Map<String, DateTime> _savedAt = {};

  void install() {
    _sync.afterFreshRead.add(_saveWholeCount);
    _sync.offlineAnswers.add(answer);
  }

  Uri _fullPage(Uri anyPage, int page) => anyPage.replace(queryParameters: {
        'view': 'all',
        'page': '$page',
        'page_size': '$pageSize',
      });

  /// After a count page loads online, save every page of the full list.
  void _saveWholeCount(Uri url) {
    final m = _detail.firstMatch(url.path);
    if (m == null) return;
    final id = m.group(2)!;
    final q = url.queryParameters;
    if (q['view'] == 'all' && q['page_size'] == '$pageSize' && (q['q'] ?? '').isEmpty) return;
    final last = _savedAt[id];
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return;
    _savedAt[id] = DateTime.now();
    unawaited(() async {
      var page = 1;
      while (page <= 50) {
        final full = _fullPage(url, page);
        if (!await _sync.fetchAndSave(full)) return;
        final saved = await _sync.savedPage(full);
        if (saved == null) return;
        final data = jsonDecode(utf8.decode(saved)) as Map<String, dynamic>;
        final total = (data['total'] as num?)?.toInt() ?? 0;
        if (page * pageSize >= total) return;
        page++;
      }
    }());
  }

  /// A count page (or the list of counts) worked out on the device, or null.
  Future<List<int>?> answer(Uri url) async {
    if (_list.hasMatch(url.path)) return _answerList(url);
    final m = _detail.firstMatch(url.path);
    if (m == null) return null;
    final id = Uri.decodeComponent(m.group(2)!);

    final lines = <Map<String, dynamic>>[];
    Map<String, dynamic>? recon;
    final started = _startedOffline(m.group(1)!, id);
    if (started != null) {
      // Started offline: the batches a new count lists, as last downloaded.
      final saved = await _sync.savedPage(Uri.parse('${url.origin}${countLinesPath(m.group(1)!)}'));
      if (saved == null) return null;
      final data = jsonDecode(utf8.decode(saved)) as Map<String, dynamic>;
      lines.addAll((data['lines'] as List).whereType<Map>().map(Map<String, dynamic>.from));
      recon = {
        'id': id,
        'status': 'IN_PROGRESS',
        'scope': 'FULL_STORE',
        'created_by': 'user_owner',
        'created_at': started.createdAt.toUtc().toIso8601String(),
        'note': started.json['note'],
        'approved_by': null,
      };
    } else {
      // The whole list, as last saved.
      for (var page = 1; page <= 50; page++) {
        final saved = await _sync.savedPage(_fullPage(url, page));
        if (saved == null) return null; // not saved yet: use the normal copy
        final data = jsonDecode(utf8.decode(saved)) as Map<String, dynamic>;
        recon ??= Map<String, dynamic>.from(data['recon'] as Map);
        lines.addAll((data['lines'] as List).whereType<Map>().map(Map<String, dynamic>.from));
        final total = (data['total'] as num?)?.toInt() ?? 0;
        if (page * pageSize >= total) break;
      }
    }
    if (recon == null) return null;

    // Counts and status changes made offline, oldest first.
    final byBatch = {for (final l in lines) '${l['batch_id']}': l};
    var changed = false;
    for (final action in _sync.pending) {
      final path = Uri.parse(action.url).path;
      if (!path.startsWith('${m.group(1)}/$id')) continue;
      final rest = path.substring('${m.group(1)}/$id'.length);
      if (rest == '/counts' && action.method == 'PUT') {
        for (final c in (action.json['counts'] as List? ?? const [])) {
          if (c is! Map) continue;
          final line = byBatch['${c['batch_id']}'];
          if (line != null) line['counted_base'] = c['counted_base'];
        }
        changed = true;
      } else if (action.method == 'POST') {
        final status = switch (rest) {
          '/submit' => 'PENDING_APPROVAL',
          '/approve' => 'APPROVED',
          '/cancel' => 'CANCELLED',
          _ => null,
        };
        if (status != null) {
          recon['status'] = status;
          changed = true;
        }
      }
    }

    bool counted(Map l) => l['counted_base'] != null;
    bool differs(Map l) =>
        counted(l) && ((l['counted_base'] as num) - ((l['system_base'] as num?) ?? 0)).abs() > 1e-6;
    recon
      ..['lines_total'] = lines.length
      ..['lines_counted'] = lines.where(counted).length
      ..['lines_with_variance'] = lines.where(differs).length;
    if (changed) recon['pendingSync'] = true;

    final q = url.queryParameters;
    var shown = switch (q['view'] ?? 'all') {
      'uncounted' => lines.where((l) => !counted(l)).toList(),
      'variance' => lines.where(differs).toList(),
      _ => lines,
    };
    final term = (q['q'] ?? '').trim().toLowerCase();
    if (term.isNotEmpty) {
      shown = shown
          .where((l) =>
              '${l['product_name'] ?? ''}'.toLowerCase().contains(term) ||
              '${l['batch_number'] ?? ''}'.toLowerCase().contains(term))
          .toList();
    }
    final page = int.tryParse(q['page'] ?? '1') ?? 1;
    final size = int.tryParse(q['page_size'] ?? '50') ?? 50;
    final start = ((page < 1 ? 1 : page) - 1) * size;
    return utf8.encode(jsonEncode({
      'recon': recon,
      'lines': start >= shown.length ? const [] : shown.sublist(start, (start + size).clamp(0, shown.length)),
      'total': shown.length,
    }));
  }

  /// Where the batches of a new count are read from, for [reconciliations]
  /// (the counts' address path).
  static String countLinesPath(String reconciliations) =>
      reconciliations.replaceFirst(RegExp(r'/reconciliations$'), '/count-lines');

  /// The waiting "start a count" action that gave [id] (a count started
  /// offline), if any.
  PendingAction? _startedOffline(String reconciliations, String id) {
    for (final action in _sync.pending) {
      if (action.method == 'POST' && action.id == id && Uri.parse(action.url).path == reconciliations) return action;
    }
    return null;
  }

  /// The list of counts: the saved page with counts started offline (newest
  /// first) and offline status changes applied.
  Future<List<int>?> _answerList(Uri url) async {
    final saved = await _sync.savedPage(url);
    final data = saved == null
        ? <String, dynamic>{'items': <dynamic>[], 'total': 0}
        : jsonDecode(utf8.decode(saved)) as Map<String, dynamic>;
    final items = (data['items'] as List).whereType<Map>().map(Map<String, dynamic>.from).toList();
    var changed = false;
    if ((int.tryParse(url.queryParameters['page'] ?? '1') ?? 1) == 1) {
      for (final action in _sync.pending) {
        if (action.method != 'POST' || Uri.parse(action.url).path != url.path) continue;
        final page = await answer(Uri.parse('${url.origin}${url.path}/${action.id}?view=all&page=1&page_size=1'));
        if (page == null) continue;
        final recon = (jsonDecode(utf8.decode(page)) as Map<String, dynamic>)['recon'] as Map<String, dynamic>;
        items.insert(0, {...recon, 'pendingSync': true});
        changed = true;
      }
    }
    for (final action in _sync.pending) {
      if (action.method != 'POST') continue;
      final m = RegExp(r'/inventory/reconciliations/([^/]+)/(submit|approve|cancel)$').firstMatch(Uri.parse(action.url).path);
      if (m == null) continue;
      for (final item in items) {
        if (item['id'] == Uri.decodeComponent(m.group(1)!)) {
          item['status'] = const {'submit': 'PENDING_APPROVAL', 'approve': 'APPROVED', 'cancel': 'CANCELLED'}[m.group(2)];
          item['pendingSync'] = true;
          changed = true;
        }
      }
    }
    if (!changed) return null;
    return utf8.encode(jsonEncode({...data, 'items': items, 'total': items.length > (data['total'] as num? ?? 0) ? items.length : data['total']}));
  }
}
