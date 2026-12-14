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
      final res = await http.get(
        Uri.parse('$_apiBaseUrl/api/v1/stores/${StockStore.id}/dashboard/today'),
        headers: ApiSession.headers,
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() => _today = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
      } else {
        setState(() => _failed = true);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(DashboardTab tab) async {
    DashboardShop.name = widget.shopName;
    await Navigator.of(context).pushNamed('/today-dashboard', arguments: tab);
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

  String get _headline {
    if (_loading && _today == null) return 'Loading today\'s tasks…';
    if (_failed || _today == null) return 'Could not load today\'s tasks. Tap to retry.';
    final counts = (_today!['counts'] as Map?) ?? const {};
    final urgent = (counts['urgent'] as num?)?.toInt() ?? 0;
    final soon = (counts['soon'] as num?)?.toInt() ?? 0;
    final routine = (counts['routine'] as num?)?.toInt() ?? 0;
    final done = (counts['done_today'] as num?)?.toInt() ?? 0;
    if (urgent + soon + routine == 0) {
      return done > 0 ? tx('All caught up — $done done today') : 'All caught up for today';
    }
    return [
      if (urgent > 0) tx('$urgent urgent'),
      if (soon > 0) tx('$soon soon'),
      if (routine > 0) tx('$routine routine'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final glance = (_today?['glance'] as Map?) ?? const {};
    final counts = (_today?['counts'] as Map?) ?? const {};
    final urgent = (counts['urgent'] as num?)?.toInt() ?? 0;
    return Container(
      key: const Key('home_today_reports'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8E4)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _failed ? _load : () => _open(DashboardTab.today),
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
                        tx(_headline),
                        style: TextStyle(
                          fontSize: 13,
                          color: urgent > 0 ? const Color(0xFFB42318) : Colors.black54,
                          fontWeight: urgent > 0 ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.black38),
              ],
            ),
          ),
          if (_today != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                _glance('Expiring ≤30 days',
                    _rupees((glance['expiring_30_days_value_paise'] as num?) ?? 0)),
                const SizedBox(width: 8),
                _glance('Below minimum', '${glance['items_below_minimum'] ?? 0}'),
                const SizedBox(width: 8),
                _glance('Udhaar to collect',
                    _rupees((glance['credit_to_collect_paise'] as num?) ?? 0)),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              _button(Icons.checklist_rounded, 'Today\'s tasks', DashboardTab.today,
                  const Key('home_open_today')),
              const SizedBox(width: 8),
              _button(Icons.summarize_outlined, 'Daily summary', DashboardTab.summary,
                  const Key('home_open_summary')),
              const SizedBox(width: 8),
              _button(Icons.receipt_long_outlined, 'Purchases', DashboardTab.purchases,
                  const Key('home_open_purchases')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _glance(String label, String value) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF4F7F5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tx(value), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(tx(label),
                  maxLines: 2,
                  style: const TextStyle(fontSize: 11, color: Colors.black54)),
            ],
          ),
        ),
      );

  Widget _button(IconData icon, String label, DashboardTab tab, Key key) => Expanded(
        child: OutlinedButton(
          key: key,
          onPressed: () => _open(tab),
          style: OutlinedButton.styleFrom(
            foregroundColor: _green,
            side: const BorderSide(color: Color(0xFFB9CEC4)),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(height: 4),
              Text(tx(label),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
}
