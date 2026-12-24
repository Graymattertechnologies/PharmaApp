// Key/value store for the offline queue, saved pages and the kept sign-in:
// IndexedDB in the browser, a file per key on phones and desktop.
export 'offline_storage_io.dart' if (dart.library.js_interop) 'offline_storage_web.dart';
