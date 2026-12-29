import 'dart:async';

import '../../../../../l10n/catalog.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../../core/theme/brand_colors.dart';
import '../../../data/remote/tickets_api.dart';
import '../../../l10n/translations.dart';
import '../../sync/sync_strings.dart';
import '../../sync/widgets/common.dart';
import '../ticket_strings.dart';
import '../ticket_theme.dart';
import '../tickets_providers.dart';

/// Screen 7 — Support Ticket List (frames G1–G4).
class TicketsListScreen extends ConsumerStatefulWidget {
  const TicketsListScreen({super.key});

  @override
  ConsumerState<TicketsListScreen> createState() => _TicketsListScreenState();
}

class _TicketsListScreenState extends ConsumerState<TicketsListScreen> with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  late final TabController _tabs = TabController(length: 2, vsync: this)..addListener(() => setState(() {}));
  Timer? _debounce;

  bool get _closedTab => _tabs.index == 1;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      final q = ref.read(ticketQueryProvider);
      ref.read(ticketQueryProvider.notifier).set(q.copyWith(q: text));
    });
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(ticketQueryProvider);
    final list = ref.watch(ticketListProvider(query));
    final all = list.value?.tickets ?? const <TicketSummary>[];
    final closed = [for (final t in all) if (t.status == TicketStatus.closed) t];
    final active = [for (final t in all) if (t.status != TicketStatus.closed) t];

    return TicketTheme(
      child: AutoRefresh(
        onTick: () => ref.invalidate(ticketListProvider),
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else if (Navigator.of(context, rootNavigator: true).canPop()) {
                  Navigator.of(context, rootNavigator: true).pop();
                }
              },
            ),
            title: Text(tx(TicketStrings.supportTickets)),
            actions: [
              TextButton.icon(
                // Readable on the dark green header.
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).appBarTheme.foregroundColor),
                onPressed: () => context.push('/support/new'),
                icon: const Icon(Icons.add_rounded),
                label: Text(tx(TicketStrings.newTicketAction)),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: TextField(
                  controller: _search,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: TicketStrings.searchHint,
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: TicketStrings.clearSearch,
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              _search.clear();
                              _onSearch('');
                            },
                          ),
                  ),
                ),
              ),
              _Filters(query: query),
              _Tabs(controller: _tabs, active: active.length, closed: closed.length, loaded: list.hasValue),
              Expanded(
                child: list.when(
                  skipLoadingOnRefresh: true,
                  skipLoadingOnReload: true,
                  skipError: true, // a missed refresh keeps the list that is on screen
                  loading: () => ListView(
                    padding: const EdgeInsets.all(16),
                    children: List.generate(
                      4,
                      (_) => const Padding(padding: EdgeInsets.only(bottom: 12), child: SkeletonBox(height: 84)),
                    ),
                  ),
                  error: (_, _) => StateMessage(
                    icon: Icons.cloud_off_rounded,
                    title: TicketStrings.loadError,
                    body: TicketStrings.loadErrorBody,
                    actionLabel: SyncStrings.retry,
                    onAction: () => ref.invalidate(ticketListProvider(query)),
                  ),
                  data: (state) {
                    if (state.tickets.isEmpty && !query.isFiltered) {
                      return StateMessage(
                        icon: Icons.support_agent_rounded,
                        title: TicketStrings.emptyTitle,
                        body: TicketStrings.emptyBody,
                        actionLabel: TicketStrings.createTicket,
                        onAction: () => context.push('/support/new'),
                      );
                    }
                    if (state.tickets.isEmpty) {
                      return StateMessage(
                        icon: Icons.filter_alt_off_rounded,
                        title: TicketStrings.noMatchTitle,
                        body: TicketStrings.noMatchBody,
                        actionLabel: TicketStrings.clearFilters,
                        onAction: () {
                          _search.clear();
                          ref.read(ticketQueryProvider.notifier).clear();
                        },
                      );
                    }
                    final shown = _closedTab ? closed : active;
                    if (shown.isEmpty) {
                      return _closedTab
                          ? StateMessage(
                              icon: Icons.inventory_2_outlined,
                              title: tx('No closed tickets'),
                              body: tx('Tickets you or support close are kept here.'),
                            )
                          : StateMessage(
                              icon: Icons.task_alt_rounded,
                              title: tx('No open tickets'),
                              body: tx('Everything you reported has been closed. Create a ticket if something new comes up.'),
                              actionLabel: TicketStrings.createTicket,
                              onAction: () => context.push('/support/new'),
                            );
                    }
                    final more = state.nextCursor != null;
                    return RefreshIndicator(
                      onRefresh: () => ref.refresh(ticketListProvider(query).future),
                      child: ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        itemCount: shown.length + (more ? 1 : 0),
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          if (i == shown.length) {
                            return Center(
                              child: OutlinedButton(
                                onPressed: state.loadingMore
                                    ? null
                                    : () => ref.read(ticketListProvider(query).notifier).loadMore().catchError((_) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(content: Text(tx(TicketStrings.loadError))));
                                        }
                                      }),
                                child: Text(tx(state.loadingMore ? TicketStrings.loading : TicketStrings.loadMore)),
                              ),
                            );
                          }
                          return TicketCard(ticket: shown[i]);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Active · Closed, with how many tickets each holds.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.controller, required this.active, required this.closed, required this.loaded});

  final TabController controller;
  final int active;
  final int closed;
  final bool loaded;

  @override
  Widget build(BuildContext context) {
    String label(String name, int n) => loaded ? '${tx(name)} ($n)' : tx(name);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: BrandColors.outline)),
      ),
      child: TabBar(
        controller: controller,
        labelColor: BrandColors.header,
        unselectedLabelColor: BrandColors.muted,
        indicatorColor: BrandColors.header,
        indicatorWeight: 3,
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
        tabs: [
          Tab(key: const Key('tickets_tab_active'), text: label('Active', active)),
          Tab(key: const Key('tickets_tab_closed'), text: label('Closed', closed)),
        ],
      ),
    );
  }
}

