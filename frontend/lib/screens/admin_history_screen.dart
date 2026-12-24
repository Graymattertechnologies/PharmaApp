import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../widgets/app_shell.dart';
import '../l10n/catalog.dart';

/// Plain words for the actions the server records in its audit log.
/// An action not listed here is shown as the server wrote it.
const Map<String, String> auditActionLabels = {
  'auth.login': 'Signed in',
  'auth.logout': 'Signed out',
  'auth.changePassword': 'Changed password',
  'auth.changeTemporaryPassword': 'Set a new password',
  'admin.shops.create': 'Created a shop',
  'admin.shops.update': 'Edited a shop',
  'admin.shops.status': 'Changed a shop status',
  'admin.shops.reissue_access': 'Sent new sign-in details',
  'admin.users.recovery': 'Account recovery',
  'owner.profile.complete': 'Completed shop profile',
  'owner.shop.update': 'Edited shop details',
  'owner.bill.create': 'Saved a bill',
  'owner.bill.payment': 'Took a bill payment',
  'owner.bill.payment.reverse': 'Reversed a bill payment',
  'owner.inventory.create': 'Added a medicine',
  'owner.inventory.bulk_create': 'Added medicines in bulk',
  'owner.inventory.archive': 'Removed a medicine',
  'owner.inventory.out': 'Took stock out',
  'owner.inventory.stock_import': 'Imported stock',
  'owner.catalog.import': 'Added from the master catalogue',
};

String auditActionLabel(String? action) =>
    auditActionLabels[action] ?? (action == null || action.isEmpty ? 'Activity' : action);

String _roleLabel(String? role) => switch (role) {
      'SUPER_ADMIN' => 'Super Admin',
      'SHOP_OWNER' => 'Shop owner',
      'STAFF' || 'SHOP_STAFF' => 'Staff',
      null || '' => 'Unknown',
      _ => role,
    };

