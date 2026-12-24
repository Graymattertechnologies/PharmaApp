import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'core/offline/offline_storage.dart';
import 'core/offline/offline_sync.dart';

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
    _save();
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
    _save();
  }

  static void closeShop() {
    if (_openShopId == null) return;
    _openShopId = null;
    _openShopUserId = null;
    shopName = null;
    _user = {..._user}..remove('ownerStoreId');
    _applyOpenShop();
    _save();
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

  /// Kinds of alerts turned off or on ('bills', 'lowStock'...); one that is
  /// not listed is on.
  static Map<String, bool> alertTypes = {};
  static bool alertTypeOn(String kind) => alertTypes[kind] ?? true;

  /// A change made offline that the account does not have yet.
  static bool _alertSettingsWaiting = false;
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
    sessionEnded = false;
    _applyAlertSettings(user['notificationPrefs']);
    _scheduleRefresh((response['expiresIn'] as num?)?.toInt());
    _save();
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
      if (res.statusCode != 200 || refreshToken != token) {
        // The server ended the session (signed out elsewhere, or it expired).
        if (refreshToken == token && (res.statusCode == 401 || res.statusCode == 403)) {
          // Opened together, the other tab may still be saving its new token.
          for (var i = 0; i < 4 && _keepOnDevice; i++) {
            if (await _takeOverFromOtherTab(token)) return true;
            await Future<void>.delayed(const Duration(milliseconds: 400));
          }
          if (refreshToken != token) return false; // signed out meanwhile
          sessionEnded = true;
        }
        return false;
      }
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      updateFromResponse(data);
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

  /// Another tab of the same person renewed the sign-in first, which makes
  /// this tab's token old: carry on with the one that tab saved.
  static Future<bool> _takeOverFromOtherTab(String oldToken) async {
    if (!_keepOnDevice) return false;
    try {
      final saved = jsonDecode(await _storage.read(_savedKey) ?? '{}') as Map<String, dynamic>;
      final newToken = saved['refreshToken'] as String?;
      final savedUser = saved['user'] as Map? ?? const {};
      if (newToken == null || newToken == oldToken || refreshToken != oldToken) return false;
      if ((savedUser['_id'] ?? savedUser['id']).toString() != _userId) return false;
      accessToken = saved['accessToken'] as String?;
      refreshToken = newToken;
      _scheduleRefresh(120); // renew soon: its remaining time is not known here
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------- kept sign-in (device)

  static const _savedKey = 'pharmacy_session_v1';
  static const OfflineStorage _storage = OfflineStorage();

  /// Off in tests; [restore] turns it on for the real app.
  static bool _keepOnDevice = false;
  static bool get keepsSignIn => _keepOnDevice;

  /// True once the server refused the saved sign-in: the person must sign in.
  static bool sessionEnded = false;

  /// Keeps the sign-in on this device so the app opens (also offline) after
  /// a refresh or restart, until the person signs out or the session ends.
  static void _save() {
    if (!_keepOnDevice) return;
    if (accessToken == null) {
      unawaited(_storage.delete(_savedKey));
      return;
    }
    unawaited(_storage.write(
      _savedKey,
      jsonEncode({
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'user': _user,
        'onboarding': onboarding,
        'openShopId': _openShopId,
        'openShopUserId': _openShopUserId,
        'shopName': shopName,
        'userLanguage': userLanguage,
        'notificationsEnabled': notificationsEnabled,
        'notificationSoundsEnabled': notificationSoundsEnabled,
        'alertTypes': alertTypes,
        'alertSettingsWaiting': _alertSettingsWaiting,
        'savedAt': DateTime.now().toIso8601String(),
      }),
    ));
  }

  static Map<String, dynamic> get _alertSettings => {
    'enabled': notificationsEnabled,
    'sounds': notificationSoundsEnabled,
    'types': alertTypes,
  };

  /// Takes the alert switches from the account, unless this device has a
  /// newer change that has not reached it yet.
  static void _applyAlertSettings(Object? saved) {
    if (_alertSettingsWaiting && OfflineSync.instance.pendingCount > 0) return;
    _alertSettingsWaiting = false;
    if (saved is! Map) return;
    notificationsEnabled = saved['enabled'] as bool? ?? true;
    notificationSoundsEnabled = saved['sounds'] as bool? ?? true;
    alertTypes = {
      for (final e in (saved['types'] as Map? ?? const {}).entries)
        if (e.value is bool) e.key.toString(): e.value as bool,
    };
  }

  /// Saves the alert switches on the account, so they are the same after a
  /// reload, a new sign-in or on another device. Returns false when the
  /// server did not take them; the switches then go back to how they were.
  static Future<bool> changeAlertSettings({bool? enabled, bool? sounds, String? kind, bool? kindOn}) async {
    final before = (notificationsEnabled, notificationSoundsEnabled, alertTypes);
    notificationsEnabled = enabled ?? notificationsEnabled;
    notificationSoundsEnabled = sounds ?? notificationSoundsEnabled;
    if (kind != null) alertTypes = {...alertTypes, kind: kindOn ?? true};
    try {
      final res = await http
          .patch(
            Uri.parse('$_apiBaseUrl/api/users/me'),
            headers: headers,
            body: jsonEncode({'notificationPrefs': _alertSettings}),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 || res.headers['x-offline-queued'] == '1') {
        _alertSettingsWaiting = res.statusCode != 200;
        _save();
        return true;
      }
    } catch (error) {
      debugPrint('Could not save alert settings: $error');
    }
    notificationsEnabled = before.$1;
    notificationSoundsEnabled = before.$2;
    alertTypes = before.$3;
    return false;
  }

  /// Loads the sign-in kept on this device, if any. Returns true when signed in.
  static Future<bool> restore() async {
    _keepOnDevice = true;
    try {
      final raw = await _storage.read(_savedKey);
      if (raw == null || raw.isEmpty) return false;
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      final token = saved['accessToken'] as String?;
      if (token == null || token.isEmpty) return false;
      accessToken = token;
      refreshToken = saved['refreshToken'] as String?;
      _user = Map<String, dynamic>.from(saved['user'] as Map? ?? const {});
      onboarding = Map<String, dynamic>.from(saved['onboarding'] as Map? ?? const {});
      _openShopId = saved['openShopId'] as String?;
      _openShopUserId = saved['openShopUserId'] as String?;
      userLanguage = saved['userLanguage'] as String?;
      notificationsEnabled = saved['notificationsEnabled'] as bool? ?? true;
      notificationSoundsEnabled = saved['notificationSoundsEnabled'] as bool? ?? true;
      alertTypes = Map<String, bool>.from(saved['alertTypes'] as Map? ?? const {});
      _alertSettingsWaiting = saved['alertSettingsWaiting'] as bool? ?? false;
      _applyOpenShop();
      shopName = saved['shopName'] as String? ?? shopName;
      return true;
    } catch (_) {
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
    alertTypes = {};
    _alertSettingsWaiting = false;
    userLanguage = null;
    _save(); // signed out: forget the kept sign-in
  }
}
