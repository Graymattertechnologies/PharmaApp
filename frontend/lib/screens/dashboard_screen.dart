import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../l10n/strings.dart';
import '../utils/app_sounds.dart';
import '../utils/toast.dart';
import '../utils/report_exporter.dart';
import '../widgets/app_shell.dart';
import '../widgets/needs_attention_section.dart';
import '../widgets/stock_health_card.dart';
import '../widgets/billing_card.dart';
import '../widgets/today_reports_card.dart';
import '../widgets/shop_status_charts.dart';
import '../widgets/support_tickets_card.dart';
import '../core/theme/brand_colors.dart';
import 'shop_list_screen.dart';
import '../l10n/catalog.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.userRole,
    required this.userName,
  });

  final String userRole;
  final String userName;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  // Home's billing card; refreshed with the rest of Home.
  final GlobalKey<BillingCardState> _billingKey = GlobalKey<BillingCardState>();
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  bool _isLoading = true;

  /// Support tickets with a reply the owner has not opened (badge on Help).
  int _unreadTickets = 0;
  Map<String, dynamic>? _shopStats;
  Map<String, int> _ownerStats = {};
  // Stock lines behind the Stock health card.
  List<StockHealthItem> _ownerItems = const [];
  String? _error;
  String? _ownerShopName;

  // The Super Admin's numbers stay current while Home is on screen.
  static const Duration _refreshEvery = Duration(seconds: 20);
  Timer? _refreshTimer;
  DateTime? _statsAt;
  bool _wasOnScreen = true;

  void _refreshQuietly() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_wasOnScreen || (state != null && state != AppLifecycleState.resumed)) return;
    unawaited(_loadDashboard(quiet: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onScreen = ModalRoute.of(context)?.isCurrent ?? true;
    final cameBack = onScreen && !_wasOnScreen;
    _wasOnScreen = onScreen;
    if (cameBack && widget.userRole == 'SUPER_ADMIN') _refreshQuietly();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.userRole == 'SUPER_ADMIN') {
      _loadDashboard();
      _refreshTimer = Timer.periodic(_refreshEvery, (_) => _refreshQuietly());
    } else {
      _loadOwnerStats();
      _loadUnreadTickets();
    }
  }

  Future<void> _loadUnreadTickets() async {
    try {
      final response = await http
          .get(Uri.parse('$_apiBaseUrl/api/tickets/unread-count'), headers: ApiSession.headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 || !mounted) return;
      final count = (jsonDecode(response.body) as Map<String, dynamic>)['count'];
      setState(() => _unreadTickets = count is int ? count : 0);
    } catch (_) {
      // The badge is a hint; Home works without it.
    }
  }

  Future<void> _openSupport() async {
    await Navigator.of(context).pushNamed('/support');
    if (mounted) _loadUnreadTickets();
  }

  Future<void> _loadOwnerStats() async {
    _billingKey.currentState?.reload();
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final responses = await Future.wait([
        http
            .get(
              Uri.parse('$_apiBaseUrl/api/inventory/items'),
              headers: ApiSession.headers,
            )
            .timeout(const Duration(seconds: 8)),
        http
            .get(
              Uri.parse('$_apiBaseUrl/api/shops/me'),
              headers: ApiSession.headers,
            )
            .timeout(const Duration(seconds: 8)),
        http
            .get(
              Uri.parse('$_apiBaseUrl/api/reports/overview'),
              headers: ApiSession.headers,
            )
            .timeout(const Duration(seconds: 8))
            .catchError((_) => http.Response('', 500)),
      ]);
      final response = responses[0];
      if (response.statusCode != 200) {
        throw Exception('Could not load inventory');
      }
      // The owner's own shop name heads the dashboard.
      if (responses[1].statusCode == 200) {
        final shopData = jsonDecode(responses[1].body) as Map<String, dynamic>;
        final shop = shopData['shop'];
        if (shop is Map<String, dynamic>) {
          _ownerShopName = shop['shopName']?.toString();
          ApiSession.shopName = _ownerShopName;
        }
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final items = data['items'] as List<dynamic>? ?? [];
      int lowStock = 0;
      int expiringSoon = 0;
      final now = DateTime.now();
      for (final raw in items) {
        final item = raw as Map<String, dynamic>;
        final qty = (item['quantity'] as num?)?.toInt() ?? 0;
        final reorder = (item['reorderLevel'] as num?)?.toInt() ?? 0;
        if (qty <= reorder) lowStock++;
        final expiry = DateTime.tryParse(item['expiryDate']?.toString() ?? '');
        if (expiry != null &&
            expiry.isBefore(now.add(const Duration(days: 30)))) {
          expiringSoon++;
        }
      }
      double totalPaid = 0;
      double udhaarCollected = 0;
      double outstandingUdhaar = 0;
      if (responses.length > 2 && responses[2].statusCode == 200) {
        final report = jsonDecode(responses[2].body) as Map<String, dynamic>;
        final sales = report['sales'] as Map<String, dynamic>? ?? {};
        final custs = report['customers'] as Map<String, dynamic>? ?? {};
        totalPaid = (sales['paid'] as num?)?.toDouble() ?? 0;
        udhaarCollected = (sales['udhaarCollected'] as num?)?.toDouble() ?? 0;
        outstandingUdhaar = (custs['outstanding'] as num?)?.toDouble() ?? 0;
      }
      if (mounted) {
        setState(() {
          _ownerItems = [
            for (final raw in items)
              if (raw is Map<String, dynamic>) StockHealthItem.fromJson(raw),
          ];
          _ownerStats = {
            // Medicines in the shop, like the catalogue and Stock & batches
            // (not batches: one medicine can have several).
            'items': (data['medicineCount'] as num?)?.toInt() ??
                {for (final raw in items) if (raw is Map) raw['productId'] ?? raw['medicineName']}.length,
            'lowStock': lowStock,
            'expiringSoon': expiringSoon,
            'totalPaid': totalPaid.round(),
            'udhaarCollected': udhaarCollected.round(),
            'outstandingUdhaar': outstandingUdhaar.round(),
          };
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = tr('ownerStatsError'));
      }
      debugPrint('Failed to load owner stats: $error');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _exportShopsReport(bool asPdf) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      // The server sends at most 50 shops at a time.
      final shops = <dynamic>[];
      for (var page = 1; ; page++) {
        final response = await http
            .get(
              Uri.parse('$_apiBaseUrl/api/admin/shops?page=$page&pageSize=50'),
              headers: ApiSession.headers,
            )
            .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) {
          throw Exception('Could not fetch shops for report');
        }
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final items = data['items'] as List<dynamic>? ?? [];
        shops.addAll(items);
        if (items.length < 50) break;
      }
      final rows = <List<String>>[
        for (final raw in shops)
          [
            (raw as Map<String, dynamic>)['_id']?.toString() ?? '',
            raw['shopName']?.toString() ?? '',
            raw['status']?.toString() ?? '',
            raw['phoneE164']?.toString() ?? '',
            raw['createdAt']?.toString().substring(0, 10) ?? '',
          ],
      ];
      final headers = ['Shop ID', 'Name', 'Status', 'Phone', 'Created'];
      if (asPdf) {
        await ReportExporter.exportPdfWithMessenger(
          messenger,
          fileName: 'shops-report',
          title: tx('Shops Report (${shops.length} shops)'),
          headers: headers,
          rows: rows,
        );
      } else {
        await ReportExporter.exportExcelWithMessenger(
          messenger,
          fileName: 'shops-report',
          sheetName: 'Shops',
          headers: headers,
          rows: rows,
        );
      }
      if (mounted) AppToast.show(context, tr('reportBuilt'));
    } catch (error) {
      debugPrint('Export failed: $error');
      if (mounted) {
        AppToast.show(context, tr('reportFailed'), success: false);
      } else {
        messenger.showSnackBar(SnackBar(content: Text(tx(tr('reportFailed')))));
      }
    }
  }

  Future<void> _exportDatabaseJson() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/admin/export'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw Exception('Could not export the database');
      }
      await FileSaver.instance.saveFile(
        name: 'medishop-export',
        bytes: Uint8List.fromList(utf8.encode(response.body)),
        fileExtension: 'json',
        mimeType: MimeType.json,
      );
      if (mounted) AppToast.show(context, tr('reportBuilt'));
    } catch (error) {
      debugPrint('Database export failed: $error');
      messenger.showSnackBar(SnackBar(content: Text(tx(tr('reportFailed')))));
    }
  }

  /// [quiet] keeps what is on screen while loading, and if loading fails.
  Future<void> _loadDashboard({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/admin/stats'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) {
        throw Exception('Dashboard request failed');
      }
      final stats = jsonDecode(response.body) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _shopStats = stats;
          // Offline, these are saved numbers: show when they were fetched.
          _statsAt =
              DateTime.tryParse(response.headers['x-offline-cache'] ?? '') ??
              DateTime.now();
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && !quiet) {
        setState(() => _error = tr('dashboardLoadError'));
      }
      debugPrint('Failed to load dashboard: $error');
    } finally {
      if (mounted && !quiet) setState(() => _isLoading = false);
    }
  }

  Future<void> _signOut() async {
    // Leave at once; telling the server can finish in the background, so a
    // slow or unreachable server never makes Log out look stuck.
    final headers = Map<String, String>.from(ApiSession.headers);
    final hadSession = ApiSession.accessToken != null;
    ApiSession.clear();
    AppFlash.set(tr('loggedOut'));
    if (mounted) {
      Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
    }
    if (hadSession) {
      try {
        await http
            .post(Uri.parse('$_apiBaseUrl/api/auth/logout'), headers: headers)
            .timeout(const Duration(seconds: 5));
      } catch (error) {
        debugPrint('Sign out request failed: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isOwnerHome = widget.userRole == 'SHOP_OWNER';
    return AppShell(
      selectedTab: AppTab.home,
      hideBackButton: isOwnerHome,
      // Help & Support, bottom-right above the Customers tab, as in most apps.
      floatingActionButton: isOwnerHome
          ? FloatingActionButton(
              key: const Key('home_help'),
              heroTag: 'home_help',
              tooltip: tx('Help & Support'),
              backgroundColor: const Color(0xFF0B4F3A),
              foregroundColor: Colors.white,
              shape: const CircleBorder(),
              onPressed: _openSupport,
              child: Badge(
                key: const Key('home_help_badge'),
                isLabelVisible: _unreadTickets > 0,
                label: Text('$_unreadTickets'),
                backgroundColor: const Color(0xFFDC2626),
                offset: const Offset(10, -10),
                child: const Icon(Icons.support_agent_rounded, size: 28),
              ),
            )
          : null,
      onSignOut: _signOut,
      body: isOwnerHome
          ? _buildOwnerDashboard()
          : _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tx(_error!), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _loadDashboard,
                    icon: const Icon(Icons.refresh),
                    label: Text(tx(tr('retry'))),
                  ),
                ],
              ),
            )
          : _buildAdminDashboard(),
    );
  }

  Widget _buildOwnerDashboard() {
    // Needs-attention counts use the same grouping as the Stock health card.
    final now = DateTime.now();
    // Low stock counts medicines, like the Low stock page; expiring counts batches.
    final lowCount = StockHealthItem.lowStockMedicineCount(_ownerItems, now);
    // Expiring goes by date alone, like the Expiry page (Expired + Critical).
    final expiringCount = StockHealthItem.expiringBatchCount(_ownerItems, now);
    final stats = _ownerStats;
    return RefreshIndicator(
      onRefresh: _loadOwnerStats,
      child: ListView(
        // Extra bottom space so the floating Help button never covers the
        // last item.
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
        children: [
          Text(
            tx(_ownerShopName ?? widget.userName),
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          // Billing first: selling is what the counter does most.
          BillingCard(key: _billingKey),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              // Two square cards per row: the six stats take three rows.
              const gap = 12.0;
              // Floor so rounding never pushes the second card onto its own line.
              final cardWidth = ((constraints.maxWidth - gap) / 2).floorToDouble();
              final cards = [
                _buildStatCard(
                  tr('stockItems'),
                  stats['items']?.toString() ?? '-',
                  Icons.inventory_2_rounded,
                  const Color(0xFF0B4F3A),
                  square: true,
                ),
                _buildStatCard(
                  tr('lowStock'),
                  stats.isEmpty ? '-' : '$lowCount',
                  Icons.warning_rounded,
                  const Color(0xFFDC2626),
                  square: true,
                ),
                _buildStatCard(
                  tr('expiringSoon'),
                  stats.isEmpty ? '-' : '$expiringCount',
                  Icons.event_busy_rounded,
                  const Color(0xFFD97706),
                  square: true,
                ),
                _buildStatCard(
                  'Today Paid',
                  '₹${stats['totalPaid'] ?? '0'}',
                  Icons.payments_outlined,
                  const Color(0xFF0E7490),
                  square: true,
                ),
                _buildStatCard(
                  'Udhaar Collected',
                  '₹${stats['udhaarCollected'] ?? '0'}',
                  Icons.account_balance_wallet_outlined,
                  const Color(0xFF1F7A45),
                  square: true,
                ),
                _buildStatCard(
                  'Udhaar Due',
                  '₹${stats['outstandingUdhaar'] ?? '0'}',
                  Icons.handshake_outlined,
                  const Color(0xFFB86A00),
                  square: true,
                ),
              ];
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final card in cards)
                    SizedBox(width: cardWidth, child: card),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          TodayReportsCard(shopName: _ownerShopName),
          const SizedBox(height: 24),
          // One block: the stock graph and groups, then refills, special
          // orders and deliveries.
          NeedsAttentionSection(
            stock: StockHealthCard(
              embedded: true,
              items: _ownerItems,
              onAddStock: () async {
                await Navigator.of(context).pushNamed('/scan');
                _loadOwnerStats();
              },
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: OutlinedButton.icon(
              key: const Key('home_sales_reports'),
              onPressed: () => Navigator.of(context).pushNamed('/sales-hub'),
              icon: const Icon(Icons.analytics_outlined),
              label: Text(
                tx('Sales & Reports'),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF0B4F3A),
                side: const BorderSide(color: Color(0xFF0B4F3A)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdminDashboard() {
    final stats = _shopStats ?? {};
    return RefreshIndicator(
      onRefresh: () => _loadDashboard(quiet: true),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Shops waiting on support come first: they need an answer today.
          const SupportTicketsCard(),
          const SizedBox(height: 16),
          FilledButton.icon(
            // Home refreshes by itself when it is shown again.
            style: FilledButton.styleFrom(
              backgroundColor: BrandColors.header,
              foregroundColor: BrandColors.onHeader,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.of(context).pushNamed('/create-shop'),
            icon: const Icon(Icons.add),
            label: Text(tx(tr('addNewShop'))),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _adminTile(
                  tr('activeShops'),
                  stats['active']?.toString() ?? '0',
                  Icons.storefront_rounded,
                  const Color(0xFF059669),
                  'ACTIVE',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _adminTile(
                  tr('totalShops'),
                  stats['total']?.toString() ?? '0',
                  Icons.receipt_long_rounded,
                  const Color(0xFF0B4F3A),
                  'ALL',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _adminTile(
                  tr('pending'),
                  stats['pending']?.toString() ?? '0',
                  Icons.pending_actions_rounded,
                  const Color(0xFFD97706),
                  'PENDING',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _adminTile(
                  tr('suspended'),
                  stats['suspended']?.toString() ?? '0',
                  Icons.cancel_rounded,
                  const Color(0xFFDC2626),
                  'SUSPENDED',
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            tx(tr('shopStatusCharts')),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: BrandColors.heading,
            ),
          ),
          const SizedBox(height: 12),
          ShopStatusCharts(
            stats: stats,
            updatedAt: _statsAt,
            onOpenStatus: (status) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ShopListScreen(initialStatus: status),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            tx('Reports'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: BrandColors.heading,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _exportButton(
                  Icons.picture_as_pdf_rounded,
                  tr('exportPdf'),
                  () => _exportShopsReport(true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _exportButton(
                  Icons.table_view_rounded,
                  tr('exportExcel'),
                  () => _exportShopsReport(false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _exportButton(
            Icons.data_object_rounded,
            tr('exportJson'),
            _exportDatabaseJson,
          ),
          Card(
            color: const Color(0xFFE6F4F1),
            child: ListTile(
              key: const Key('admin_history_tile'),
              leading: const Icon(Icons.history_rounded, color: Color(0xFF0B4F3A)),
              title: Text(
                tx('Activity history'),
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(tx('Sign-ins, shop changes, bills and stock actions')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pushNamed('/admin-history'),
            ),
          ),
        ],
      ),
    );
  }

  /// Admin Home tile: the owner Home's square tile, opening that shop list.
  Widget _adminTile(
    String label,
    String value,
    IconData icon,
    Color color,
    String status,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ShopListScreen(initialStatus: status),
        ),
      ),
      child: _buildSquareStatCard(label, value, icon, color),
    );
  }

  /// White outlined button with the app's green, for the report downloads.
  Widget _exportButton(IconData icon, String label, VoidCallback onPressed) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        backgroundColor: BrandColors.surface,
        foregroundColor: BrandColors.header,
        minimumSize: const Size.fromHeight(46),
        side: const BorderSide(color: BrandColors.outlineStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: Icon(icon, size: 20),
      label: Text(
        tx(label),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      onPressed: onPressed,
    );
  }

  Widget _buildStatCard(
    String label,
    String value,
    IconData icon,
    Color color, {
    bool square = false,
  }) {
    if (square) return _buildSquareStatCard(label, value, icon, color);
    return Card(
      elevation: 0,
      color: color.withValues(alpha: 0.1),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tx(label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      tx(value),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Owner home tile (medium size): icon on top, the number and the label
  /// underneath. Its height comes from its content, not from its width, so
  /// the label never overflows on narrow phones or with larger text.
  Widget _buildSquareStatCard(
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: color.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(height: 14),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                tx(value),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              tx(label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
