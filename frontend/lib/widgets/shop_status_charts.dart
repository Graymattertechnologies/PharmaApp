import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../l10n/catalog.dart';

class _Status {
  const _Status(this.key, this.code, this.label, this.icon, this.color);
  final String key;
  final String code;
  final String label;
  final IconData icon;
  final Color color;
}

// Checked for colour-blind readers; each also carries an icon and its name.
const _statuses = [
  _Status('active', 'ACTIVE', 'Active', Icons.check_circle_rounded, Color(0xFF12805C)),
  _Status('pending', 'PENDING', 'Pending', Icons.schedule_rounded, Color(0xFFDE9A00)),
  _Status('suspended', 'SUSPENDED', 'Suspended', Icons.block_rounded, Color(0xFFC92A3A)),
];

const _ink = Color(0xFF1B2B26);
const _inkSoft = Color(0xFF5B6B66);
const _line = Color(0xFFE1E7E5);

/// Gap between axis lines: a whole number (there are no half shops) that gives
/// about four lines at any size.
@visibleForTesting
int shopAxisStep(int max) {
  var scale = 1;
  while (true) {
    for (final step in [1, 2, 5]) {
      if (max <= step * scale * 4) return step * scale;
    }
    scale *= 10;
  }
}

/// The Super Admin's shops by status: a ring for the share and columns for the
/// number. Tapping a status in either chart highlights it in both.
class ShopStatusCharts extends StatefulWidget {
  const ShopStatusCharts({
    super.key,
    required this.stats,
    required this.onOpenStatus,
    this.updatedAt,
  });

  /// `active`, `pending` and `suspended` counts from the server.
  final Map<String, dynamic> stats;
  final ValueChanged<String> onOpenStatus;
  final DateTime? updatedAt;

  @override
  State<ShopStatusCharts> createState() => _ShopStatusChartsState();
}

class _ShopStatusChartsState extends State<ShopStatusCharts> {
  // A tap stays; a mouse pointing at a status shows it meanwhile.
  int? _picked;
  int? _hovered;
  int? get _selected => _hovered ?? _picked;

  List<int> get _counts => [
    for (final s in _statuses) (widget.stats[s.key] as num?)?.toInt() ?? 0,
  ];

  String _percent(int count, int total) =>
      total == 0 ? '0%' : '${(count * 100 / total).round()}%';

  void _toggle(int? index) {
    if (index == null || index < 0 || index >= _statuses.length) return;
    setState(() => _picked = _picked == index ? null : index);
  }

  void _hover(int? index) {
    final next = index == null || index < 0 ? null : index;
    if (next != _hovered) setState(() => _hovered = next);
  }

  Color _color(int i) => _selected == null || _selected == i
      ? _statuses[i].color
      : _statuses[i].color.withValues(alpha: 0.3);

  @override
  Widget build(BuildContext context) {
    final counts = _counts;
    final total = counts.fold(0, (a, b) => a + b);
    final at = widget.updatedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          title: tx('Share of shops'),
          trailing: at == null
              ? null
              : tx('Updated ${TimeOfDay.fromDateTime(at).format(context)}'),
          child: Column(
            children: [
              SizedBox(height: 190, child: _ring(counts, total)),
              const SizedBox(height: 12),
              for (var i = 0; i < _statuses.length; i++) _row(i, counts[i], total),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _card(
          title: tx('Number of shops'),
          child: SizedBox(height: 220, child: _columns(counts, total)),
        ),
      ],
    );
  }

