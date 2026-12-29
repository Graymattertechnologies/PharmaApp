import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/theme.dart';
import '../../../core/theme/brand_colors.dart';
import '../data/remote/api_client.dart';
import '../data/remote/tickets_api.dart';
import '../features/sync/widgets/common.dart';
import '../features/tickets/ticket_strings.dart';
import '../features/tickets/ticket_theme.dart';
import 'admin_api.dart';
import 'admin_providers.dart';
import 'admin_ticket_view.dart';
import '../../../l10n/catalog.dart';

const _wide = 1100.0;
const _medium = 760.0;

/// Support console layout. Wide screens show the views, the queue and the
/// ticket side by side; a phone shows the queue or the ticket.
class AdminShell extends ConsumerWidget {
  const AdminShell({super.key, this.selectedId});

  final String? selectedId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final light = Theme.of(context).brightness == Brightness.light;
    void refresh() {
      ref.invalidate(queueProvider);
      ref.invalidate(statsProvider);
      if (selectedId != null) ref.invalidate(adminTicketProvider(selectedId!));
    }

    // A shop wrote in while the console is open: say so, with a way to it.
    ref.listen(statsProvider, (prev, next) {
      final before = prev?.value?.counts[QueueView.needsReply];
      final now = next.value?.counts[QueueView.needsReply];
      if (before == null || now == null || now <= before) return;
      final fresh = now - before;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
          key: const Key('console_new_message'),
          behavior: SnackBarBehavior.floating,
          width: 380,
          duration: const Duration(seconds: 8),
          content: Row(
            children: [
              const Icon(Icons.mark_chat_unread_rounded, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Text(fresh == 1
                    ? tx('New message from a shop')
                    : tx('{} new messages from shops').replaceFirst('{}', '$fresh')),
              ),
            ],
          ),
          action: SnackBarAction(
            label: tx('View'),
            onPressed: () {
              ref.read(queueQueryProvider.notifier).set(ref.read(queueQueryProvider).copyWith(view: QueueView.needsReply));
              context.go('/');
            },
          ),
        ));
    });

    return TicketTheme(
      child: AutoRefresh(
      onTick: refresh,
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= _wide;
          final medium = c.maxWidth >= _medium;
          final queue = _QueuePane(selectedId: selectedId, compact: !medium);
          final detail = selectedId == null
              ? Center(
                  child: StateMessage(
                    icon: Icons.inbox_rounded,
                    title: tx('Select a ticket'),
                    body: 'Pick a ticket from the queue to see the full conversation.',
                  ),
                )
              : AdminTicketView(key: ValueKey(selectedId), ticketId: selectedId!, showBack: medium && !wide);

          return Scaffold(
            backgroundColor: light ? BrandColors.canvas : null,
            appBar: _TopBar(compact: !medium, selectedId: selectedId, onRefresh: refresh),
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (medium) const SizedBox(width: 232, child: _Sidebar()),
                if (medium) const VerticalDivider(width: 1),
                if (wide) ...[
                  SizedBox(width: 440, child: queue),
                  const VerticalDivider(width: 1),
                  Expanded(child: ColoredBox(color: Theme.of(context).colorScheme.surface, child: detail)),
                ] else
                  Expanded(
                    child: selectedId == null
                        ? queue
                        : ColoredBox(color: Theme.of(context).colorScheme.surface, child: detail),
                  ),
              ],
            ),
          );
        },
      ),
      ),
    );
  }
}

class _TopBar extends ConsumerWidget implements PreferredSizeWidget {
  const _TopBar({required this.compact, required this.selectedId, required this.onRefresh});

  final bool compact;
  final String? selectedId;
  final VoidCallback onRefresh;

  @override
  Size get preferredSize => const Size.fromHeight(BrandColors.headerHeight);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(adminDisplayNameProvider);
    final root = Navigator.of(context, rootNavigator: true);
    // On a phone the ticket takes the whole screen, so Back returns to the list.
    final onTicket = compact && selectedId != null;
    final title = onTicket
        ? ref.watch(adminTicketProvider(selectedId!)).value?.ticketNumber ?? 'Ticket'
        : 'Support tickets';
    return AppBar(
      leading: onTicket
          ? IconButton(
              tooltip: tx('Back to queue'),
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => context.go('/'),
            )
          : root.canPop()
          ? IconButton(
              tooltip: tx('Back'),
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => root.maybePop(),
            )
          : null,
      title: Text(tx(title), overflow: TextOverflow.ellipsis),
      actions: [
        if (!compact)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                const Icon(Icons.account_circle_outlined, size: 20),
                const SizedBox(width: 6),
                Text(tx(name)),
              ],
            ),
          ),
        IconButton(tooltip: tx('Refresh'), onPressed: onRefresh, icon: const Icon(Icons.refresh_rounded)),
      ],
    );
  }
}

