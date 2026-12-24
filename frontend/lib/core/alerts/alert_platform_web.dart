import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

web.HTMLAudioElement? _audio;

/// Browsers allow sound only after the person has clicked in the page; until
/// then the play request is refused and nothing is heard.
Future<void> playAlertSound() async {
  try {
    final audio = _audio ??= web.HTMLAudioElement()..src = 'assets/assets/sounds/new_alert.wav';
    audio.currentTime = 0;
    await audio.play().toDart;
  } catch (_) {}
}

bool get canShowPopups =>
    globalContext.has('Notification') && web.window.navigator.has('serviceWorker');

bool get popupsAllowed => canShowPopups && web.Notification.permission == 'granted';

/// The page is in another tab or behind other windows.
bool get appIsHidden => web.document.visibilityState == 'hidden';

/// Shows the browser's own question. False when the person says no.
Future<bool> askForPopups() async {
  if (!canShowPopups) return false;
  try {
    return (await web.Notification.requestPermission().toDart).toDart == 'granted';
  } catch (_) {
    return false;
  }
}

/// A system pop-up; tapping it brings the app back (see offline_sw.js).
Future<void> showPopup({required String id, required String title, required String message}) async {
  if (!popupsAllowed) return;
  try {
    final worker = await web.window.navigator.serviceWorker.ready.toDart;
    await worker
        .showNotification(title, web.NotificationOptions(body: message, tag: id, icon: 'icons/Icon-192.png'))
        .toDart;
  } catch (_) {}
}
