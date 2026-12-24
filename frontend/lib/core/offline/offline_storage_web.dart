import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The browser's IndexedDB: hundreds of MB, survives refreshes and closing
/// the tab. Falls back to localStorage (about 5 MB) when IndexedDB is not
/// available, e.g. some private windows.
///
/// Values saved by older versions of the app lived in localStorage; they are
/// still read from there until they are written again.
class OfflineStorage {
  const OfflineStorage();

  static const _dbName = 'pharmacy_offline';
  static const _store = 'kv';
  static Future<web.IDBDatabase?>? _opening;

  static Future<web.IDBDatabase?> _db() => _opening ??= _open();

  static Future<web.IDBDatabase?> _open() {
    final done = Completer<web.IDBDatabase?>();
    try {
      final request = web.window.indexedDB.open(_dbName, 1);
      request.onupgradeneeded = ((web.Event _) {
        final db = request.result as web.IDBDatabase;
        if (!db.objectStoreNames.contains(_store)) db.createObjectStore(_store);
      }).toJS;
      request.onsuccess = ((web.Event _) {
        if (!done.isCompleted) done.complete(request.result as web.IDBDatabase);
      }).toJS;
      request.onerror = ((web.Event _) {
        if (!done.isCompleted) done.complete(null);
      }).toJS;
      request.onblocked = ((web.Event _) {
        if (!done.isCompleted) done.complete(null);
      }).toJS;
    } catch (_) {
      if (!done.isCompleted) done.complete(null);
    }
    return done.future.timeout(const Duration(seconds: 5), onTimeout: () => null);
  }

  static Future<T?> _run<T>(
    String mode,
    web.IDBRequest Function(web.IDBObjectStore store) action,
    T? Function(JSAny? result) read,
  ) async {
    final db = await _db();
    if (db == null) throw StateError('no IndexedDB');
    final done = Completer<T?>();
    final request = action(db.transaction(_store.toJS, mode).objectStore(_store));
    request.onsuccess = ((web.Event _) {
      if (!done.isCompleted) done.complete(read(request.result));
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!done.isCompleted) done.completeError(StateError('IndexedDB request failed'));
    }).toJS;
    return done.future;
  }

  Future<String?> read(String key) async {
    try {
      final value = await _run<String>(
        'readonly',
        (s) => s.get(key.toJS),
        (r) => r.isA<JSString>() ? (r as JSString).toDart : null,
      );
      if (value != null) return value;
    } catch (_) {}
    try {
      return web.window.localStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    try {
      await _run<bool>('readwrite', (s) => s.put(value.toJS, key.toJS), (_) => true);
      // The old copy (if any) is no longer needed and frees localStorage.
      try {
        web.window.localStorage.removeItem(key);
      } catch (_) {}
      return;
    } catch (_) {}
    try {
      web.window.localStorage.setItem(key, value);
    } catch (_) {
      // Storage full or blocked: keep working in memory.
    }
  }

  Future<void> delete(String key) async {
    try {
      await _run<bool>('readwrite', (s) => s.delete(key.toJS), (_) => true);
    } catch (_) {}
    try {
      web.window.localStorage.removeItem(key);
    } catch (_) {}
  }
}
