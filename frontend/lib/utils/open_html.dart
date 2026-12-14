// Opens an HTML document (e.g. a printable invoice) in a new browser tab on
// web. Other platforms return false so the caller can offer another option.
export 'open_html_stub.dart' if (dart.library.js_interop) 'open_html_web.dart';
