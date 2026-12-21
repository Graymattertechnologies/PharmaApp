import 'package:flutter/foundation.dart';

/// Where the server is. Set it when building the app:
/// `--dart-define=API_BASE_URL=https://api.example.com`
/// (an address ending in `/api` or `/api/v1` is accepted too).
abstract final class ServerAddress {
  static const String _configured = String.fromEnvironment('API_BASE_URL');

  /// Scheme, host and port, without a trailing slash or path.
  static String get origin => originOf(_configured);

  static String get v1 => '$origin/api/v1';

  @visibleForTesting
  static String originOf(String configured) {
    final value = configured.trim().replaceFirst(RegExp(r'(/api(/v1)?)?/*$'), '');
    if (value.isNotEmpty) return value;
    // The Android emulator reaches the computer it runs on at 10.0.2.2.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8000';
    return 'http://127.0.0.1:8000';
  }
}
