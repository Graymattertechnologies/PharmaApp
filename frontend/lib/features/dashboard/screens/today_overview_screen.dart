/// "Today & reports" overview: everything the owner checks about today on one
/// page — money in and out, tasks waiting, stock to watch — with links to
/// Today's tasks, the Daily summary and the Purchase register.
///
/// Each part loads on its own; a part that fails shows dashes, never zeros.
library;

import 'package:flutter/material.dart';

import '../../../core/theme/brand_colors.dart';
import '../../../data/api_client.dart';
import '../../../l10n/catalog.dart';
import 'dashboard_frame.dart';

class TodayOverviewScreen extends StatefulWidget {
  const TodayOverviewScreen({super.key, required this.storeId, this.apiClient});

  final String storeId;
  final ApiClient? apiClient;

  @override
  State<TodayOverviewScreen> createState() => _TodayOverviewScreenState();
}

class _TodayOverviewScreenState extends State<TodayOverviewScreen> {
  late final ApiClient _client = widget.apiClient ?? ApiClient();

  TodayResponse? _today;
  DailySummary? _summary;
  StockNow? _stock;
  bool _loading = true;
  DateTime? _updated;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<T?> _try<T>(Future<T> f) async {
    try {
      return await f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final results = await Future.wait<Object?>([
      _try(_client.fetchToday(widget.storeId)),
      _try(_client.fetchDailySummary(widget.storeId)),
      _try(_client.fetchStockNow(widget.storeId)),
    ]);
    if (!mounted) return;
    setState(() {
      _today = results[0] as TodayResponse?;
      _summary = results[1] as DailySummary?;
      _stock = results[2] as StockNow?;
      _loading = false;
      _updated = DateTime.now();
    });
  }

  Future<void> _open(DashboardTab tab) async {
    await Navigator.of(context).pushNamed('/today-dashboard', arguments: tab);
    if (mounted) _load(); // tasks done or snoozed change the counts
  }

  static String _money(int? paise) => paise == null ? '—' : formatRupees(paise);
  static String _count(int? n) => n == null ? '—' : '$n';

  @override
  Widget build(BuildContext context) {
    final String shop = (DashboardShop.name ?? '').trim();
    return Scaffold(
      backgroundColor: paper,
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(tx('Today & reports')),
            if (shop.isNotEmpty)
              Text(
                tx(shop),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: Colors.white70),
              ),
          ],
        ),
      ),
      body: _loading && _updated == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: <Widget>[
                  _dateLine(),
                  const SizedBox(height: 16),
                  _section('Money today', _moneyGrid()),
                  const SizedBox(height: 16),
                  _section('Tasks', _tasks(), action: ("Open today's tasks", () => _open(DashboardTab.today))),
                  const SizedBox(height: 16),
                  _section('Stock to watch', _stockGrid()),
                  const SizedBox(height: 16),
                  _section('Reports', _reports()),
                ],
              ),
            ),
    );
  }

  Widget _dateLine() {
    final DateTime now = DateTime.now();
    const List<String> days = <String>['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const List<String> months = <String>['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            tx('${days[now.weekday - 1]}, ${now.day} ${months[now.month - 1]}'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: ink),
          ),
        ),
        if (_updated != null)
          Text(tx('Updated ${formatTime(_updated!)}'), style: const TextStyle(fontSize: 11, color: muted)),
      ],
    );
  }

  Widget _section(String title, Widget child, {(String, VoidCallback)? action}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(tx(title), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: ink)),
              ),
              if (action != null)
                TextButton(
                  key: const Key('overview_open_tasks'),
                  onPressed: action.$2,
                  style: TextButton.styleFrom(foregroundColor: accent, visualDensity: VisualDensity.compact),
                  child: Text(tx(action.$1)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  /// Two columns of figure tiles.
  Widget _grid(List<(String, String, Color?)> cells) {
    Widget tile((String, String, Color?) c) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(color: chipBg, borderRadius: BorderRadius.circular(10)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  tx(c.$2),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.$3 ?? ink),
                ),
                const SizedBox(height: 2),
                Text(tx(c.$1), style: const TextStyle(fontSize: 12, color: secondary)),
              ],
            ),
          ),
        );
    return Column(
      children: <Widget>[
        for (int i = 0; i < cells.length; i += 2) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          // Both tiles in a row take the taller one's height, so a label that
          // wraps onto two lines doesn't leave its neighbour shorter.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                tile(cells[i]),
                const SizedBox(width: 8),
                if (i + 1 < cells.length) tile(cells[i + 1]) else const Expanded(child: SizedBox()),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _moneyGrid() {
    final DailySummary? s = _summary;
    return _grid(<(String, String, Color?)>[
      ('Sales', _money(s?.totalSalesPaise), null),
      ('Credit collected', _money(s?.udhaarCollectedPaise), null),
      ('Sold on credit', _money(s?.udhaarIssuedPaise), null),
      ('Purchases', _money(s?.totalPurchasesPaise), null),
      ('Credit to collect', _money(_today?.glance.creditToCollectPaise), BrandColors.warning),
      ('Expired stock written off', _money(s?.expiredStockValuePaise), null),
    ]);
  }

  Widget _tasks() {
    final Counts? c = _today?.counts;
    Widget chip(String label, int? n, Color bg, Color fg) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Column(
              children: <Widget>[
                Text(_count(n), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: fg)),
                Text(tx(label), style: TextStyle(fontSize: 12, color: fg)),
              ],
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            chip('Urgent', c?.urgent, BrandColors.danger, Colors.white),
            const SizedBox(width: 8),
            chip('Soon', c?.soon, BrandColors.warning, Colors.white),
            const SizedBox(width: 8),
            chip('Routine', c?.routine, BrandColors.successBg, BrandColors.successFg),
          ],
        ),
        if (c != null && (c.doneToday > 0 || c.snoozed > 0)) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            tx('${c.doneToday} done today · ${c.snoozed} snoozed'),
            style: const TextStyle(fontSize: 12, color: muted),
          ),
        ],
      ],
    );
  }

  Widget _stockGrid() {
    final StockNow? s = (_stock?.available ?? false) ? _stock : null;
    return _grid(<(String, String, Color?)>[
      ('Batches expiring in 30 days', _count(s?.expiring30), BrandColors.warning),
      ('Value expiring in 30 days', _money(s?.expiring30ValuePaise ?? _today?.glance.expiring30DaysValuePaise), null),
      ('Medicines below minimum', _count(s?.belowMinimum ?? _today?.glance.itemsBelowMinimum), BrandColors.danger),
      ('Out of stock', _count(s?.outOfStock), BrandColors.danger),
    ]);
  }

  Widget _reports() {
    Widget link(Key key, IconData icon, String title, String subtitle, DashboardTab tab) => InkWell(
          key: key,
          borderRadius: BorderRadius.circular(10),
          onTap: () => _open(tab),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(icon, color: accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(tx(title), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink)),
                      Text(tx(subtitle), style: const TextStyle(fontSize: 12, color: muted)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: muted),
              ],
            ),
          ),
        );
    return Column(
      children: <Widget>[
        link(const Key('overview_open_summary'), Icons.summarize_outlined, 'Daily summary',
            'Any day\'s figures and the last 7 days', DashboardTab.summary),
        const Divider(height: 1, color: hairline),
        link(const Key('overview_open_purchases'), Icons.receipt_long_outlined, 'Purchases',
            'Every confirmed supplier invoice', DashboardTab.purchases),
      ],
    );
  }
}
