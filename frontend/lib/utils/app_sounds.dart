import 'dart:async';

import '../api_session.dart';
import '../core/alerts/alert_platform.dart';

/// The sound of a new alert. Played only when one arrives, never for the
/// person's own taps, and not when "Notification sounds" is off in Settings.
class AppSounds {
  static void playAlert() {
    if (!ApiSession.notificationsEnabled || !ApiSession.notificationSoundsEnabled) return;
    unawaited(playAlertSound());
  }
}
