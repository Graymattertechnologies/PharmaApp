import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// One file per key in the app's private support folder.
class OfflineStorage {
  const OfflineStorage();

  static String _hash(String text) {
    var h = 0xcbf29ce484222325;
    for (final c in text.codeUnits) {
      h = (h ^ c) * 0x100000001b3;
    }
    return h.toUnsigned(64).toRadixString(16);
  }

  Future<File?> _file(String key) async {
    try {
      final dir = await getApplicationSupportDirectory();
      // Cached pages have long keys (addresses): keep the name short and unique.
      var safe = key.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
      if (safe.length > 120) safe = '${safe.substring(0, 80)}_${_hash(key)}';
      return File('${dir.path}/$safe.json');
    } catch (_) {
      return null; // e.g. widget tests without a platform channel
    }
  }

  Future<String?> read(String key) async {
    final file = await _file(key);
    if (file == null || !await file.exists()) return null;
    try {
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    final file = await _file(key);
    if (file == null) return;
    try {
      await file.writeAsString(value, flush: true);
    } catch (_) {}
  }

  Future<void> delete(String key) async {
    final file = await _file(key);
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
