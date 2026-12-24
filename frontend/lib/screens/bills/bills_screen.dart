import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../api_session.dart';
import '../../core/theme/brand_colors.dart';
import '../../utils/money.dart';
import '../../widgets/app_shell.dart';
import 'bill_detail_screen.dart';
import '../../l10n/catalog.dart';

const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8000',
);

/// Which bills to show: the shop's day, or every bill.
enum BillsPeriod { today, all }

/// Billing (from PR #15, in the app's theme): every sale in one place.
///
/// Today's totals at the top, then the bills with search and a payment filter
/// (Paid, Part paid, Udhaar). Tapping a bill opens its detail, where pending
/// money is collected or a wrong payment reversed. "New bill" is always one
/// tap away at the bottom.
class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key, this.initialStatus});

  /// Open pre-filtered, e.g. 'CREDIT,PARTIAL' from Home's "To collect".
  final String? initialStatus;

  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  static const int _pageSize = 30;

  final TextEditingController _search = TextEditingController();
  Timer? _debounce;

  BillsPeriod _period = BillsPeriod.today;
  String? _status;
  final List<Map<String, dynamic>> _bills = [];
  Map<String, dynamic> _totals = const {};
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _status = widget.initialStatus;
    if (_status != null) _period = BillsPeriod.all;
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  static String todayKey() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)}';
  }

  Uri _uri(int offset) => Uri.parse('$_apiBaseUrl/api/bills').replace(
        queryParameters: {
          'limit': '$_pageSize',
          'offset': '$offset',
          if (_period == BillsPeriod.today) 'date': todayKey(),
          if (_status != null) 'status': _status!,
          if (_search.text.trim().isNotEmpty) 'search': _search.text.trim(),
        },
      );

  Future<void> _load({bool more = false}) async {
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
      }
    });
    try {
      var response = await http
          .get(_uri(more ? _bills.length : 0), headers: ApiSession.headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 401 && await ApiSession.refresh()) {
        response = await http
            .get(_uri(more ? _bills.length : 0), headers: ApiSession.headers)
            .timeout(const Duration(seconds: 15));
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw Exception(data['message'] ?? 'Could not load bills');
      }
      if (!mounted) return;
      setState(() {
        if (!more) _bills.clear();
        _bills.addAll([
          for (final raw in data['items'] as List<dynamic>? ?? const [])
            if (raw is Map<String, dynamic>) raw,
        ]);
        _totals = (data['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
        _total = (data['total'] as num?)?.toInt() ?? _bills.length;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _openBill(Map<String, dynamic> bill) async {
    // Made offline and not on the server yet: Sync status shows it.
    if (bill['pendingSync'] == true) {
      await Navigator.of(context).pushNamed('/offline-sync');
      if (mounted) _load();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BillDetailScreen(billId: bill['id'].toString()),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _newBill() async {
    await Navigator.of(context).pushNamed('/new-bill');
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      selectedTab: AppTab.none,
      showBack: true,
      body: Container(
        color: BrandColors.canvas,
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                  children: [
                    _heading(),
                    const SizedBox(height: 12),
                    _summary(),
                    const SizedBox(height: 12),
                    _filters(),
                    const SizedBox(height: 12),
                    ..._list(),
                  ],
                ),
              ),
            ),
            _bottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _heading() => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx('Bills'),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: BrandColors.heading,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  tx('Every sale, what was paid and what is still due'),
                  style: TextStyle(fontSize: 13, color: BrandColors.muted),
                ),
              ],
            ),
          ),
          SegmentedButton<BillsPeriod>(
            key: const Key('bills_period'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: BrandColors.header,
              selectedForegroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
            ),
            segments: [
              ButtonSegment(value: BillsPeriod.today, label: Text(tx('Today'))),
              ButtonSegment(value: BillsPeriod.all, label: Text(tx('All'))),
            ],
            selected: {_period},
            onSelectionChanged: (value) {
              setState(() => _period = value.first);
              _load();
            },
          ),
        ],
      );

  Widget _summary() {
    num value(String key) => (_totals[key] as num?) ?? 0;
    final cards = [
      _stat('Bills', '${_totals['count'] ?? (_loading ? '–' : 0)}',
          Icons.receipt_long_rounded, BrandColors.header),
      _stat('Sales', rupees(value('sales'), paise: false),
          Icons.trending_up_rounded, BrandColors.primary),
      _stat('Collected', rupees(value('collected'), paise: false),
          Icons.payments_rounded, BrandColors.success),
      _stat('To collect', rupees(value('due'), paise: false),
          Icons.hourglass_bottom_rounded,
          value('due') > 0 ? BrandColors.warning : BrandColors.muted,
          onTap: value('due') > 0
              ? () {
                  setState(() => _status = 'CREDIT,PARTIAL');
                  _load();
                }
              : null),
    ];
    Widget row(List<Widget> items) => Row(children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            items[i],
          ],
        ]);
    return LayoutBuilder(builder: (context, constraints) {
      // Four cards side by side get too narrow on a phone; use a 2 x 2 grid.
      if (constraints.maxWidth >= 520) return row(cards);
      return Column(children: [
        row(cards.sublist(0, 2)),
        const SizedBox(height: 8),
        row(cards.sublist(2)),
      ]);
    });
  }

  Widget _stat(String label, String value, IconData icon, Color color,
      {VoidCallback? onTap}) {
    return Expanded(
      child: Material(
        color: BrandColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BrandColors.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tx(value),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: color == BrandColors.muted ? BrandColors.ink : color,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tx(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: BrandColors.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filters() {
    Widget chip(String label, String? value) {
      final selected = _status == value;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          key: Key('bills_filter_${value ?? 'all'}'),
          label: Text(tx(label)),
          selected: selected,
          showCheckmark: false,
          selectedColor: BrandColors.primarySurface,
          backgroundColor: BrandColors.surface,
          side: BorderSide(
            color: selected ? BrandColors.primary : BrandColors.outline,
          ),
          labelStyle: TextStyle(
            fontWeight: FontWeight.w600,
            color: selected ? BrandColors.header : BrandColors.body,
          ),
          onSelected: (_) {
            setState(() => _status = value);
            _load();
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('bills_search'),
          controller: _search,
          onChanged: _onSearch,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tx('Search bill number, customer name or phone'),
            prefixIcon: const Icon(Icons.search_rounded),
            filled: true,
            fillColor: BrandColors.surface,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: BrandColors.outline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: BrandColors.outline),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              chip('All', null),
              chip('Paid', 'PAID'),
              chip('Part paid', 'PARTIAL'),
              chip('Udhaar', 'CREDIT'),
              chip('Anything due', 'CREDIT,PARTIAL'),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _list() {
    if (_loading && _bills.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return [
        _message(
          Icons.cloud_off_rounded,
          _error!,
          action: TextButton(onPressed: _load, child: Text(tx('Try again'))),
        ),
      ];
    }
    if (_bills.isEmpty) {
      return [
        _message(
          Icons.receipt_long_outlined,
          _period == BillsPeriod.today && _status == null && _search.text.isEmpty
              ? 'No bills yet today. Tap New bill to make the first sale.'
              : 'No bills match.',
        ),
      ];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 2),
        child: Text(
          '$_total bill${_total == 1 ? '' : 's'}',
          style: const TextStyle(fontSize: 12.5, color: BrandColors.muted),
        ),
      ),
      for (final bill in _bills) BillTile(bill: bill, onTap: () => _openBill(bill)),
      if (_bills.length < _total)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Center(
            child: _loadingMore
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(),
                  )
                : TextButton(
                    key: const Key('bills_load_more'),
                    onPressed: () => _load(more: true),
                    child: Text(tx('Show more (${_total - _bills.length} left)')),
                  ),
          ),
        ),
    ];
  }

  Widget _message(IconData icon, String text, {Widget? action}) => Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: BrandColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BrandColors.outline),
        ),
        child: Column(
          children: [
            Icon(icon, size: 40, color: BrandColors.outlineStrong),
            const SizedBox(height: 10),
            Text(tx(text),
                textAlign: TextAlign.center,
                style: const TextStyle(color: BrandColors.muted)),
            if (action != null) ...[const SizedBox(height: 6), action],
          ],
        ),
      );

  Widget _bottomBar() => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: const BoxDecoration(
          color: BrandColors.surface,
          border: Border(top: BorderSide(color: BrandColors.outline)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              key: const Key('bills_new_bill'),
              onPressed: _newBill,
              style: FilledButton.styleFrom(
                backgroundColor: BrandColors.header,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.add_rounded),
              label: Text(
                tx('New bill'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      );
}

/// Paid / Part paid / Udhaar badge used on bill rows and the detail screen.
class BillStatusBadge extends StatelessWidget {
  const BillStatusBadge({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = switch (status) {
      'PAID' => ('Paid', BrandColors.successBg, BrandColors.successFg),
      'PARTIAL' => ('Part paid', BrandColors.warningBg, BrandColors.warningFg),
      'CREDIT' => ('Udhaar', BrandColors.dangerBg, BrandColors.dangerFg),
      _ => (status, BrandColors.neutralBg, BrandColors.neutralFg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        tx(label),
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }
}

/// One bill in the list: who, when, how many medicines, total and due.
class BillTile extends StatelessWidget {
  const BillTile({super.key, required this.bill, required this.onTap});

  final Map<String, dynamic> bill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final items = bill['items'] as List<dynamic>? ?? const [];
    final total = (bill['total'] as num?) ?? 0;
    final due = (bill['dueAmount'] as num?) ?? 0;
    final created = DateTime.tryParse(bill['createdAt']?.toString() ?? '')?.toLocal();
    final names = [
      for (final item in items)
        if (item is Map) item['medicineName']?.toString() ?? '',
    ].where((name) => name.isNotEmpty).toList();
    return Card(
      key: Key('bill_${bill['id']}'),
      elevation: 0,
      color: BrandColors.surface,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BrandColors.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: BrandColors.primaryTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.receipt_rounded, color: BrandColors.header),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            tx(bill['customerName']?.toString() ?? 'Walk-in customer'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: BrandColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        BillStatusBadge(status: bill['paymentStatus']?.toString() ?? ''),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        bill['pendingSync'] == true
                            ? tx('Waiting to sync')
                            : bill['invoiceNumber']?.toString() ?? '',
                        if (created != null) tx(billTime(created)),
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12, color: BrandColors.muted),
                    ),
                    if (names.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        tx(names.length <= 2
                            ? names.join(', ')
                            : '${names.take(2).join(', ')} +${names.length - 2} more'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, color: BrandColors.body),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    tx(rupees(total)),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: BrandColors.ink,
                    ),
                  ),
                  if (due > 0)
                    Text(
                      tx('${rupees(due)} due'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: BrandColors.warningFg,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Today, 4:05 PM" / "3 Dec, 11:20 AM".
String billTime(DateTime when) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final now = DateTime.now();
  final hour = when.hour % 12 == 0 ? 12 : when.hour % 12;
  final time = '$hour:${when.minute.toString().padLeft(2, '0')} ${when.hour < 12 ? 'AM' : 'PM'}';
  final sameDay = when.year == now.year && when.month == now.month && when.day == now.day;
  if (sameDay) return tx('Today, $time');
  final year = when.year == now.year ? '' : ' ${when.year}';
  return '${when.day} ${months[when.month - 1]}$year, $time';
}
