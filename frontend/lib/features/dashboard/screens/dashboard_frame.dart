/// Shared frame for the three dashboard tabs (Member 11).
///
/// Colours come from the app palette ([BrandColors]) so the dashboard looks like
/// the rest of the app: dark green bars and buttons, slate text, white cards on a
/// light slate page. Inside the app the tabs live in [DashboardHome]'s green app
/// bar (see [DashboardHost]); shown on its own, each tab renders the full
/// [DashboardHeader].
library;

import 'package:flutter/material.dart';

import '../../../core/theme/brand_colors.dart';
import '../../../l10n/catalog.dart';

/// The three top-level tabs from the prototype frames.
enum DashboardTab { today, summary, purchases }

/// The signed-in shop's name, shown in the header instead of its id.
abstract final class DashboardShop {
  static String? name;
}

const Color ink = BrandColors.ink;
const Color secondary = BrandColors.body;
const Color muted = BrandColors.muted;
const Color hairline = BrandColors.outline;
const Color chipBg = BrandColors.neutralBg;
const Color paper = BrandColors.canvas;

/// Main buttons, the active tab and selected filters (the app's dark green).
const Color accent = BrandColors.header;

const String fontFamily = 'Roboto';

/// Marks the tab screens as shown inside [DashboardHome], whose app bar already
/// has the shop name and the tabs.
class DashboardHost extends InheritedWidget {
  const DashboardHost({super.key, required super.child});

  static bool isHosted(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashboardHost>() != null;

  @override
  bool updateShouldNotify(DashboardHost oldWidget) => false;
}

/// Store row + tab bar. The active tab gets the black underline (frames 08-11).
class DashboardHeader extends StatelessWidget {
  const DashboardHeader({
    super.key,
    required this.storeId,
    required this.statusPill,
    required this.active,
    required this.onTab,
  });

  final String storeId;
  final String statusPill;
  final DashboardTab active;
  final ValueChanged<DashboardTab> onTab;

  @override
  Widget build(BuildContext context) {
    if (DashboardHost.isHosted(context)) {
      // The app bar shows the shop and tabs; keep only the "Updated" time here.
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Align(
          alignment: Alignment.centerRight,
          child: Text(
            tx(statusPill.replaceFirst('● ', '')),
            style: const TextStyle(fontSize: 11, color: muted),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            if (Navigator.of(context).canPop()) ...<Widget>[
              IconButton(
                tooltip: tx('Back'),
                icon: const Icon(Icons.arrow_back, color: ink),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    tx((DashboardShop.name ?? '').trim().isNotEmpty ? DashboardShop.name! : storeId),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                  Text(
                    tx('Today & reports'),
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: hairline),
              ),
              child: Text(
                tx(statusPill),
                style: const TextStyle(fontSize: 11, color: secondary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 40,
          child: Row(
            children: <Widget>[
              for (final DashboardTab tab in DashboardTab.values) ...<Widget>[
                Expanded(
                  child: InkWell(
                    onTap: () => onTab(tab),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          tx(switch (tab) {
                            DashboardTab.today => 'Today',
                            DashboardTab.summary => 'Summary',
                            DashboardTab.purchases => 'Purchases',
                          }),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: tab == active
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: tab == active ? accent : muted,
                          ),
                        ),
                        Container(
                          height: 3,
                          color: tab == active ? accent : Colors.transparent,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: hairline),
      ],
    );
  }
}

/// Formats a time as a compact 12-hour label, e.g. "6:40 PM".
String formatTime(DateTime t) {
  final DateTime local = t.toLocal();
  final int hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final String mm = local.minute.toString().padLeft(2, '0');
  return '$hour12:$mm ${local.hour >= 12 ? 'PM' : 'AM'}';
}

/// Formats a date like the prototype: "Mon 12 Oct".
String formatDay(DateTime d) {
  const List<String> weekdays = <String>[
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun',
  ];
  const List<String> months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${weekdays[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
}

/// The frame-05 error card, reused by every tab.
class ErrorCard extends StatelessWidget {
  const ErrorCard({super.key, required this.title, required this.message, this.onRetry});

  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: muted),
      ),
      child: Column(
        children: <Widget>[
          Text(
            tx(title),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            tx(message),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: muted),
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(height: 16),
            SizedBox(
              height: 34,
              child: FilledButton(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(tx('Try again')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
