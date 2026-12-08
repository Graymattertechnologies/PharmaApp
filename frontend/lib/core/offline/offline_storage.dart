// Small key/value store for the offline queue and cached reads:
// browser localStorage on web, a file per key on phones and desktop.
export 'offline_storage_io.dart' if (dart.library.js_interop) 'offline_storage_web.dart';
