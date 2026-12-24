import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../api_session.dart';
import '../../l10n/catalog.dart';
import '../../l10n/strings.dart';
import '../../utils/app_sounds.dart';
import '../../utils/toast.dart';
import '../../widgets/shop_in_use.dart';
import '../offline/offline_storage.dart';
import '../offline/offline_sync.dart';
import 'alert_platform.dart' as platform;

/// The unread alerts and pending steps shown on the badges.
///
/// One check every 30 seconds for the whole app: every screen with a header
/// shares it, however many are open on top of each other.
class AlertCenter extends ChangeNotifier {
  AlertCenter._();

  static final AlertCenter instance = AlertCenter._();

  static const Duration checkEvery = Duration(seconds: 30);
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );
  static const String _popupsKey = 'pharmacy_alert_popups_v1';

  int _unread = 0;
  int _actions = 0;
  int _screens = 0;
  Timer? _timer;
  bool _checking = false;
  bool _checkAgain = false;
  DateTime? _checkedAt;

  /// Whose counts these are, and the newest alert already known to them.
  String _who = '';
  DateTime? _newest;
  bool _firstCheck = true;

  int get unread => ApiSession.notificationsEnabled ? _unread : 0;
  int get actions => _actions;

  // ---------------------------------------------------- pop-ups (this device)

  bool _popupsOn = false;
  bool get canShowPopups => platform.canShowPopups;
  bool get popupsOn => _popupsOn && platform.popupsAllowed;

  Future<void> loadDeviceSettings() async {
    try {
      _popupsOn = await const OfflineStorage().read(_popupsKey) == '1';
    } catch (_) {}
  }

  /// Returns false when the browser does not allow it.
  Future<bool> setPopups(bool on) async {
    if (on && !platform.popupsAllowed && !await platform.askForPopups()) return false;
    _popupsOn = on;
    notifyListeners();
    await const OfflineStorage().write(_popupsKey, on ? '1' : '0');
    return true;
  }

  // ------------------------------------------------------------ shared check

  /// A screen with badges opened.
  void attach() {
    _screens++;
    _timer ??= Timer.periodic(checkEvery, (_) => check());
    final last = _checkedAt;
    final fresh = last != null && DateTime.now().difference(last) < checkEvery && _who == _userKey;
    if (!fresh) check();
  }

  void detach() {
    if (--_screens > 0) return;
    _screens = 0;
    _timer?.cancel();
    _timer = null;
  }

  static String get _userKey => ApiSession.accessToken == null
      ? ''
      : (ApiSession.user['_id'] ?? ApiSession.user['id'] ?? '').toString();

  /// Asks the server once for everything the badges need.
  Future<void> check() async {
    if (_checking) {
      _checkAgain = true;
      return;
    }
    _checking = true;
    try {
      do {
        _checkAgain = false;
        await _check();
      } while (_checkAgain);
    } finally {
      _checking = false;
    }
  }

  Future<void> _check() async {
    final who = _userKey;
    if (who != _who || ApiSession.accessToken == null) {
      _who = who;
      _unread = 0;
      _actions = 0;
      _newest = null;
      _firstCheck = true;
      // Not while the screen that asked is still being built.
      scheduleMicrotask(notifyListeners);
    }
    // Offline: keep the last counts; they refresh once the server is back.
    if (ApiSession.accessToken == null || !OfflineSync.instance.isOnline) return;
    _checkedAt = DateTime.now();
    try {
      final response = await http
          .get(Uri.parse('$_apiBaseUrl/api/notifications/unread-count'), headers: ApiSession.headers)
          .timeout(const Duration(seconds: 6));
      if (response.statusCode == 401) {
        if (!await ApiSession.refresh() && ApiSession.sessionEnded) signInEnded();
        return;
      }
      if (response.statusCode != 200 || _userKey != who) return;
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      _unread = (data['count'] as num?)?.toInt() ?? 0;
      _actions = (data['actionCount'] as num?)?.toInt() ?? 0;
      _announce(data['latest']);
      notifyListeners();
    } catch (error) {
      debugPrint('Could not check for alerts: $error');
    }
  }

  /// Sound and pop-up for an alert that arrived since the last check. The
  /// first check after opening the app only notes what is already there.
  void _announce(Object? latest) {
    final first = _firstCheck;
    _firstCheck = false;
    if (latest is! Map) return;
    final at = DateTime.tryParse(latest['createdAt']?.toString() ?? '');
    if (at == null || (_newest != null && !at.isAfter(_newest!))) return;
    _newest = at;
    if (first || !ApiSession.notificationsEnabled) return;
    AppSounds.playAlert();
    if (platform.appIsHidden && popupsOn) {
      platform.showPopup(
        id: latest['_id']?.toString() ?? '',
        title: tx(latest['title']?.toString() ?? tr('newAlerts')),
        message: tx(latest['message']?.toString() ?? ''),
      );
    }
    OfflineSync.instance.messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(tx(tr('newAlerts'))),
        persist: false, // goes away by itself, although it has a button
        action: SnackBarAction(
          label: tr('navAlerts'),
          onPressed: () => appNavigatorKey.currentState?.pushNamed('/notifications'),
        ),
      ),
    );
  }

  /// The server ended the sign-in: back to the sign-in page, saying why.
  static void signInEnded() {
    if (!ApiSession.isSignedIn) return;
    ApiSession.clear();
    AppFlash.set(tx('Your sign-in has ended. Please sign in again.'));
    appNavigatorKey.currentState?.pushNamedAndRemoveUntil('/login', (_) => false);
  }

  @visibleForTesting
  void resetForTest() {
    _timer?.cancel();
    _timer = null;
    _screens = 0;
    _who = '';
    _checkedAt = null;
    _newest = null;
    _firstCheck = true;
    _unread = 0;
    _actions = 0;
  }
}
