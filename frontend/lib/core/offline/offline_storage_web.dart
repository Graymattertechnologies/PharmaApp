import 'package:web/web.dart' as web;

/// Browser localStorage. Survives page refreshes and closing the tab.
class OfflineStorage {
  const OfflineStorage();

  Future<String?> read(String key) async {
    try {
      return web.window.localStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    try {
      web.window.localStorage.setItem(key, value);
    } catch (_) {
      // Storage full or blocked (private mode): keep working in memory.
    }
  }
}
