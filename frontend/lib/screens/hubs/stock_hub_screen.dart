import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../api_session.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/stock_health_card.dart';
import 'hub_widgets.dart';
import '../../l10n/catalog.dart';

/// Stock tab: "What do I have?" — catalogue, batches, alerts and stock count.
class StockHubScreen extends StatefulWidget {
  const StockHubScreen({super.key});

  @override
  State<StockHubScreen> createState() => _StockHubScreenState();
}

class _StockHubScreenState extends State<StockHubScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  int? _lowCount;
  int? _expiringCount;

  @override
  void initState() {
    super.initState();
    _loadCounts();
  }

  /// Counts for the Low stock and Expiring soon tiles, from the same stock
  /// list the Home page uses.
  Future<void> _loadCounts() async {
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/inventory/items'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final now = DateTime.now();
      final items = [
        for (final raw in data['items'] as List<dynamic>? ?? const [])
          if (raw is Map<String, dynamic>) StockHealthItem.fromJson(raw),
      ];
      // Same rules as the Low stock and Expiry pages.
      final low = StockHealthItem.lowStockMedicineCount(items, now);
      final expiring = StockHealthItem.expiringBatchCount(items, now);
      if (mounted) {
        setState(() {
          _lowCount = low;
          _expiringCount = expiring;
        });
      }
    } catch (error) {
      debugPrint('Could not load stock counts: $error');
    }
  }

  Future<void> _open(String route) async {
    await Navigator.of(context).pushNamed(route);
    _loadCounts();
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      selectedTab: AppTab.stock,
      hideBackButton: true,
      body: RefreshIndicator(
        onRefresh: _loadCounts,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            HubHeading(
              title: tx('Stock'),
              subtitle: tx('What you have, what is running low and what expires'),
            ),
            HubTile(
              key: const Key('stock_medicines'),
              icon: Icons.medication_rounded,
              title: tx('Medicines'),
              subtitle: tx('Catalogue, units and pack sizes'),
              color: const Color(0xFF0B4F3A),
              onTap: () => _open('/catalogue'),
            ),
            HubTile(
              key: const Key('stock_master_catalogue'),
              icon: Icons.library_books_rounded,
              title: tx('Master catalogue'),
              subtitle: tx('2.5 lakh medicines · search, barcode, add to your shop'),
              color: const Color(0xFF0F766E),
              onTap: () => _open('/master-catalogue'),
            ),
            HubTile(
              key: const Key('stock_batches'),
              icon: Icons.inventory_2_rounded,
              title: tx('Stock & batches'),
              subtitle: tx('Quantity per batch and stock history'),
              color: const Color(0xFF1D4ED8),
              onTap: () => _open('/inventory'),
            ),
            HubTile(
              key: const Key('stock_low'),
              icon: Icons.trending_down_rounded,
              title: tx('Low stock'),
              subtitle: tx('At or below the reorder level'),
              color: const Color(0xFFDC2626),
              count: _lowCount,
              onTap: () => _open('/low-stock'),
            ),
            HubTile(
              key: const Key('stock_expiring'),
              icon: Icons.event_busy_rounded,
              title: tx('Expiring soon'),
              subtitle: tx('Expired or expiring within 30 days'),
              color: const Color(0xFFD97706),
              count: _expiringCount,
              onTap: () => _open('/expiry'),
            ),
            HubTile(
              key: const Key('stock_count'),
              icon: Icons.fact_check_outlined,
              title: tx('Stock count'),
              subtitle: tx('Count sessions, reconciliation and disposing expired'),
              color: const Color(0xFF6D28D9),
              onTap: () => _open('/reconcile'),
            ),
          ],
        ),
      ),
    );
  }
}