class _Filters extends ConsumerWidget {
  const _Filters({required this.query});

  final TicketQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final set = ref.read(ticketQueryProvider.notifier).set;
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        children: [
          _FilterChip<TicketCategory>(
            label: TicketStrings.category,
            value: query.category,
            options: TicketCategory.values,
            optionLabel: TicketStrings.categoryName,
            onChanged: (v) => set(query.copyWith(category: () => v)),
          ),
          const SizedBox(width: 8),
          _FilterChip<TicketPriority>(
            label: TicketStrings.priority,
            value: query.priority,
            options: TicketPriority.values,
            optionLabel: TicketStrings.priorityLabel,
            onChanged: (v) => set(query.copyWith(priority: () => v)),
          ),
        ],
      ),
    );
  }
}

class _FilterChip<T> extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.value,
    required this.options,
    required this.optionLabel,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final List<T> options;
  final String Function(T) optionLabel;
  final ValueChanged<T?> onChanged;

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<(T?,)>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(tx(label), style: Theme.of(ctx).textTheme.titleMedium),
            ),
            RadioGroup<T?>(
              groupValue: value,
              onChanged: (v) => Navigator.pop(ctx, (v,)),
              child: Column(
                children: [
                  RadioListTile<T?>(value: null, title: Text(tx(TicketStrings.any))),
                  for (final o in options) RadioListTile<T?>(value: o, title: Text(tx(optionLabel(o)))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked.$1);
  }

  @override
  Widget build(BuildContext context) => FilterChip(
    label: Text(tx(value == null ? label : TicketStrings.filterValue(label, optionLabel(value as T)))),
    selected: value != null,
    showCheckmark: false,
    avatar: const Icon(Icons.arrow_drop_down_rounded, size: 18),
    onSelected: (_) => _pick(context),
  );
}

class TicketCard extends ConsumerWidget {
  const TicketCard({super.key, required this.ticket});

  final TicketSummary ticket;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final now = DateTime.now();
    final (statusBg, statusFg) = ticketStatusColors(ticket.status);
    final unread = ticket.unread;

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: TicketTheme.radius,
        side: BorderSide(color: unread ? BrandColors.primary : BrandColors.outline, width: unread ? 1.4 : 1),
      ),
      child: InkWell(
        onTap: () async {
          await context.push('/support/tickets/${ticket.id}');
          // Opening it marks support's replies as read.
          ref.invalidate(ticketListProvider);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${ticket.ticketNumber} · ${tx(TicketStrings.categoryName(ticket.category))}',
                      style: t.labelMedium?.copyWith(color: BrandColors.muted, fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    tx(TicketStrings.updated(ticket.updatedAt, now)),
                    style: t.labelSmall?.copyWith(
                      color: unread ? BrandColors.primary : BrandColors.muted,
                      fontWeight: unread ? FontWeight.w700 : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (unread) ...[
                    Container(
                      key: const Key('ticket_unread_dot'),
                      margin: const EdgeInsets.only(top: 6, right: 8),
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(color: BrandColors.primary, shape: BoxShape.circle),
                    ),
                  ],
                  Expanded(
                    child: Text(
                      tx(ticket.subject),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleSmall?.copyWith(
                        fontSize: 15.5,
                        color: BrandColors.ink,
                        fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // "Waiting for you" is support asking the shop to reply.
                  TicketPill(
                    text: tx(TicketStrings.statusLabel(ticket.status)),
                    bg: statusBg,
                    fg: statusFg,
                    icon: ticket.needsReply ? Icons.reply_rounded : null,
                  ),
                  if (unread)
                    TicketPill(
                      text: tx('New reply'),
                      bg: BrandColors.header,
                      fg: BrandColors.onHeader,
                      icon: Icons.mark_chat_unread_rounded,
                    ),
                  Text(
                    tx('{} priority').replaceFirst('{}', tx(TicketStrings.priorityLabel(ticket.priority))),
                    style: t.labelSmall?.copyWith(color: BrandColors.muted),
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
