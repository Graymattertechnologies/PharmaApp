import 'package:flutter/foundation.dart';

class AppConfig {
  static const String _configuredBaseUrl = String.fromEnvironment('API_BASE_URL');

  /// Backend API base URL.
  ///
  /// Override with `--dart-define=API_BASE_URL=...`. When unset:
  /// - Android emulator reaches the host machine via 10.0.2.2
  /// - everything else (Flutter web / desktop) uses 127.0.0.1
  static String get baseUrl {
    if (_configuredBaseUrl.isNotEmpty) {
      return _configuredBaseUrl;
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000/api/v1';
    }
    return 'http://127.0.0.1:8000/api/v1';
  }

  static const String storeId = String.fromEnvironment('STORE_ID', defaultValue: 's1');
  static const String userId = String.fromEnvironment('USER_ID', defaultValue: 'dev-user');
  static const String storeName =
      String.fromEnvironment('STORE_NAME', defaultValue: 'Sri Sai Medicals');
  static const String storeRole =
      String.fromEnvironment('STORE_ROLE', defaultValue: 'owner');
}
