import 'dart:convert';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../utils/report_exporter.dart';
import '../utils/responsive.dart';
import '../widgets/app_shell.dart';
import '../l10n/catalog.dart';

const Color _darkGreen = Color(0xFF0B4F3A);

/// A graph axis from 0 with 3 to 6 whole, even steps (1, 2 or 5 × 10, 100...)
/// that reaches [highest], so its top label is a round number like the others.
@visibleForTesting
({double top, double step}) niceAxis(double highest) {
  var step = 1.0;
  for (var size = 1.0; ; size *= 10) {
    for (final part in const [1, 2, 5]) {
      step = part * size;
      if (highest / step <= 5) {
        return (top: math.max(1, (highest / step).ceil()) * step, step: step);
      }
    }
  }
}

String _axisLabel(double value) => value.round().toString();

class SalesReportScreen extends StatefulWidget {
  const SalesReportScreen({super.key});

  @override
  State<SalesReportScreen> createState() => _SalesReportScreenState();
}

class _SalesReportScreenState extends State<SalesReportScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  bool _isLoading = true;
  String? _error;
  DateTime _date = DateTime.now();
  String _period = 'daily';
  Map<String, dynamic>? _report;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String get _dateParam =>
      '${_date.year.toString().padLeft(4, '0')}-'
      '${_date.month.toString().padLeft(2, '0')}-'
      '${_date.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/reports/overview').replace(
              queryParameters: {'date': _dateParam, 'period': _period},
            ),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('Could not load report (${response.statusCode})');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (mounted) setState(() => _report = data);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not load the report. Try again.');
      }
      debugPrint('Report load failed: $error');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() => _date = picked);
      await _load();
    }
  }

  Future<void> _exportPdf() async {
    final report = _report;
    if (report == null) return;
    final sales = report['sales'] as Map<String, dynamic>? ?? {};
    final inventory = report['inventory'] as Map<String, dynamic>? ?? {};
    final customers = report['customers'] as Map<String, dynamic>? ?? {};
    final top = report['topMedicines'] as List<dynamic>? ?? [];
    await ReportExporter.exportPdf(
      context,
      fileName: 'sales-report-$_dateParam',
      title: tx('Sales report · $_dateParam'),
      headers: const ['Metric', 'Value'],
      rows: [
        ['Revenue', '₹${(sales['revenue'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Bills', '${sales['bills'] ?? 0}'],
        ['Bill payments', '₹${(sales['billPaid'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Udhaar collected', '₹${(sales['udhaarCollected'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Total paid', '₹${(sales['paid'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Credit due', '₹${(sales['due'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Average bill', '₹${(sales['averageBill'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Stock items', '${inventory['items'] ?? 0}'],
        ['Low stock', '${inventory['lowStock'] ?? 0}'],
        ['Expiring in 30 days', '${inventory['expiring30'] ?? 0}'],
        ['Stock value', '₹${(inventory['stockValue'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ['Customers', '${customers['total'] ?? 0}'],
        ['Outstanding udhaar', '₹${(customers['outstanding'] as num?)?.toStringAsFixed(2) ?? '0.00'}'],
        ...top.map(
          (entry) => [
            '${entry['medicineName']} (sold)',
            '${entry['quantity']} units · ₹${(entry['revenue'] as num?)?.toStringAsFixed(2) ?? '0.00'}',
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      selectedTab: -1,
      showBack: true,
      showNewBillCta: false,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: _darkGreen))
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tx(_error!)),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(tx('Retry')),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _header(),
                  const SizedBox(height: 14),
                  _salesCards(),
                  const SizedBox(height: 16),
                  _trendCard(),
                  const SizedBox(height: 16),
                  _topMedicinesCard(),
                  const SizedBox(height: 16),
                  _stockAndCustomersCard(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Widget _header() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx('Sales & stock report'),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF13302B),
                    ),
                  ),
                  Text(
                    '${_period[0].toUpperCase()}${_period.substring(1)} summary, trends and udhaar',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_month_rounded, size: 18),
              label: Text(tx(_dateParam)),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: tx('Export PDF'),
              onPressed: _exportPdf,
              icon: const Icon(Icons.picture_as_pdf_rounded, color: _darkGreen),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'daily', label: Text(tx('Daily'))),
              ButtonSegment(value: 'weekly', label: Text(tx('Weekly'))),
              ButtonSegment(value: 'monthly', label: Text(tx('Monthly'))),
              ButtonSegment(value: 'yearly', label: Text(tx('Yearly'))),
            ],
            selected: {_period},
            onSelectionChanged: (selection) {
              setState(() => _period = selection.first);
              _load();
            },
          ),
        ),
      ],
    );
  }

  Widget _salesCards() {
    final sales = _report!['sales'] as Map<String, dynamic>? ?? {};
    final inventory = _report!['inventory'] as Map<String, dynamic>? ?? {};
    final cards = [
      ('Revenue', '₹${(sales['revenue'] as num?)?.toStringAsFixed(0) ?? '0'}', Icons.currency_rupee_rounded, _darkGreen),
      ('Total Paid', '₹${(sales['paid'] as num?)?.toStringAsFixed(0) ?? '0'}', Icons.payments_outlined, const Color(0xFF0E7490)),
      ('Udhaar Collected', '₹${(sales['udhaarCollected'] as num?)?.toStringAsFixed(0) ?? '0'}', Icons.account_balance_wallet_outlined, const Color(0xFF1F7A45)),
      ('Bills', '${sales['bills'] ?? 0}', Icons.receipt_long_rounded, const Color(0xFF1F7A45)),
      ('Credit due', '₹${(sales['due'] as num?)?.toStringAsFixed(0) ?? '0'}', Icons.handshake_outlined, const Color(0xFFB86A00)),
      ('Low stock', '${inventory['lowStock'] ?? 0}', Icons.warning_amber_rounded, const Color(0xFFB42318)),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = statColumns(constraints.maxWidth);
        return GridView.count(
          crossAxisCount: columns,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: columns == 1 ? 3.4 : (columns == 2 ? 2.4 : 2.0),
          children: [
        for (final card in cards)
          Container(
            padding: const EdgeInsets.all(12),
            // White card like the rest of the app; the colour stays on the icon.
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: card.$4.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(card.$3, color: card.$4, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx(card.$2),
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: card.$4,
                        ),
                      ),
                      Text(
                        tx(card.$1),
                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ],
        );
      },
    );
  }

  Widget _trendCard() {
    final days = (_report!['last7Days'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();
    final maxRevenue = days.fold<double>(
      1,
      (value, day) => ((day['revenue'] as num?)?.toDouble() ?? 0) > value
          ? (day['revenue'] as num).toDouble()
          : value,
    );
    final axis = niceAxis(maxRevenue);
    const labelStyle = TextStyle(fontSize: 11, color: Color(0xFF64748B));
    // As wide as the longest number on the axis.
    final widest = (TextPainter(
      text: TextSpan(text: _axisLabel(axis.top), style: labelStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout()).width;
    return _panel(
      title: tx('Last 7 days'),
      child: SizedBox(
        height: 190,
        child: BarChart(
          BarChartData(
            maxY: axis.top,
            barGroups: [
              for (var index = 0; index < days.length; index++)
                BarChartGroupData(
                  x: index,
                  barRods: [
                    BarChartRodData(
                      toY: (days[index]['revenue'] as num?)?.toDouble() ?? 0,
                      color: _darkGreen,
                      width: 22,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
            ],
            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: axis.step,
                  reservedSize: widest + 12,
                  getTitlesWidget: (value, meta) => SideTitleWidget(
                    meta: meta,
                    child: Text(_axisLabel(value), style: labelStyle, maxLines: 1, softWrap: false),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 26,
                  getTitlesWidget: (value, meta) {
                    final index = value.toInt();
                    if (index < 0 || index >= days.length) {
                      return const SizedBox.shrink();
                    }
                    final date = days[index]['date']?.toString() ?? '';
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        tx(date.length >= 10 ? date.substring(8) : date),
                        style: const TextStyle(fontSize: 10),
                      ),
                    );
                  },
                ),
              ),
              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            ),
            gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: axis.step),
            borderData: FlBorderData(show: false),
          ),
        ),
      ),
    );
  }

  Widget _topMedicinesCard() {
    final top = _report!['topMedicines'] as List<dynamic>? ?? [];
    return _panel(
      title: tx('Top medicines today'),
      child: top.isEmpty
          ? Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(tx('No sales recorded for this day.')),
            )
          : Column(
              children: [
                for (final raw in top)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tx(raw['medicineName']?.toString() ?? ''),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          '${raw['quantity']} sold',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          '₹${(raw['revenue'] as num?)?.toStringAsFixed(2) ?? '0.00'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _stockAndCustomersCard() {
    final inventory = _report!['inventory'] as Map<String, dynamic>? ?? {};
    final customers = _report!['customers'] as Map<String, dynamic>? ?? {};
    return _panel(
      title: tx('Stock & customers'),
      child: Column(
        children: [
          _kv('Stock value', '₹${(inventory['stockValue'] as num?)?.toStringAsFixed(2) ?? '0.00'}'),
          _kv('Expiring in 30 days', '${inventory['expiring30'] ?? 0}'),
          _kv('Expiring in 90 days', '${inventory['expiring90'] ?? 0}'),
          _kv('Customers', '${customers['total'] ?? 0}'),
          _kv('Customers with udhaar', '${customers['withDues'] ?? 0}'),
          _kv('Outstanding udhaar', '₹${(customers['outstanding'] as num?)?.toStringAsFixed(2) ?? '0.00'}'),
        ],
      ),
    );
  }

  Widget _kv(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(tx(label), style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)))),
          const SizedBox(width: 12),
          Flexible(
            child: Text(tx(value), textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _panel({required String title, required Widget child}) {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(title),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: Color(0xFF13302B),
              ),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}
