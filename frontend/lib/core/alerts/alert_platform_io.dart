import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('pharmacy_app/alerts');

Future<void> playAlertSound() async {
  try {
    await _channel.invokeMethod<void>('playSound');
  } on MissingPluginException {
    // Windows and Mac: Flutter's system sound works there.
    await SystemSound.play(SystemSoundType.alert);
  } catch (_) {
    // Sound not available: never break the app for it.
  }
}

/// Pop-ups outside the app are only available in the browser.
bool get canShowPopups => false;
bool get popupsAllowed => false;
bool get appIsHidden => false;
Future<bool> askForPopups() async => false;
Future<void> showPopup({required String id, required String title, required String message}) async {}
