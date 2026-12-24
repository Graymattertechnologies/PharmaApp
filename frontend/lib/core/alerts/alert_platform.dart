// The alert sound and the system pop-up: the browser's on the web, the phone's
// own alert sound on Android and iPhone, the system sound on desktop.
export 'alert_platform_io.dart' if (dart.library.js_interop) 'alert_platform_web.dart';