const _viewIcons = {
  QueueView.needsReply: Icons.mark_chat_unread_rounded,
  QueueView.unassigned: Icons.person_off_rounded,
  QueueView.mine: Icons.assignment_ind_rounded,
  QueueView.open: Icons.inbox_rounded,
  QueueView.waitingUser: Icons.hourglass_top_rounded,
  QueueView.resolved: Icons.task_alt_rounded,
  QueueView.closed: Icons.archive_rounded,
  QueueView.all: Icons.all_inbox_rounded,
};

String _criticalText(int n) => '$n critical ticket${n == 1 ? '' : 's'} open';

class _Sidebar extends ConsumerWidget {
  const _Sidebar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(queueQueryProvider);
    final stats = ref.watch(statsProvider).value;
    final t = Theme.of(context).textTheme;
    final c = context.status;

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      children: [
        if (stats != null && stats.criticalOpen > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: StatusBanner(
              text: _criticalText(stats.criticalOpen),
              tone: BannerTone.error,
              icon: Icons.priority_high_rounded,
            ),
          ),
        for (final v in QueueView.values)
          ListTile(
            dense: true,
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
            selected: query.view == v,
            leading: Icon(_viewIcons[v]),
            title: Text(tx(v.label)),
            trailing: stats == null
                ? null
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: v == QueueView.needsReply && (stats.counts[v] ?? 0) > 0
                          ? c.warningBg
                          : Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('${stats.counts[v] ?? 0}', style: t.labelMedium),
                  ),
            onTap: () {
              ref.read(queueQueryProvider.notifier).set(query.copyWith(view: v));
              context.go('/');
            },
          ),
      ],
    );
  }
}

class _QueuePane extends ConsumerStatefulWidget {
  const _QueuePane({this.selectedId, required this.compact});

  final String? selectedId;

  /// A phone has no sidebar, so the views are offered above the list.
  final bool compact;

  @override
  ConsumerState<_QueuePane> createState() => _QueuePaneState();
}

class _QueuePaneState extends ConsumerState<_QueuePane> {
  late final _search = TextEditingController(text: ref.read(queueQueryProvider).q);
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _set(QueueQuery q) => ref.read(queueQueryProvider.notifier).set(q);

