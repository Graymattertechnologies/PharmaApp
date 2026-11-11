import 'package:flutter/foundation.dart';

/// Override at run time, e.g.
/// flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000/api/v1
///
/// DEV ONLY: user, role and store are passed as headers to match the backend's
/// dev auth. Replace with the app's real session/login data.
class AppConfig {
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String get baseUrl {
    if (_envBaseUrl.isNotEmpty) return _envBaseUrl;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000/api/v1';
    }
    return 'http://127.0.0.1:8000/api/v1';
  }

  static const storeId = String.fromEnvironment('STORE_ID', defaultValue: 'main_store');
  static const userId = String.fromEnvironment('USER_ID', defaultValue: 'user_owner');
  static const role = String.fromEnvironment('USER_ROLE', defaultValue: 'OWNER');

  static bool get canApprove => role == 'OWNER' || role == 'MANAGER';
}
