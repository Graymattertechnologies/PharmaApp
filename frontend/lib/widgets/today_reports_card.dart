import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/stock_store.dart';
import '../features/dashboard/screens/dashboard_frame.dart';
import '../l10n/catalog.dart';

const Color _green = Color(0xFF0B4F3A);

/// Home's door into the Today dashboard & reports (M11): today's task counts at a
/// glance and one tap to Today's tasks, the Daily summary or the Purchase register.
class TodayReportsCard extends StatefulWidget {
  const TodayReportsCard({super.key, this.shopName});

  /// Shown as the title of the dashboard screens.
  final String? shopName;

  @override
  State<TodayReportsCard> createState() => _TodayReportsCardState();
}

class _TodayReportsCardState extends State<TodayReportsCard> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  Map<String, dynamic>? _today;
  Map<String, dynamic>? _summary;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final base = '$_apiBaseUrl/api/v1/stores/${StockStore.id}/dashboard';
      final responses = await Future.wait([
        http.get(Uri.parse('$base/today'), headers: ApiSession.headers),
        http.get(Uri.parse('$base/reports/daily-summary'), headers: ApiSession.headers),
      ]);
      if (!mounted) return;
      Map<String, dynamic>? body(http.Response r) => r.statusCode == 200
          ? jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>
          : null;
      setState(() {
        _today = body(responses[0]);
        _summary = body(responses[1]);
        _failed = _today == null;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Opens one page: Today's tasks, the Daily summary or Purchases.
  Future<void> _open(DashboardTab tab) => _push('/today-dashboard', tab);

  /// Opens today at a glance (the card's heading).
  Future<void> _openOverview() => _push('/today-overview', null);

  Future<void> _push(String route, Object? arguments) async {
    DashboardShop.name = widget.shopName;
    await Navigator.of(context).pushNamed(route, arguments: arguments);
    if (mounted) _load(); // tasks marked done or snoozed change the counts
  }

  static String _rupees(num paise) {
    final whole = (paise / 100).round().toString();
    if (whole.length <= 3) return '₹$whole';
    final last3 = whole.substring(whole.length - 3);
    var rest = whole.substring(0, whole.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    return '₹${parts.join(',')},$last3';
  }

  int _int(Map? m, String key) => (m?[key] as num?)?.toInt() ?? 0;

  @override
  Widget build(BuildContext context) {
    final counts = _today?['counts'] as Map?;
    final urgent = _int(counts, 'urgent');
    final open = urgent + _int(counts, 'soon') + _int(counts, 'routine');
    final sales = _summary?['total_sales_paise'] as num?;
    final bought = _summary?['total_purchases_paise'] as num?;
    final ready = _today != null;

    return Container(
      key: const Key('home_today_reports'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8E4)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Heading: today at a glance (money, tasks, stock to watch).
          InkWell(
            key: const Key('home_open_overview'),
            borderRadius: BorderRadius.circular(10),
            onTap: _failed ? _load : _openOverview,
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _green.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.today_rounded, color: _green),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx('Today & reports'),
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tx(_loading && !ready
                            ? 'Loading today…'
                            : _failed
                                ? 'Could not load today. Tap to retry.'
                                : 'Money, tasks and stock for today'),
                        style: const TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.black38),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // One tile per page, each with its own figure.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _tile(
                  key: const Key('home_open_today'),
                  icon: Icons.checklist_rounded,
                  label: "Today's tasks",
                  value: ready ? '$open' : '—',
                  caption: !ready
                      ? 'open'
                      : open == 0
                          ? 'All caught up'
                          : urgent > 0
                              ? '$urgent urgent'
                              : 'open',
                  captionColor: urgent > 0 ? const Color(0xFFB42318) : null,
                  tab: DashboardTab.today,
                ),
                const SizedBox(width: 8),
                _tile(
                  key: const Key('home_open_summary'),
                  icon: Icons.summarize_outlined,
                  label: 'Daily summary',
                  value: sales == null ? '—' : _rupees(sales),
                  caption: 'sales today',
                  tab: DashboardTab.summary,
                ),
                const SizedBox(width: 8),
                _tile(
                  key: const Key('home_open_purchases'),
                  icon: Icons.receipt_long_outlined,
                  label: 'Purchases',
                  value: bought == null ? '—' : _rupees(bought),
                  caption: 'bought today',
                  tab: DashboardTab.purchases,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile({
    required Key key,
    required IconData icon,
    required String label,
    required String value,
    required String caption,
    required DashboardTab tab,
    Color? captionColor,
  }) =>
      Expanded(
        child: Material(
          color: const Color(0xFFF4F7F5),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(12),
            onTap: () => _open(tab),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: _green),
                  const SizedBox(height: 8),
                  Text(
                    tx(value),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    tx(caption),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: captionColor ?? Colors.black54,
                      fontWeight: captionColor != null ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                  const Spacer(),
                  const SizedBox(height: 8),
                  Text(
                    tx(label),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _green),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}