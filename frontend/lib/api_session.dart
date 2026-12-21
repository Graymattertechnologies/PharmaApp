import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiSession {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  static String? accessToken;
  static String? refreshToken;
  static Map<String, dynamic> _user = {};
  static Map<String, dynamic> get user => _user;
  static set user(Map<String, dynamic> value) {
    _user = value;
    _applyOpenShop();
  }

  /// The shop a Super Admin has opened. They have no shop of their own, so
  /// shop screens work on this one; see [openShop].
  static String? _openShopId;
  static String? _openShopUserId;
  static String? get openShopId => isSuperAdmin ? _openShopId : null;

  /// Name of the shop in use, once known.
  static String? shopName;

  /// Changes when someone signs in or out, or a Super Admin opens another
  /// shop. Anything that keeps shop data in memory must drop it then.
  static final ValueNotifier<String> shopInUse = ValueNotifier<String>('');

  static bool get isSignedIn => accessToken != null;
  static bool get isSuperAdmin => _user['role']?.toString() == 'SUPER_ADMIN';
  static String get _userId => (_user['_id'] ?? _user['id'] ?? '').toString();

  /// Name recorded on work done by the signed-in person.
  static String get signedInName {
    for (final key in const ['fullName', 'emailNormalized', 'phone']) {
      final value = _user[key]?.toString().trim() ?? '';
      if (value.length >= 2) return value;
    }
    return 'Shop owner';
  }

  static void openShop(String id, String name) {
    if (!isSuperAdmin) return;
    _openShopId = id;
    _openShopUserId = _userId;
    shopName = name;
    _applyOpenShop();
  }

  static void closeShop() {
    if (_openShopId == null) return;
    _openShopId = null;
    _openShopUserId = null;
    shopName = null;
    _user = {..._user}..remove('ownerStoreId');
    _applyOpenShop();
  }

  static void _applyOpenShop() {
    if (_openShopId != null && (!isSuperAdmin || _openShopUserId != _userId)) {
      _openShopId = null;
      _openShopUserId = null;
      shopName = null;
    }
    if (_openShopId != null) _user = {..._user, 'ownerStoreId': _openShopId};
    final inUse = _user.isEmpty ? '' : '$_userId|${_user['ownerStoreId'] ?? ''}';
    if (inUse != shopInUse.value) {
      if (_openShopId == null) shopName = null;
      shopInUse.value = inUse;
    }
  }

  static Map<String, dynamic> onboarding = {};
  static bool notificationsEnabled = true;
  static bool notificationSoundsEnabled = true;
  static String? userLanguage;

  /// Renews the sign-in shortly before the access token expires. The token
  /// lasts 15 minutes; without this every screen that needs sign-in (the
  /// Medicines catalogue, Home's badges, Today & reports...) started failing
  /// with 401 a quarter of an hour after signing in.
  static Timer? _refreshTimer;
  static Future<bool>? _refreshing;

  static Map<String, String> get headers => {
    'Content-Type': 'application/json',
    if (accessToken != null) 'Authorization': 'Bearer $accessToken',
    if (openShopId != null) 'X-Acting-Store': openShopId!,
  };

  static void updateFromResponse(Map<String, dynamic> response) {
    accessToken = response['accessToken'] as String?;
    refreshToken = response['refreshToken'] as String?;
    user = response['user'] as Map<String, dynamic>? ?? {};
    onboarding = response['onboarding'] as Map<String, dynamic>? ?? {};
    userLanguage = user['language'] as String?;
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
  }
}