/// "21 Dec 2026, 4:05 PM" in the phone's own time zone.
String formatAuditTime(String? iso) {
  final parsed = DateTime.tryParse(iso ?? '');
  if (parsed == null) return '';
  final t = parsed.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final minute = t.minute.toString().padLeft(2, '0');
  return '${t.day} ${months[t.month - 1]} ${t.year}, $hour:$minute ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// Super Admin activity history: sign-ins, password changes, shop changes,
/// bills and stock actions, from the server's audit log (newest first).
class AdminHistoryScreen extends StatefulWidget {
  const AdminHistoryScreen({
    super.key,
    this.title = 'Activity history',
    this.ownerOnly = false,
    this.client,
  });

  final String title;

  /// Show only what shop owners did.
  final bool ownerOnly;

  /// For tests; the real server otherwise.
  final http.Client? client;

  @override
  State<AdminHistoryScreen> createState() => _AdminHistoryScreenState();
}

class _AdminHistoryScreenState extends State<AdminHistoryScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );
  static const int _limit = 200;

  late final http.Client _http = widget.client ?? http.Client();

  bool _isLoading = true;
  List<Map<String, dynamic>> _items = [];
  String? _error;
  String? _selectedUserId;
  String? _selectedAction;

  /// Everyone seen in the log, kept while a filter narrows the list, so the
  /// user filter always offers them all. id -> (role, shop id).
  final Map<String, ({String? role, String? storeId})> _users = {};

  /// Shop names by id, so entries name the shop instead of an id.
  Map<String, String> _shopNames = {};

  @override
  void initState() {
    super.initState();
    _loadShops();
    _load();
  }

  Future<http.Response> _get(Uri uri) async {
    var response = await _http.get(uri, headers: ApiSession.headers).timeout(const Duration(seconds: 10));
    if (response.statusCode == 401 && await ApiSession.refresh()) {
      response = await _http.get(uri, headers: ApiSession.headers).timeout(const Duration(seconds: 10));
    }
    return response;
  }

  Future<void> _loadShops() async {
    try {
      final names = <String, String>{};
      // The server sends at most 50 shops a page.
      for (var page = 1; page <= 10; page++) {
        final response = await _get(Uri.parse('$_apiBaseUrl/api/admin/shops?page=$page&pageSize=50'));
        if (response.statusCode != 200) break;
        final items = (jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>)['items']
                as List<dynamic>? ??
            const [];
        for (final raw in items.whereType<Map<String, dynamic>>()) {
          final id = (raw['_id'] ?? raw['id'])?.toString();
          final name = raw['shopName']?.toString();
          if (id != null && name != null && name.isNotEmpty) names[id] = name;
        }
        if (items.length < 50) break;
      }
      if (mounted) setState(() => _shopNames = names);
    } catch (error) {
      debugPrint('Could not load shop names: $error');
    }
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final query = <String, String>{
        'limit': '$_limit',
        if (_selectedUserId != null) 'userId': _selectedUserId!,
        if (_selectedAction != null) 'action': _selectedAction!,
      };
      final response = await _get(Uri.parse('$_apiBaseUrl/api/audit').replace(queryParameters: query));
      if (response.statusCode != 200) {
        throw Exception('Could not load history (${response.statusCode})');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final items = [
        for (final raw in data['items'] as List<dynamic>? ?? const [])
          if (raw is Map<String, dynamic>) raw,
      ];
      if (!mounted) return;
      setState(() {
        for (final item in items) {
          final id = item['actorUserId']?.toString();
          if (id != null && id.isNotEmpty) {
            _users[id] = (role: item['actorRole']?.toString(), storeId: item['storeId']?.toString());
          }
        }
        _items = widget.ownerOnly ? items.where((i) => i['actorRole'] == 'SHOP_OWNER').toList() : items;
      });
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not load history. Try again.');
      debugPrint('Failed to load audit history: $error');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _shopName(String? id) => id == null || id.isEmpty
      ? ''
      : (_shopNames[id] ?? tx('Shop ${id.length > 8 ? id.substring(0, 8) : id}'));

  String _userLabel(String id) {
    final user = _users[id];
    final shop = _shopName(user?.storeId);
    final short = id.length > 6 ? id.substring(0, 6) : id;
    return [tx(_roleLabel(user?.role)), if (shop.isNotEmpty) shop else short].join(' · ');
  }

  IconData _iconFor(String? action) {
    final a = action ?? '';
    if (a == 'auth.login') return Icons.login_rounded;
    if (a == 'auth.logout') return Icons.logout_rounded;
    if (a.contains('Password') || a.contains('recovery') || a.contains('access')) return Icons.password_rounded;
    if (a.startsWith('admin.shops') || a.startsWith('owner.shop') || a.startsWith('owner.profile')) {
      return Icons.storefront_rounded;
    }
    if (a.startsWith('owner.bill')) return Icons.receipt_long_rounded;
    if (a.startsWith('owner.inventory') || a.startsWith('owner.catalog')) return Icons.inventory_2_outlined;
    return Icons.history_rounded;
  }

  ({String label, Color color}) _result(String? result) => switch (result) {
        'SUCCESS' => (label: 'Done', color: const Color(0xFF059669)),
        'DENIED' => (label: 'Refused', color: const Color(0xFFD97706)),
        null || '' => (label: '', color: Colors.grey),
        _ => (label: 'Failed', color: const Color(0xFFDC2626)),
      };

  bool get _filtered => _selectedUserId != null || _selectedAction != null;

  @override
  Widget build(BuildContext context) {
    final users = _users.keys.toList()..sort((a, b) => _userLabel(a).compareTo(_userLabel(b)));
    return AppShell(
      selectedTab: -1,
      showBack: true,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tx(widget.title),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              tx('Sign-ins, password changes, shop changes, bills and stock actions, newest first.'),
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: const Key('history_action'),
              initialValue: _selectedAction,
              isExpanded: true,
              decoration: InputDecoration(labelText: tx('What happened'), isDense: true, border: const OutlineInputBorder()),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tx('Everything'))),
                for (final e in auditActionLabels.entries)
                  DropdownMenuItem<String?>(value: e.key, child: Text(tx(e.value))),
              ],
              onChanged: (value) {
                setState(() => _selectedAction = value);
                _load();
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              key: const Key('history_user'),
              initialValue: users.contains(_selectedUserId) ? _selectedUserId : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: tx('Who'), isDense: true, border: const OutlineInputBorder()),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tx('Everyone'))),
                for (final id in users)
                  DropdownMenuItem<String?>(
                    value: id,
                    child: Text(_userLabel(id), overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) {
                setState(() => _selectedUserId = value);
                _load();
              },
            ),
            const SizedBox(height: 12),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    Text(tx(_error!), textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: Text(tx('Retry'))),
                  ],
                ),
              )
            else if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(tx(_filtered ? 'Nothing matches these filters.' : 'No activity recorded yet.')),
                ),
              )
            else ...[
              Text(
                tx(_items.length >= _limit
                    ? 'Showing the latest $_limit entries'
                    : '${_items.length} entries'),
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 6),
              for (final item in _items) _entry(item),
            ],
          ],
        ),
      ),
    );
  }

  Widget _entry(Map<String, dynamic> item) {
    final action = item['action']?.toString();
    final result = _result(item['result']?.toString());
    final shop = _shopName(item['storeId']?.toString());
    final details = [
      tx(_roleLabel(item['actorRole']?.toString())),
      if (shop.isNotEmpty) shop,
      formatAuditTime(item['createdAt']?.toString()),
    ].where((s) => s.isNotEmpty).join(' · ');
    return Card(
      child: ListTile(
        leading: Icon(_iconFor(action)),
        title: Text(tx(auditActionLabel(action)), style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(details),
        trailing: result.label.isEmpty
            ? null
            : Text(
                tx(result.label),
                style: TextStyle(color: result.color, fontSize: 12, fontWeight: FontWeight.w600),
              ),
      ),
    );
  }
}