  void _onSearch(String text) {
    setState(() {}); // shows or hides the clear button
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _set(ref.read(queueQueryProvider).copyWith(q: text.trim())),
    );
  }

  void _clearFilters() {
    _debounce?.cancel();
    _search.clear();
    _set(QueueQuery(view: ref.read(queueQueryProvider).view, sort: ref.read(queueQueryProvider).sort));
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(queueQueryProvider);
    final page = ref.watch(queueProvider(query));
    final stats = ref.watch(statsProvider).value;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final filtered = query.q.isNotEmpty || query.priority != null || query.category != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: scheme.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.compact) ...[
                if (stats != null && stats.criticalOpen > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: StatusBanner(
                      text: _criticalText(stats.criticalOpen),
                      tone: BannerTone.error,
                      icon: Icons.priority_high_rounded,
                    ),
                  ),
                _ViewTiles(selected: query.view, stats: stats, onSelect: (v) => _set(query.copyWith(view: v))),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: TextField(
                  controller: _search,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: tx('Search ticket number, subject or shop'),
                    prefixIcon: const Icon(Icons.search_rounded),
                    border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: tx('Clear search'),
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              _search.clear();
                              _onSearch('');
                            },
                          ),
                  ),
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
                  children: [
                    if (widget.compact) ...[
                      _FilterMenu<QueueView>(
                        label: tx('View'),
                        active: !_ViewTiles.views.contains(query.view),
                        value: query.view,
                        items: {
                          for (final v in QueueView.values)
                            v: stats == null ? tx(v.label) : '${tx(v.label)} (${stats.counts[v] ?? 0})',
                        },
                        shown: tx(query.view.label),
                        onChanged: (v) => _set(query.copyWith(view: v)),
                      ),
                      const SizedBox(width: 8),
                    ],
                    _FilterMenu<TicketPriority?>(
                      label: tx('Priority'),
                      active: query.priority != null,
                      value: query.priority,
                      items: {null: tx('Any'), for (final p in TicketPriority.values) p: TicketStrings.priorityLabel(p)},
                      onChanged: (v) => _set(query.copyWith(priority: () => v)),
                    ),
                    const SizedBox(width: 8),
                    _FilterMenu<TicketCategory?>(
                      label: tx('Category'),
                      active: query.category != null,
                      value: query.category,
                      items: {null: tx('Any'), for (final c in TicketCategory.values) c: TicketStrings.categoryName(c)},
                      onChanged: (v) => _set(query.copyWith(category: () => v)),
                    ),
                    const SizedBox(width: 8),
                    _FilterMenu<QueueSort>(
                      label: tx('Sort'),
                      active: query.sort != QueueSort.priority,
                      value: query.sort,
                      items: {for (final s in QueueSort.values) s: tx(s.label)},
                      onChanged: (v) => _set(query.copyWith(sort: v)),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(tx(query.view.label), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (filtered)
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: _clearFilters,
                  child: Text(tx('Clear filters')),
                ),
            ],
          ),
        ),
        Expanded(
          child: page.when(
            skipLoadingOnRefresh: true,
            skipLoadingOnReload: true,
            skipError: true, // a missed refresh keeps the list that is on screen
            loading: () => ListView(
              padding: const EdgeInsets.all(16),
              children: List.generate(5, (_) => const Padding(padding: EdgeInsets.only(bottom: 10), child: SkeletonBox(height: 124))),
            ),
            error: (e, _) => SingleChildScrollView(
              child: StateMessage(
                icon: Icons.cloud_off_rounded,
                title: tx('Couldn\'t load tickets'),
                body: e is ApiException ? e.message : '$e',
                actionLabel: tx('Retry'),
                onAction: () => ref.invalidate(queueProvider(query)),
              ),
            ),
            data: (p) => p.rows.isEmpty ? _empty(query, stats, filtered) : _list(p, query),
          ),
        ),
      ],
    );
  }

  Widget _empty(QueueQuery query, QueueStats? stats, bool filtered) {
    final others = query.view != QueueView.all && (stats?.counts[QueueView.all] ?? 0) > 0;
    final caughtUp = query.view == QueueView.needsReply && !filtered;
    return SingleChildScrollView(
      child: StateMessage(
        icon: filtered ? Icons.filter_alt_off_rounded : Icons.task_alt_rounded,
        title: filtered ? tx('Nothing here') : caughtUp ? tx('All caught up') : tx('Nothing here'),
        body: filtered
            ? 'No tickets match these filters.'
            : caughtUp
            ? tx('No shop is waiting for your reply. New tickets appear here on their own.')
            : tx('No tickets in "${query.view.label}".'),
        actionLabel: filtered ? tx('Clear filters') : others ? tx('View all tickets') : null,
        onAction: filtered ? _clearFilters : () => _set(query.copyWith(view: QueueView.all)),
      ),
    );
  }

  Widget _list(QueuePage p, QueueQuery query) => Column(
    children: [
      Expanded(
        child: RefreshIndicator(
          onRefresh: () {
            ref.invalidate(statsProvider);
            return ref.refresh(queueProvider(query).future);
          },
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            itemCount: p.rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) => _TicketCard(row: p.rows[i], selected: p.rows[i].id == widget.selectedId),
          ),
        ),
      ),
      const Divider(height: 1),
      _Pager(page: p, onPage: (n) => _set(query.copyWith(page: n))),
    ],
  );
}

/// The four views used all day, with how many tickets each holds.
class _ViewTiles extends StatelessWidget {
  const _ViewTiles({required this.selected, required this.stats, required this.onSelect});

  static const views = [QueueView.needsReply, QueueView.open, QueueView.waitingUser, QueueView.resolved];

