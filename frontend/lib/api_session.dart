import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiSession {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  static String? accessToken;
  static String? refreshToken;
  static Map<String, dynamic> user = {};
  static Map<String, dynamic> onboarding = {};
  static bool notificationsEnabled = true;
  static bool notificationSoundsEnabled = true;
  static String? userLanguage;
  static String? plan;

  /// Renews the sign-in shortly before the access token expires. The token
  /// lasts 15 minutes; without this every screen that needs sign-in (the
  /// Medicines catalogue, Home's badges, Today & reports...) started failing
  /// with 401 a quarter of an hour after signing in.
  static Timer? _refreshTimer;
  static Future<bool>? _refreshing;

  static Map<String, String> get headers => {
    'Content-Type': 'application/json',
    if (accessToken != null) 'Authorization': 'Bearer $accessToken',
  };

  static void updateFromResponse(Map<String, dynamic> response) {
    accessToken = response['accessToken'] as String?;
    refreshToken = response['refreshToken'] as String?;
    user = response['user'] as Map<String, dynamic>? ?? {};
    onboarding = response['onboarding'] as Map<String, dynamic>? ?? {};
    userLanguage = user['language'] as String?;
    plan = user['plan'] as String?;
    _scheduleRefresh((response['expiresIn'] as num?)?.toInt());
  }

  static void _scheduleRefresh(int? expiresInSeconds) {
    _refreshTimer?.cancel();
    if (refreshToken == null) return;
    // A minute early, so requests never go out with an expired token.
    final seconds = ((expiresInSeconds ?? 900) - 60).clamp(30, 24 * 3600);
    _refreshTimer = Timer(Duration(seconds: seconds), () => refresh());
  }

  /// Gets a new access token with the refresh token. Returns false when the
  /// session is over (signed out, or the 7-day session expired); the caller
  /// then needs the user to sign in again. Concurrent calls share one request.
  static Future<bool> refresh() {
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  static Future<bool> _doRefresh() async {
    final token = refreshToken;
    if (token == null) return false;
    try {
      final res = await http.post(
        Uri.parse('$_apiBaseUrl/api/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refreshToken': token}),
      );
      if (res.statusCode != 200 || refreshToken != token) return false;
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      // Keep the user's in-app settings; only the tokens and profile change.
      final keepNotifications = notificationsEnabled;
      final keepSounds = notificationSoundsEnabled;
      updateFromResponse(data);
      notificationsEnabled = keepNotifications;
      notificationSoundsEnabled = keepSounds;
      return true;
    } catch (_) {
      // Network blip: try again in a minute while the session lasts.
      if (refreshToken == token) {
        _refreshTimer?.cancel();
        _refreshTimer = Timer(const Duration(minutes: 1), () => refresh());
      }
      return false;
    }
  }

  static void clear() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    accessToken = null;
    refreshToken = null;
    user = {};
    onboarding = {};
    notificationsEnabled = true;
    notificationSoundsEnabled = true;
    userLanguage = null;
    plan = null;
  }
}
