import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../api_session.dart';
import '../core/alerts/alert_center.dart';
import '../core/offline/offline_sync.dart';
import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';
import '../l10n/catalog.dart';
import '../modules/offline_sync_reliability/module.dart';
import 'bills/bill_detail_screen.dart';
import 'refills_due_screen.dart';

/// The page an alert is about, and the button that opens it.
class AlertTarget {
  const AlertTarget(this.label, this.open);

  final String label;
  final void Function(NavigatorState navigator) open;

  static AlertTarget _named(String label, String route) =>
      AlertTarget(label, (n) => n.pushNamed(route));

  static AlertTarget _page(String label, Widget page) =>
      AlertTarget(label, (n) => n.push(MaterialPageRoute<void>(builder: (_) => page)));

  /// Null when the alert is only a message (e.g. a welcome).
  static AlertTarget? of(Map<String, dynamic> alert) {
    final admin = ApiSession.user['role'] == 'SUPER_ADMIN';
    final id = alert['linkId']?.toString() ?? '';
    switch (alert['linkType']) {
      case 'bill' when id.isNotEmpty:
        return _page('Open bill', BillDetailScreen(billId: id));
      case 'ticket' when id.isNotEmpty:
        return _page(
          'Open ticket',
          admin
              ? SupportConsoleScreen(ticketId: id)
              : OfflineSyncReliabilityScreen(initialRoute: '/support/tickets/$id'),
        );
      case 'low_stock':
        return _named('Open low stock', '/low-stock');
      case 'expiry':
        return _named('Open expiry', '/expiry');
      case 'udhaar':
        return _named('Open udhaar', '/udhaar');
      case 'refills':
        return _page('Open refills', const RefillsDueScreen());
      case 'stock':
        return _named('Open stock', '/stock');
    }
    // Alerts from before links were saved: the list they belong to.
    switch (alert['type']) {
      case 'SUPPORT' || 'ISSUE':
        return _named('Open tickets', admin ? '/admin-issues' : '/support');
      case 'SHOP' when admin:
        return _named('Open shops', '/shops');
    }
    if (admin) return null;
    return switch (alert['type']) {
      'BILL' || 'PAYMENT' => _named('Open bills', '/bills'),
      'UDHAAR' => _named('Open udhaar', '/udhaar'),
      'INVENTORY' when alert['title'] == 'Low stock alert' =>
        _named('Open low stock', '/low-stock'),
      'INVENTORY' => _named('Open stock', '/stock'),
      _ => null,
    };
  }
}

/// Everything the server told this person, newest first.
class AlertsFeedScreen extends StatefulWidget {
  const AlertsFeedScreen({super.key});

  @override
  State<AlertsFeedScreen> createState() => _AlertsFeedScreenState();
}

