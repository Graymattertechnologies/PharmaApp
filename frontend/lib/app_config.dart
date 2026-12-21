import 'package:flutter/foundation.dart';

import 'core/stock_store.dart';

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

  /// Fixed shop id used only when nobody is signed in (widget tests, previews).
  static const String fallbackStoreId = String.fromEnvironment('STORE_ID', defaultValue: 's1');

  /// The signed-in shop. Customers, refills, udhaar and special orders save
  /// here, the same shop as bills, stock and the Home figures. (They used to
  /// always use the demo shop 's1', so Home never saw their udhaar.)
  static String get storeId => StockStore.idOr(fallbackStoreId);
  static const String userId = String.fromEnvironment('USER_ID', defaultValue: 'dev-user');
  static const String storeName =
      String.fromEnvironment('STORE_NAME', defaultValue: 'Sri Sai Medicals');
  static const String storeRole =
      String.fromEnvironment('STORE_ROLE', defaultValue: 'owner');
}