  Widget _card({required String title, String? trailing, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _ink),
                ),
              ),
              if (trailing != null)
                Text(
                  trailing,
                  key: const Key('shop_charts_updated'),
                  style: const TextStyle(fontSize: 11, color: _inkSoft),
                ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }

  Widget _ring(List<int> counts, int total) {
    final picked = _selected;
    final shown = [for (var i = 0; i < counts.length; i++) if (counts[i] > 0) i];
    return Stack(
      alignment: Alignment.center,
      children: [
        PieChart(
          PieChartData(
            startDegreeOffset: -90,
            centerSpaceRadius: 64,
            sectionsSpace: shown.length > 1 ? 2 : 0,
            pieTouchData: PieTouchData(
              enabled: total > 0,
              mouseCursorResolver: (_, r) => (r?.touchedSection?.touchedSectionIndex ?? -1) >= 0
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              touchCallback: (event, response) {
                final at = response?.touchedSection?.touchedSectionIndex ?? -1;
                final index = at >= 0 && at < shown.length ? shown[at] : null;
                if (event is FlPointerHoverEvent) _hover(index);
                if (event is FlPointerExitEvent) _hover(null);
                if (event is FlTapUpEvent) _toggle(index);
              },
            ),
            sections: [
              if (total == 0)
                PieChartSectionData(value: 1, color: _line, radius: 22, showTitle: false),
              for (final i in shown)
                PieChartSectionData(
                  value: counts[i].toDouble(),
                  color: _color(i),
                  radius: picked == i ? 27 : 22,
                  showTitle: false,
                ),
            ],
          ),
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
        ),
        IgnorePointer(
          child: SizedBox(
            width: 108,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  child: Text(
                    picked == null ? '$total' : _percent(counts[picked], total),
                    key: const Key('shop_charts_center'),
                    style: const TextStyle(fontSize: 32, height: 1.1, fontWeight: FontWeight.w700, color: _ink),
                  ),
                ),
                Text(
                  total == 0
                      ? tx('No shops yet')
                      : tx(picked == null ? 'Total shops' : _statuses[picked].label),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: _inkSoft),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Legend, exact numbers and the way to the shops themselves.
  Widget _row(int i, int count, int total) {
    final status = _statuses[i];
    return InkWell(
      key: Key('shop_status_${status.key}'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => widget.onOpenStatus(status.code),
      onHover: (over) => _hover(over ? i : null),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: _selected == i ? status.color.withValues(alpha: 0.08) : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(status.icon, size: 18, color: status.color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                tx(status.label),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: _ink),
              ),
            ),
            Text(
              '$count',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _ink),
            ),
            SizedBox(
              width: 48,
              child: Text(
                _percent(count, total),
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: 12, color: _inkSoft),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, size: 18, color: _inkSoft),
          ],
        ),
      ),
    );
  }

  Widget _columns(List<int> counts, int total) {
    final top = counts.reduce(math.max);
    final step = shopAxisStep(top);
    // One step of room above the tallest column, for its number.
    final maxY = ((top ~/ step) + 1) * step;
    const axis = TextStyle(fontSize: 11, color: _inkSoft);
    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        minY: 0,
        maxY: maxY.toDouble(),
        barTouchData: BarTouchData(
          handleBuiltInTouches: false,
          touchExtraThreshold: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          allowTouchBarBackDraw: true,
          mouseCursorResolver: (_, r) =>
              r?.spot == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
          touchCallback: (event, response) {
            final index = response?.spot?.touchedBarGroupIndex;
            if (event is FlPointerHoverEvent) _hover(index);
            if (event is FlPointerExitEvent) _hover(null);
            if (event is FlTapUpEvent) _toggle(index);
          },
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => Colors.transparent,
            tooltipPadding: EdgeInsets.zero,
            tooltipMargin: 4,
            getTooltipItem: (group, _, _, _) => BarTooltipItem(
              _selected == group.x
                  ? '${counts[group.x]} (${_percent(counts[group.x], total)})'
                  : '${counts[group.x]}',
              const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _ink),
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < counts.length; i++)
            BarChartGroupData(
              x: i,
              showingTooltipIndicators: const [0],
              barRods: [
                BarChartRodData(
                  toY: counts[i].toDouble(),
                  color: _color(i),
                  width: 24,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                ),
              ],
            ),
        ],
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: step.toDouble(),
              reservedSize: 14.0 + 7 * '$maxY'.length,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                child: Text('${value.round()}', maxLines: 1, softWrap: false, style: axis),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                child: SizedBox(
                  width: 84,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tx(_statuses[value.toInt()].label),
                      style: axis.copyWith(fontSize: 12, color: _ink),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step.toDouble(),
          getDrawingHorizontalLine: (_) => const FlLine(color: _line, strokeWidth: 1),
        ),
        borderData: FlBorderData(
          show: true,
          border: const Border(bottom: BorderSide(color: Color(0xFFB8C4C0))),
        ),
      ),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }
}
