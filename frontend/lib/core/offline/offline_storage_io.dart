import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// One file per key in the app's private support folder.
class OfflineStorage {
  const OfflineStorage();

  Future<File?> _file(String key) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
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
}