  final QueueView selected;
  final QueueStats? stats;
  final ValueChanged<QueueView> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final v in views) ...[
              if (v != views.first) const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  button: true,
                  selected: v == selected,
                  child: Material(
                    color: v == selected ? BrandColors.header : scheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: v == selected ? BrandColors.header : scheme.outlineVariant),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onSelect(v),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              stats == null ? '–' : '${stats!.counts[v] ?? 0}',
                              style: t.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                height: 1.1,
                                color: v == selected ? Colors.white : scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tx(v.label),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: t.labelSmall?.copyWith(
                                height: 1.2,
                                letterSpacing: 0,
                                color: v == selected ? Colors.white : scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A filter that is only as wide as its wording, so nothing is cut off.
class _FilterMenu<T> extends StatelessWidget {
  const _FilterMenu({
    required this.label,
    required this.active,
    required this.value,
    required this.items,
    required this.onChanged,
    this.shown,
  });

  final String label;
  final bool active;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  /// Wording on the button when it differs from the chosen menu line.
  final String? shown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = active ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    return PopupMenuButton<int>(
      tooltip: label,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final (i, e) in items.entries.indexed)
          CheckedPopupMenuItem(value: i, checked: e.key == value, child: Text(e.value)),
      ],
      // By position, because "Any" is null and a menu reports null as "dismissed".
      onSelected: (i) => onChanged(items.keys.elementAt(i)),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.only(left: 12, right: 6),
        decoration: BoxDecoration(
          color: active ? scheme.secondaryContainer : null,
          border: Border.all(color: active ? scheme.secondaryContainer : scheme.outlineVariant),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$label: ${shown ?? items[value] ?? ''}',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg),
            ),
            Icon(Icons.arrow_drop_down_rounded, color: fg),
          ],
        ),
      ),
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({required this.page, required this.onPage});

  final QueuePage page;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final from = (page.page - 1) * page.pageSize + 1;
    final to = (from + page.rows.length - 1);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Text('$from–$to of ${page.total}', style: Theme.of(context).textTheme.bodySmall),
          const Spacer(),
          IconButton(
            tooltip: tx('Previous page'),
            onPressed: page.page > 1 ? () => onPage(page.page - 1) : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          IconButton(
            tooltip: tx('Next page'),
            onPressed: page.page < page.pages ? () => onPage(page.page + 1) : null,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
    );
  }
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.row, required this.selected});

  final QueueRow row;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final c = context.status;
    final quiet = t.labelMedium?.copyWith(color: scheme.onSurfaceVariant);
    return Card(
      color: selected ? scheme.secondaryContainer : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go('/tickets/${row.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  PriorityDot(priority: row.priority),
                  const SizedBox(width: 8),
                  Text(TicketStrings.priorityLabel(row.priority), style: t.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(row.ticketNumber, style: quiet, overflow: TextOverflow.ellipsis)),
                  Icon(Icons.schedule_rounded, size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(tx(ago(row.lastActivityAt)), style: quiet),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                row.subject,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
              ),
              const SizedBox(height: 4),
              Text(
                '${row.shop.name ?? tx('Unknown shop')} · ${row.requesterName ?? tx('Shop user')} · ${TicketStrings.categoryName(row.category)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        StatusChip(status: row.status),
                        if (row.needsReply) _Pill(text: tx('Needs reply'), bg: c.warningBg, fg: c.warningFg),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.person_outline_rounded, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(row.assignee?.name ?? tx('Unassigned'), style: quiet, overflow: TextOverflow.ellipsis),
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

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.bg, required this.fg});

  final String text;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w600),
    ),
  );
}

/// "5m", "3h", "2d", or a date.
String ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inMinutes < 60) return '${d.inMinutes}m';
  if (d.inHours < 24) return '${d.inHours}h';
  if (d.inDays < 7) return '${d.inDays}d';
  return DateFormat('d MMM').format(t);
}

class PriorityDot extends StatelessWidget {
  const PriorityDot({super.key, required this.priority});

  final TicketPriority priority;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final color = switch (priority) {
      TicketPriority.critical => c.errorFg,
      TicketPriority.high => c.warningFg,
      TicketPriority.normal => c.syncingFg,
      TicketPriority.low => c.offlineFg.withValues(alpha: 0.5),
    };
    return Tooltip(
      message: TicketStrings.priorityLabel(priority),
      child: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});

  final TicketStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.status;
    final (bg, fg) = switch (status) {
      TicketStatus.open => (c.syncingBg, c.syncingFg),
      TicketStatus.inProgress => (c.syncingBg, c.syncingFg),
      TicketStatus.waitingForUser => (c.warningBg, c.warningFg),
      TicketStatus.resolved => (c.onlineBg, c.onlineFg),
      TicketStatus.closed => (c.offlineBg, c.offlineFg),
    };
    return _Pill(text: tx(adminStatusLabel(status)), bg: bg, fg: fg);
  }
}

/// Staff-facing status names ("Waiting for shop" instead of the shop's "Waiting for you").
String adminStatusLabel(TicketStatus s) => switch (s) {
  TicketStatus.open => 'Open',
  TicketStatus.inProgress => 'In progress',
  TicketStatus.waitingForUser => 'Waiting for shop',
  TicketStatus.resolved => 'Resolved',
  TicketStatus.closed => 'Closed',
};
