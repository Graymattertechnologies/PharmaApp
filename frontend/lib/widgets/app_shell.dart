import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/offline/offline_sync.dart';
import '../core/theme/brand_colors.dart';
import '../core/widgets/module_drawer.dart';
import '../l10n/strings.dart';
import '../utils/app_sounds.dart';
import 'record_action_sheet.dart';
import '../l10n/catalog.dart';

/// Tab indexes shared by every screen that uses [AppShell].
///
/// Shop owners and staff: Home · Stock · ＋ · Purchases · Customers, with
/// Alerts and Profile & Settings in the top bar.
/// Super Admin keeps its own layout: Home · Shops · Settings.
/// Pass [AppTab.none] for screens that should not highlight a destination.
abstract final class AppTab {
  static const int none = -1;
  static const int home = 0;
  static const int stock = 1;
  static const int record = 2; // the ＋ button: opens a sheet, never selected
  static const int purchases = 3;
  static const int customers = 4;

  // Super Admin only.
  static const int shops = 10;
  static const int settings = 11;
}

/// Shared app chrome: a header with sync, alerts and profile, and the bottom
/// bar. Owners and staff record sales and stock from the centre ＋ button.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.body,
    required this.selectedTab,
    this.showBack = false,
    this.hideBackButton = false,
    this.onSignOut,
    // Kept so older call sites still compile; the ＋ button replaced the bar.
    this.showNewBillCta = true,
    this.floatingActionButton,
    this.showSyncButton = true,
    this.showProfileButton = true,
  });

  final Widget body;
  final int selectedTab;
  final bool showBack;
  final bool hideBackButton;
  final void Function()? onSignOut;
  final bool showNewBillCta;

  /// Off on the page the button itself opens, where it would only open the
  /// same page again.
  final bool showSyncButton;
  final bool showProfileButton;

  /// Optional round button at the bottom-right, above the bar (e.g. Help on
  /// Home).
  final Widget? floatingActionButton;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  int _unreadCount = 0;
  // Pending account steps (Action required); shown on the profile button.
  int _actionCount = 0;
  // -1 marks the very first fetch so it never plays sound by itself.
  int _lastKnownUnread = -1;
  Timer? _pollTimer;

  bool get _isAdmin => (ApiSession.user['role'] as String?) == 'SUPER_ADMIN';

  /// A Super Admin manages shops; the modules are a shop's daily work, so the
  /// menu is there only while they work inside one (Shop details).
  bool get _showModules => ApiSession.openShopId != null;

  @override
  void initState() {
    super.initState();
    _loadUnreadCount();
    _loadActionCount();
    // Keep the badges and in-app alert fresh while the screen stays open.
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _loadUnreadCount();
      _loadActionCount();
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadUnreadCount() async {
    if (!ApiSession.notificationsEnabled || ApiSession.accessToken == null) {
      if (mounted) setState(() => _unreadCount = 0);
      return;
    }
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/notifications/unread-count'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final count = data['count'] as int? ?? 0;
        final previous = _unreadCount;
        if (mounted) {
          setState(() => _unreadCount = count);
        }
        // Sound and popup only when fresh unread messages arrive after the
        // first load, so opening the app never fires a false alert.
        if (count > previous && _lastKnownUnread != -1) {
          AppSounds.playAlert();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(tx(tr('newAlerts'))),
                action: SnackBarAction(
                  label: tr('navAlerts'),
                  onPressed: _openNotifications,
                ),
              ),
            );
          }
        }
        _lastKnownUnread = count;
      }
    } catch (error) {
      debugPrint('Could not read unread count: $error');
    }
  }

  Future<void> _loadActionCount() async {
    if (ApiSession.accessToken == null) {
      if (mounted) setState(() => _actionCount = 0);
      return;
    }
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/notifications/action-required'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final items = data['items'] as List<dynamic>? ?? const [];
      if (mounted) setState(() => _actionCount = items.length);
    } catch (error) {
      debugPrint('Could not read action-required steps: $error');
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).pushNamed('/settings');
    // Steps may have been completed there, so refresh the badge.
    _loadActionCount();
  }

  Future<void> _openNotifications() async {
    if (!ApiSession.notificationsEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tx(tr('notificationsOff'))),
          action: SnackBarAction(
            label: tr('navSettings'),
            onPressed: _openSettings,
          ),
        ),
      );
      return;
    }
    // The offscreen route returns here after closing, so re-poll the badge.
    await Navigator.of(context).pushNamed('/notifications');
    _loadUnreadCount();
  }

  void _select(int tab) {
    if (tab == AppTab.record) {
      RecordActionSheet.show(context);
      return;
    }
    if (tab == widget.selectedTab) return;
    if (tab == AppTab.settings) {
      _openSettings();
      return;
    }
    final route = switch (tab) {
      AppTab.home => '/dashboard',
      AppTab.stock => '/stock',
      AppTab.purchases => '/purchases',
      AppTab.customers => '/customers-hub',
      AppTab.shops => '/shops',
      _ => null,
    };
    // Switching tabs replaces the page, so the back stack does not grow with
    // every tap on the bar.
    if (route != null) Navigator.of(context).pushReplacementNamed(route);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _isAdmin
        ? const [AppTab.home, AppTab.shops, AppTab.settings]
        : const [
            AppTab.home,
            AppTab.stock,
            AppTab.record,
            AppTab.purchases,
            AppTab.customers,
          ];
    final selectedIdx = tabs.indexOf(widget.selectedTab);

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      // The module list is an admin tool; shop owners navigate by job.
      drawer: _showModules ? const ModuleDrawer(activeModuleNumber: 0) : null,
      floatingActionButton: widget.floatingActionButton,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      body: Column(
        children: [
          _buildHeader(),
          Expanded(child: widget.body),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        // A screen outside the bar (-1) highlights no tab. NavigationBar needs
        // some index, so park it on ＋, whose icon looks the same either way.
        selectedIndex: selectedIdx >= 0
            ? selectedIdx
            : (_isAdmin ? 0 : tabs.indexOf(AppTab.record)),
        indicatorColor: selectedIdx >= 0 ? null : Colors.transparent,
        onDestinationSelected: (i) => _select(tabs[i]),
        destinations: [for (final tab in tabs) _destination(tab)],
      ),
    );
  }

  NavigationDestination _destination(int tab) {
    NavigationDestination plain(
      IconData icon,
      IconData selected,
      String label,
    ) =>
        NavigationDestination(
          icon: Icon(icon),
          selectedIcon: Icon(selected),
          label: label,
        );
    switch (tab) {
      case AppTab.home:
        return plain(Icons.home_outlined, Icons.home_rounded, tr('navHome'));
      case AppTab.stock:
        return plain(
          Icons.inventory_2_outlined,
          Icons.inventory_2_rounded,
          tr('navStock'),
        );
      case AppTab.record:
        return NavigationDestination(
          key: const Key('nav_record'),
          icon: Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
              color: Color(0xFF0B4F3A),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.add_rounded, color: Colors.white, size: 28),
          ),
          label: tr('navRecord'),
        );
      case AppTab.purchases:
        return plain(
          Icons.local_shipping_outlined,
          Icons.local_shipping_rounded,
          tr('navPurchases'),
        );
      case AppTab.customers:
        return plain(
          Icons.people_outline_rounded,
          Icons.people_rounded,
          tr('navCustomers'),
        );
      case AppTab.shops:
        return plain(
          Icons.storefront_outlined,
          Icons.storefront,
          tr('navShops'),
        );
      default:
        return NavigationDestination(
          icon: Badge.count(
            isLabelVisible: _actionCount > 0,
            count: _actionCount,
            backgroundColor: const Color(0xFFDC2626),
            child: const Icon(Icons.settings_outlined),
          ),
          selectedIcon: Badge.count(
            isLabelVisible: _actionCount > 0,
            count: _actionCount,
            backgroundColor: const Color(0xFFDC2626),
            child: const Icon(Icons.settings),
          ),
          label: tr('navSettings'),
        );
    }
  }

  Widget _buildHeader() {
    final bool canPop = Navigator.of(context).canPop();
    final bool showBackBtn =
        !widget.hideBackButton && (canPop || widget.showBack);
    return Material(
      color: const Color(0xFF0B4F3A),
      child: SafeArea(
        bottom: false,
        // Fixed height, the same as every module app bar.
        child: Container(
          height: BrandColors.headerHeight,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              if (showBackBtn)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: tr('back'),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () {
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    } else if (widget.selectedTab != AppTab.home) {
                      Navigator.of(context).pushReplacementNamed('/dashboard');
                    }
                  },
                ),
              if (_showModules && !widget.showBack)
                Builder(
                  builder: (ctx) => IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: tx('All Modules'),
                    icon: const Icon(Icons.apps_rounded, color: Colors.white),
                    onPressed: () => Scaffold.of(ctx).openDrawer(),
                  ),
                ),
              const SizedBox(width: 4),
              const Icon(Icons.local_pharmacy_rounded, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tx(tr('appTitle')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!_isAdmin && widget.showSyncButton)
                // Live sync state: offline, actions waiting, or all synced.
                AnimatedBuilder(
                  animation: OfflineSync.instance,
                  builder: (context, _) {
                    final sync = OfflineSync.instance;
                    final waiting = sync.pendingCount;
                    return IconButton(
                      key: const Key('header_sync'),
                      visualDensity: VisualDensity.compact,
                      tooltip: !sync.isOnline
                          ? tx('Offline · $waiting waiting')
                          : waiting > 0
                              ? tx('$waiting waiting to sync')
                              : tr('navSync'),
                      icon: Badge.count(
                        isLabelVisible: waiting > 0,
                        count: waiting,
                        backgroundColor: const Color(0xFFD97706),
                        child: Icon(
                          !sync.isOnline
                              ? Icons.cloud_off_rounded
                              : waiting > 0
                                  ? Icons.cloud_upload_outlined
                                  : Icons.cloud_done_outlined,
                          color: Colors.white,
                        ),
                      ),
                      onPressed: () =>
                          Navigator.of(context).pushNamed('/offline-sync'),
                    );
                  },
                ),
              IconButton(
                tooltip: tr('notifications'),
                icon: Badge.count(
                  isLabelVisible: _unreadCount > 0,
                  count: _unreadCount,
                  backgroundColor: const Color(0xFFDC2626),
                  child: const Icon(
                    Icons.notifications_outlined,
                    color: Colors.white,
                  ),
                ),
                onPressed: _openNotifications,
              ),
              if (!_isAdmin && widget.showProfileButton)
                IconButton(
                  key: const Key('header_profile'),
                  tooltip: tr('navProfile'),
                  icon: Badge.count(
                    isLabelVisible: _actionCount > 0,
                    count: _actionCount,
                    backgroundColor: const Color(0xFFDC2626),
                    child: const Icon(
                      Icons.account_circle_outlined,
                      color: Colors.white,
                    ),
                  ),
                  onPressed: _openSettings,
                ),
              if (_isAdmin && widget.onSignOut != null)
                IconButton(
                  tooltip: tr('signOut'),
                  icon: const Icon(Icons.logout, color: Colors.white),
                  onPressed: widget.onSignOut,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