class _AlertsFeedScreenState extends State<AlertsFeedScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _shops = [];
  String? _shopId;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _markingAll = false;
  bool _failed = false;

  /// Answers to an older request (another shop picked since) are dropped.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Uri _uri(String path, [Map<String, String> query = const {}]) =>
      Uri.parse('$_apiBaseUrl/api/notifications$path')
          .replace(queryParameters: query.isEmpty ? null : query);

  Future<Map<String, dynamic>> _fetch({String? before}) async {
    final response = await http
        .get(_uri('', {'storeId': ?_shopId, 'before': ?before}), headers: ApiSession.headers)
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) throw Exception('status ${response.statusCode}');
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  static List<Map<String, dynamic>> _maps(Object? list) =>
      [for (final e in list as List? ?? const []) Map<String, dynamic>.from(e as Map)];

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      _loadingMore = false;
    });
    try {
      final data = await _fetch();
      if (!mounted || request != _request) return;
      setState(() {
        _items = _maps(data['items']);
        _shops = _maps(data['shops']);
        _hasMore = data['hasMore'] == true;
        _loading = false;
      });
    } catch (error) {
      debugPrint('Failed to load notifications: $error');
      if (!mounted || request != _request) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _items.isEmpty) return;
    final request = _request;
    setState(() => _loadingMore = true);
    try {
      final data = await _fetch(before: _items.last['_id'].toString());
      if (!mounted || request != _request) return;
      final known = {for (final n in _items) n['_id']};
      setState(() {
        _items.addAll(_maps(data['items']).where((n) => !known.contains(n['_id'])));
        _hasMore = data['hasMore'] == true;
      });
    } catch (error) {
      debugPrint('Failed to load older notifications: $error');
      if (mounted && request == _request) _say('Could not load notifications. Try again.');
    } finally {
      if (mounted && request == _request) setState(() => _loadingMore = false);
    }
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tx(message))));
  }

  /// True once the server has the change, or it is queued to sync.
  Future<bool> _send(Future<http.Response> request) async {
    try {
      final response = await request.timeout(const Duration(seconds: 8));
      if (response.statusCode == 200 || OfflineSync.wasQueued(response)) return true;
      debugPrint('Notification change refused: ${response.statusCode}');
    } catch (error) {
      debugPrint('Notification change failed: $error');
    }
    return false;
  }

  bool _isUnread(Map<String, dynamic> n) => n['isRead'] != true;

  Future<void> _markRead(Map<String, dynamic> n, {bool quiet = false}) async {
    final ok = await _send(
      http.post(_uri('/${n['_id']}/read'), headers: ApiSession.headers),
    );
    if (!mounted) return;
    if (ok) {
      setState(() => n['isRead'] = true);
      AlertCenter.instance.check();
    }
    if (!quiet || !ok) _say(ok ? 'Marked as read' : 'Could not update notification');
  }

  Future<void> _markAllRead() async {
    setState(() => _markingAll = true);
    final ok = await _send(
      http.post(_uri('/read-all', {'storeId': ?_shopId}), headers: ApiSession.headers),
    );
    if (!mounted) return;
    setState(() {
      _markingAll = false;
      if (ok) {
        for (final n in _items) {
          n['isRead'] = true;
        }
      }
    });
    if (ok) AlertCenter.instance.check();
    _say(ok ? 'All notifications marked as read' : 'Could not mark notifications read');
  }

  Future<void> _delete(Map<String, dynamic> n) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Delete this notification?')),
        content: Text(tx(n['title']?.toString() ?? '')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tx('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tx('Delete'))),
        ],
      ),
    );
    if (sure != true) return;
    final ok = await _send(http.delete(_uri('/${n['_id']}'), headers: ApiSession.headers));
    if (!mounted) return;
    if (ok) {
      setState(() => _items.remove(n));
      AlertCenter.instance.check();
    }
    _say(ok ? 'Notification deleted' : 'Could not delete the notification');
  }

  static DateTime? _time(Map<String, dynamic> n) =>
      DateTime.tryParse(n['createdAt']?.toString() ?? '')?.toLocal();

  static String _ago(DateTime? at) {
    if (at == null) return '';
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return tx('Just now');
    if (diff.inMinutes < 60) return tx('${diff.inMinutes} min ago');
    if (diff.inHours < 24) return tx('${diff.inHours} hr ago');
    return DateFormat('d MMM yyyy').format(at);
  }

  static IconData _icon(Object? type) => switch (type) {
    'SHOP' => Icons.storefront_rounded,
    'INVENTORY' => Icons.inventory_2_rounded,
    'LOW_STOCK' => Icons.production_quantity_limits_rounded,
    'EXPIRY' => Icons.event_busy_rounded,
    'REFILL' => Icons.medication_outlined,
    'BILL' => Icons.receipt_long_rounded,
    'UDHAAR' => Icons.handshake_outlined,
    'PAYMENT' => Icons.currency_rupee_rounded,
    'PLAN' => Icons.workspace_premium_outlined,
    'PROFILE' => Icons.person_rounded,
    'OWNER' => Icons.person_add_alt_rounded,
    'SUPPORT' || 'ISSUE' => Icons.support_agent_rounded,
    _ => Icons.notifications_rounded,
  };

  /// The whole alert, with a button to the page it is about.
  Future<void> _open(Map<String, dynamic> n) async {
    if (_isUnread(n)) _markRead(n, quiet: true);
    final target = AlertTarget.of(n);
    final at = _time(n);
    final shop = n['shopName']?.toString() ?? '';
    final navigator = Navigator.of(context);
    final go = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tx(n['title']?.toString() ?? 'Notification'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  if (at != null) DateFormat('d MMM yyyy, h:mm a').format(at),
                  if (shop.isNotEmpty) shop,
                ].join(' · '),
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 14),
              SelectableText(
                tx(n['message']?.toString() ?? ''),
                style: const TextStyle(fontSize: 15, height: 1.45),
              ),
              const SizedBox(height: 20),
              if (target != null)
                FilledButton(
                  key: const Key('alert_open_target'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(tx(target.label)),
                )
              else
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tx('Close')),
                ),
            ],
          ),
        ),
      ),
    );
    if (go == true && mounted) target!.open(navigator);
  }

  Widget _card(Map<String, dynamic> n) {
    final unread = _isUnread(n);
    final shop = n['shopName']?.toString() ?? '';
    // The same card as the reminder alerts: white, a coloured icon circle, and
    // a green border while unread.
    return Card(
      color: BrandColors.surface,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: unread ? BrandColors.primary : BrandColors.outline),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        leading: CircleAvatar(
          radius: 20,
          backgroundColor: unread ? BrandColors.primarySurface : BrandColors.neutralBg,
          child: Icon(
            _icon(n['type']),
            size: 20,
            color: unread ? BrandColors.header : BrandColors.neutralFg,
          ),
        ),
        title: Text(
          tx(n['title']?.toString() ?? 'Notification'),
          style: TextStyle(
            fontSize: 15,
            fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
            color: BrandColors.ink,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(n['message']?.toString() ?? ''),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, height: 1.35, color: BrandColors.body),
            ),
            const SizedBox(height: 4),
            Text(
              [_ago(_time(n)), if (_shops.length > 1 && shop.isNotEmpty) shop].join(' · '),
              style: const TextStyle(fontSize: 11.5, color: BrandColors.muted),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (unread)
              IconButton(
                tooltip: tx('Mark as read'),
                icon: const Icon(Icons.mark_email_read_outlined, color: BrandColors.header),
                onPressed: () => _markRead(n),
              ),
            IconButton(
              tooltip: tx('Delete'),
              icon: const Icon(Icons.delete_outline_rounded, color: BrandColors.muted),
              onPressed: () => _delete(n),
            ),
          ],
        ),
        onTap: () => _open(n),
      ),
    );
  }

  Widget _message(List<Widget> children) => LayoutBuilder(
    // Scrollable, so it can be pulled down to refresh as well.
    builder: (context, box) => SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    ),
  );

  Widget _list() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: BrandColors.header));
    if (_failed) {
      return _message([
        Text(tx('Could not load notifications. Try again.'), textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: BrandButtons.main(height: 44),
          onPressed: _load,
          icon: const Icon(Icons.refresh),
          label: Text(tx('Retry')),
        ),
      ]);
    }
    if (_items.isEmpty) {
      return _message([
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: BrandColors.primaryTint, shape: BoxShape.circle),
          child: const Icon(Icons.notifications_none_rounded, size: 36, color: BrandColors.header),
        ),
        const SizedBox(height: 14),
        Text(
          tx('No notifications yet'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: BrandColors.ink),
        ),
        const SizedBox(height: 4),
        Text(
          tx('Activity from your shop will appear here.'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: BrandColors.muted),
        ),
      ]);
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: _items.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i < _items.length) return _card(_items[i]);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: _loadingMore
                ? const CircularProgressIndicator()
                : OutlinedButton(onPressed: _loadMore, child: Text(tx('Load more'))),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBar(
        backgroundColor: BrandColors.header,
        foregroundColor: BrandColors.onHeader,
        toolbarHeight: BrandColors.headerHeight,
        centerTitle: false,
        title: Text(tx('Notifications'), style: BrandColors.appBar.titleTextStyle),
        actions: [
          if (_markingAll)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              ),
            )
          else
            TextButton(
              // With older pages not loaded there may be unread ones further down.
              onPressed: _items.any(_isUnread) || _hasMore ? _markAllRead : null,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white54,
              ),
              child: Text(tx('Mark all as read')),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_shops.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: DropdownButtonFormField<String?>(
                key: const Key('alert_shop_filter'),
                initialValue: _shopId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tx('Shop'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem<String?>(child: Text(tx('All shops'))),
                  for (final shop in _shops)
                    DropdownMenuItem<String?>(
                      value: shop['_id'].toString(),
                      child: Text(shop['shopName']?.toString() ?? '', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (id) {
                  _shopId = id;
                  _load();
                },
              ),
            ),
          Expanded(child: RefreshIndicator(onRefresh: _load, child: _list())),
        ],
      ),
    );
  }
}
