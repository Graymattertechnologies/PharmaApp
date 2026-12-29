import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/theme.dart';
import '../data/remote/api_client.dart';
import '../data/remote/tickets_api.dart';
import '../../../core/theme/brand_colors.dart';
import '../features/sync/widgets/common.dart';
import '../features/tickets/screens/ticket_detail_screen.dart' show TicketDayDivider, ticketDayLabel;
import '../features/tickets/ticket_strings.dart';
import '../features/tickets/tickets_providers.dart' show attachmentPickerProvider;
import 'admin_api.dart';
import 'admin_providers.dart';
import 'admin_shell.dart' show PriorityDot, StatusChip, adminStatusLabel;
import 'save_file.dart';
import '../../../l10n/catalog.dart';

final _when = DateFormat('d MMM, HH:mm');
final _clock = DateFormat('h:mm a');

/// Full ticket for support staff: conversation, internal notes, properties,
/// shop, related operation and every action needed to resolve it.
class AdminTicketView extends ConsumerWidget {
  const AdminTicketView({super.key, required this.ticketId, this.showBack = false});

  final String ticketId;
  final bool showBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(adminTicketProvider(ticketId));
    return async.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      skipError: true, // keeps the ticket, and a half-written reply, if one refresh fails
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => StateMessage(
        icon: Icons.error_outline_rounded,
        title: e is ApiHttpException && e.statusCode == 404 ? 'Ticket not found' : 'Couldn\'t load this ticket',
        body: e is ApiException ? e.message : '$e',
        actionLabel: tx('Retry'),
        onAction: () => ref.invalidate(adminTicketProvider(ticketId)),
      ),
      data: (t) => LayoutBuilder(builder: (context, c) {
        final twoColumn = c.maxWidth >= 780;
        final compact = !twoColumn;
        final side = _SidePanel(ticket: t);
        final main = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _Timeline(ticket: t, extra: twoColumn ? null : _DetailsFold(ticket: t, child: side), compact: compact)),
            if (!t.isClosed) _Composer(ticket: t, compact: compact) else const _ClosedNote(),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(ticket: t, showBack: showBack, compact: compact),
            const Divider(height: 1),
            Expanded(
              child: twoColumn
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: main),
                        const VerticalDivider(width: 1),
                        SizedBox(width: 300, child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: side)),
                      ],
                    )
                  : main,
            ),
          ],
        );
      }),
    );
  }
}

/// Floats bottom-left so it never covers the composer's Send button.
void _snack(BuildContext context, String text) {
  final width = Scaffold.maybeOf(context)?.context.size?.width ?? MediaQuery.sizeOf(context).width;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(tx(text)),
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(16, 0, width > 600 ? width - 376 : 16, 16),
    ));
}

/// Runs an action and reports API errors; a concurrent change reloads the ticket.
Future<bool> _run(BuildContext context, WidgetRef ref, String ticketId, Future<void> Function() action, {String? done}) async {
  try {
    await action();
    if (done != null && context.mounted) _snack(context, done);
    return true;
  } on ApiException catch (e) {
    if (e is ApiHttpException && e.code == 'TICKET_CHANGED') ref.invalidate(adminTicketProvider(ticketId));
    if (context.mounted) _snack(context, e.message);
    return false;
  }
}

// ───────────────────────────────────────────────────────────────────── header

class _Header extends ConsumerWidget {
  const _Header({required this.ticket, required this.showBack, this.compact = false});

  final AdminTicket ticket;
  final bool showBack;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final ctl = ref.read(adminTicketProvider(ticket.id).notifier);
    Text label(String text) => Text(tx(text), maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false);

    final actions = <Widget>[
      if (ticket.status == TicketStatus.open || ticket.status == TicketStatus.inProgress)
        OutlinedButton.icon(
          style: _actionStyle(compact),
          icon: const Icon(Icons.help_outline_rounded, size: 18),
          label: label('Ask shop for info'),
          onPressed: () => _run(context, ref, ticket.id, () => ctl.setStatus(TicketStatus.waitingForUser), done: 'Waiting for the shop to reply'),
        ),
      if (ticket.status == TicketStatus.waitingForUser)
        OutlinedButton.icon(
          style: _actionStyle(compact),
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: label('Mark in progress'),
          onPressed: () => _run(context, ref, ticket.id, () => ctl.setStatus(TicketStatus.inProgress)),
        ),
      if (ticket.status != TicketStatus.resolved && !ticket.isClosed)
        FilledButton.icon(
          style: _actionStyle(compact),
          icon: const Icon(Icons.task_alt_rounded, size: 18),
          label: label('Resolve'),
          onPressed: () => _resolve(context, ref),
        ),
      if (ticket.status == TicketStatus.resolved)
        OutlinedButton.icon(
          style: _actionStyle(compact),
          icon: const Icon(Icons.undo_rounded, size: 18),
          label: label('Reopen'),
          onPressed: () => _run(context, ref, ticket.id, () => ctl.setStatus(TicketStatus.inProgress), done: 'Ticket reopened'),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (showBack)
                IconButton(
                  tooltip: tx('Back to queue'),
                  onPressed: () => context.go('/'),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              PriorityDot(priority: ticket.priority),
              const SizedBox(width: 8),
              // On a phone the number is already in the top bar.
              compact
                  ? Text(TicketStrings.priorityLabel(ticket.priority), style: t.labelLarge)
                  : SelectableText(ticket.ticketNumber, style: t.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
              const SizedBox(width: 8),
              Flexible(child: StatusChip(status: ticket.status)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            ticket.subject,
            maxLines: compact ? 2 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
            style: (compact ? t.titleMedium : t.headlineSmall)?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '${ticket.shopName ?? tx('Unknown shop')} · ${ticket.requesterName ?? tx('Shop user')} · '
            '${TicketStrings.categoryName(ticket.category)} · ${tx('opened ${_when.format(ticket.createdAt)}')}',
            maxLines: compact ? 2 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
            style: (compact ? t.bodySmall : t.bodyMedium)?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (!ticket.isClosed) ...[
            const SizedBox(height: 12),
            if (compact)
              Row(
                children: [
                  // "Ask shop for info" needs more room than "Resolve".
                  for (final (i, a) in actions.indexed) ...[
                    Expanded(flex: i == 0 ? 3 : 2, child: a),
                    const SizedBox(width: 8),
                  ],
                  IconButton.outlined(
                    tooltip: tx('Close ticket'),
                    icon: const Icon(Icons.archive_outlined, size: 20),
                    onPressed: () => _close(context, ref),
                  ),
                ],
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ...actions,
                  TextButton.icon(
                    icon: const Icon(Icons.archive_outlined, size: 18),
                    label: Text(tx('Close')),
                    onPressed: () => _close(context, ref),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _resolve(BuildContext context, WidgetRef ref) async {
    final note = await showDialog<String>(context: context, builder: (_) => _ResolveDialog(ticket: ticket));
    if (note == null || !context.mounted) return;
    await _run(
      context,
      ref,
      ticket.id,
      () => ref.read(adminTicketProvider(ticket.id).notifier).setStatus(TicketStatus.resolved, note: note),
      done: tx('${ticket.ticketNumber} resolved. The shop has been shown your summary.'),
    );
  }

  Future<void> _close(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Close ${ticket.ticketNumber}?')),
        content: Text(tx('Closing is final. The shop can no longer reply and will need a new ticket for further help.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tx('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tx('Close ticket'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _run(context, ref, ticket.id, () => ref.read(adminTicketProvider(ticket.id).notifier).setStatus(TicketStatus.closed), done: 'Ticket closed');
  }
}

/// Two buttons share a phone's width, so they are a little tighter there.
ButtonStyle? _actionStyle(bool compact) => compact
    ? const ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, 44)),
        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
        textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      )
    : null;

/// The ticket's properties on a phone: one line that opens, so the conversation
/// is what shows first.
class _DetailsFold extends StatelessWidget {
  const _DetailsFold({required this.ticket, required this.child});

  final AdminTicket ticket;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      shape: const Border(),
      leading: const Icon(Icons.tune_rounded),
      title: Text(tx('Priority, assignee & shop details'), style: Theme.of(context).textTheme.titleSmall),
      subtitle: Text(
        '${TicketStrings.priorityLabel(ticket.priority)} · ${ticket.assignee?.name ?? tx('Unassigned')}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [child],
    ),
  );
}

class _ResolveDialog extends StatefulWidget {
  const _ResolveDialog({required this.ticket});

  final AdminTicket ticket;

  @override
  State<_ResolveDialog> createState() => _ResolveDialogState();
}

class _ResolveDialogState extends State<_ResolveDialog> {
  final _note = TextEditingController();
  bool _tried = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String? get _error => _note.text.trim().length < 5 ? 'Write a resolution summary (at least 5 characters).' : null;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tx('Resolve ${widget.ticket.ticketNumber}')),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tx('Explain what was wrong and what was done. The shop sees this summary on the ticket.')),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              autofocus: true,
              minLines: 3,
              maxLines: 6,
              maxLength: 2000,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: tx('e.g. Fixed the GST rounding; invoices now match the till.'),
                border: const OutlineInputBorder(),
                errorText: _tried ? _error : null,
              ),
            ),
            Text(
              tx('If the shop replies within 14 days, the ticket reopens automatically.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tx('Cancel'))),
        FilledButton(
          onPressed: () {
            setState(() => _tried = true);
            if (_error == null) Navigator.pop(context, _note.text.trim());
          },
          child: Text(tx('Resolve ticket')),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────── timeline

class _Timeline extends ConsumerStatefulWidget {
  const _Timeline({required this.ticket, this.extra, this.compact = false});

  final AdminTicket ticket;

  /// On narrow layouts the side panel is shown above the conversation.
  final Widget? extra;
  final bool compact;

  @override
  ConsumerState<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends ConsumerState<_Timeline> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _showNewest();
  }

  @override
  void didUpdateWidget(_Timeline old) {
    super.didUpdateWidget(old);
    if (widget.ticket.events.length > old.ticket.events.length) _showNewest();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The newest message is at the bottom, just above the reply box.
  void _showNewest() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  @override
  Widget build(BuildContext context) {
    final agents = {for (final a in ref.watch(agentsProvider).value ?? const <NamedRef>[]) a.id: a.name ?? 'Support'};
    final extra = widget.extra;
    // Oldest first, as in a chat, with a divider at each new day.
    final now = DateTime.now();
    final rows = <Widget>[];
    DateTime? lastDay;
    for (final e in widget.ticket.events) {
      final day = DateUtils.dateOnly(e.createdAt.toLocal());
      if (lastDay != day) {
        lastDay = day;
        rows.add(TicketDayDivider(label: ticketDayLabel(day, now)));
      }
      rows.add(_EventItem(event: e, ticket: widget.ticket, agents: agents));
    }
    // Not a lazy list: the end must be measured to jump to it.
    return ColoredBox(
      color: Theme.of(context).brightness == Brightness.light ? BrandColors.canvas : Colors.transparent,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: EdgeInsets.all(widget.compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (extra != null) ...[extra, const SizedBox(height: 12)],
            ...rows,
          ],
        ),
      ),
    );
  }
}

class _EventItem extends ConsumerWidget {
  const _EventItem({required this.event, required this.ticket, required this.agents});

  final AdminEvent event;
  final AdminTicket ticket;
  final Map<String, String> agents;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final c = context.status;
    final light = Theme.of(context).brightness == Brightness.light;
    final who = event.authorName ?? (event.bySupport ? 'Support' : 'Shop user');
    final time = _clock.format(event.createdAt.toLocal());

    Widget line(IconData icon, String text, {String? detail}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: light ? BrandColors.neutralBg : scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: light ? BrandColors.outline : scheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 14, color: light ? BrandColors.neutralFg : scheme.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '$text · $time',
                          textAlign: TextAlign.center,
                          style: t.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: light ? BrandColors.neutralFg : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (detail != null && detail.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  constraints: const BoxConstraints(maxWidth: 560),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: light ? BrandColors.successBg : scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(detail, style: t.bodyMedium?.copyWith(color: light ? BrandColors.successFg : null)),
                ),
            ],
          ),
        );

    switch (event.type) {
      case 'STATUS_CHANGE':
        return line(
          Icons.sync_alt_rounded,
          tx('$who changed status ${event.fromStatus == null ? '' : '${tx(adminStatusLabel(event.fromStatus!))} → '}${tx(adminStatusLabel(event.toStatus!))}'),
          detail: event.body,
        );
      case 'ASSIGNMENT':
        final to = event.meta?['to'] as String?;
        return line(Icons.assignment_ind_outlined, to == null ? tx('$who unassigned the ticket') : tx('$who assigned it to ${agents[to] ?? 'an agent'}'));
      case 'PRIORITY_CHANGE':
        final from = TicketPriority.parse(event.meta?['from'] as String? ?? 'NORMAL');
        final to = TicketPriority.parse(event.meta?['to'] as String? ?? 'NORMAL');
        return line(Icons.flag_outlined, tx('$who changed priority ${TicketStrings.priorityLabel(from)} → ${TicketStrings.priorityLabel(to)}'));
    }

    final note = event.type == 'NOTE';
    final fromShop = !event.bySupport;
    final body = event.type == 'CREATED' ? ticket.description : (event.body ?? '');
    // Shop on the left in white; support on the right in green; notes in amber.
    final (bg, border) = note
        ? (c.warningBg, c.warningFg.withValues(alpha: 0.4))
        : fromShop
            ? (light ? BrandColors.surface : scheme.surfaceContainerHigh, light ? BrandColors.outline : Colors.transparent)
            : (light ? BrandColors.primarySurface : scheme.primaryContainer, Colors.transparent);
    final files = ticket.attachments.where((a) => event.attachmentIds.contains(a.id)).toList();
    final shop = ticket.shopName;
    final name = note
        ? 'Internal note · $who'
        : event.type == 'CREATED'
            ? 'Opened by $who${shop == null ? '' : ' · $shop'}'
            : fromShop && shop != null
                ? '$who · $shop'
                : who;
    const tail = Radius.circular(4);
    const round = Radius.circular(14);

    final bubble = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: border),
          borderRadius: BorderRadius.only(
            topLeft: fromShop ? tail : round,
            topRight: fromShop ? round : tail,
            bottomLeft: round,
            bottomRight: round,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (note) ...[Icon(Icons.lock_outline_rounded, size: 14, color: c.warningFg), const SizedBox(width: 4)],
                Flexible(
                  child: Text(
                    name,
                    style: t.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: note ? c.warningFg : (light ? (fromShop ? BrandColors.primary : BrandColors.header) : null),
                    ),
                  ),
                ),
              ],
            ),
            // A photo or PDF can be sent without words.
            if (body.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              SelectableText(body, style: t.bodyMedium?.copyWith(color: light ? BrandColors.ink : null)),
            ],
            if (files.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final f in files) _AttachmentChip(ticketId: ticket.id, file: f)]),
            ],
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: Text(time, style: t.labelSmall?.copyWith(color: light ? BrandColors.muted : scheme.onSurfaceVariant)),
            ),
          ],
        ),
      ),
    );

    final avatar = CircleAvatar(
      radius: 15,
      backgroundColor: fromShop ? BrandColors.primaryTint : BrandColors.header,
      child: Icon(
        fromShop ? Icons.storefront_rounded : Icons.support_agent_rounded,
        size: 16,
        color: fromShop ? BrandColors.primary : BrandColors.onHeader,
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: fromShop ? MainAxisAlignment.start : MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (fromShop) ...[avatar, const SizedBox(width: 8)],
          Flexible(child: bubble),
          if (!fromShop) ...[const SizedBox(width: 8), avatar],
        ],
      ),
    );
  }
}

class _AttachmentChip extends ConsumerWidget {
  const _AttachmentChip({required this.ticketId, required this.file});

  final String ticketId;
  final TicketAttachment file;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ActionChip(
        avatar: const Icon(Icons.download_rounded, size: 16),
        label: Text('${file.fileName} · ${TicketStrings.fileSize(file.size)}'),
        onPressed: () async {
          try {
            final bytes = await ref.read(adminApiProvider).download(ticketId, file.id);
            final saved = await saveFile(bytes, file.fileName, file.contentType);
            if (!saved && context.mounted) _snack(context, 'Downloads are available in the web console.');
          } on ApiException catch (e) {
            if (context.mounted) _snack(context, e.message);
          }
        },
      );
}

class _ClosedNote extends StatelessWidget {
  const _ClosedNote();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        color: context.status.offlineBg,
        child: Text(tx('This ticket is closed. The conversation is kept for the audit trail.'),
            style: TextStyle(color: context.status.offlineFg)),
      );
}

// ─────────────────────────────────────────────────────────────────── composer

class _Composer extends ConsumerStatefulWidget {
  const _Composer({required this.ticket, this.compact = false});

  final AdminTicket ticket;
  final bool compact;

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final _text = TextEditingController();
  bool _internal = false;
  bool _sending = false;
  String _requestId = AdminTicketController.newRequestId();
  final _files = <TicketAttachment>[];
  bool _uploading = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _attach() async {
    final picked = await ref.read(attachmentPickerProvider).pick();
    if (picked == null) return;
    setState(() => _uploading = true);
    try {
      final f = await ref.read(adminTicketProvider(widget.ticket.id).notifier).upload(picked.bytes, picked.name);
      setState(() => _files.add(f));
    } on ApiException catch (e) {
      if (mounted) _snack(context, e.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    setState(() => _sending = true);
    final ok = await _run(
      context,
      ref,
      widget.ticket.id,
      () => ref.read(adminTicketProvider(widget.ticket.id).notifier).reply(
            body,
            requestId: _requestId,
            internal: _internal,
            attachmentIds: [for (final f in _files) f.id],
          ),
      // No snackbar: the message appears in the timeline, and a snackbar would cover the composer.
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) {
        _text.clear();
        _files.clear();
        _requestId = AdminTicketController.newRequestId(); // keep the id on failure so a retry can't double-post
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final c = context.status;
    final compact = widget.compact;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send, const SingleActivator(LogicalKeyboardKey.enter, control: true): _send},
      child: Container(
        padding: compact ? const EdgeInsets.fromLTRB(12, 8, 12, 8) : const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: BoxDecoration(
          color: _internal ? c.warningBg.withValues(alpha: 0.5) : scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: compact ? 8 : 12,
              runSpacing: compact ? 4 : 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: compact
                      ? ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
                          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
                          textStyle: WidgetStatePropertyAll(t.labelMedium),
                        )
                      : null,
                  segments: [
                    ButtonSegment(value: false, icon: Icon(Icons.reply_rounded, size: compact ? 16 : 18), label: Text(tx('Reply to shop'))),
                    ButtonSegment(value: true, icon: Icon(Icons.lock_outline_rounded, size: compact ? 16 : 18), label: Text(tx('Internal note'))),
                  ],
                  selected: {_internal},
                  onSelectionChanged: (s) => setState(() => _internal = s.first),
                ),
                if (_internal)
                  Text(tx('Only support staff can see notes'), style: t.bodySmall?.copyWith(color: c.warningFg)),
              ],
            ),
            SizedBox(height: compact ? 4 : 8),
            TextField(
              controller: _text,
              minLines: compact ? 1 : 2,
              maxLines: compact ? 3 : 8,
              maxLength: 5000,
              enabled: !_sending,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: compact,
                hintText: tx(_internal ? 'Add a note for the support team…' : 'Write a reply to the shop…'),
                border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
                counterText: '',
              ),
            ),
            SizedBox(height: compact ? 4 : 8),
            Row(
              children: [
                IconButton(
                  tooltip: tx('Attach file (PDF, JPG, PNG · max 10 MB)'),
                  onPressed: _uploading || _files.length >= 3 ? null : _attach,
                  icon: _uploading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file_rounded),
                ),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final f in _files)
                        InputChip(label: Text(tx(f.fileName)), onDeleted: () => setState(() => _files.remove(f))),
                    ],
                  ),
                ),
                Flexible(
                  flex: 3,
                  child: FilledButton.icon(
                  onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
                  style: compact ? const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 44))) : null,
                  icon: Icon(_internal ? Icons.note_add_outlined : Icons.send_rounded, size: compact ? 16 : 18),
                  label: Text(
                      tx(_sending ? 'Sending…' : _internal ? 'Add note' : 'Send reply'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────────────────────────────────────────── side panel

class _SidePanel extends ConsumerWidget {
  const _SidePanel({required this.ticket});

  final AdminTicket ticket;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PropertiesCard(ticket: ticket),
        const SizedBox(height: 12),
        _Card(
          title: tx('Shop & requester'),
          children: [
            _kv(context, 'Shop', ticket.shopName ?? '—'),
            _kv(context, 'Shop status', ticket.shopStatus ?? '—'),
            _kv(context, 'Requester', ticket.requesterName ?? '—'),
            _kv(context, 'Role', ticket.requesterRole ?? '—'),
            _kv(context, 'Opened', _when.format(ticket.createdAt)),
            if (ticket.resolvedAt != null) _kv(context, 'Resolved', _when.format(ticket.resolvedAt!)),
          ],
        ),
        if (ticket.relatedOperation != null) ...[
          const SizedBox(height: 12),
          _OperationCard(op: ticket.relatedOperation!),
        ],
        if (ticket.attachments.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Card(
            title: tx('Attachments'),
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final a in ticket.attachments) _AttachmentChip(ticketId: ticket.id, file: a)],
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _PropertiesCard extends ConsumerWidget {
  const _PropertiesCard({required this.ticket});

  final AdminTicket ticket;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agents = ref.watch(agentsProvider).value ?? const <NamedRef>[];
    final me = ref.watch(adminDisplayNameProvider);
    final ctl = ref.read(adminTicketProvider(ticket.id).notifier);
    final myId = agents.where((a) => a.name == me).map((a) => a.id).firstOrNull;
    const border = OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(10)));

    return _Card(
      title: tx('Properties'),
      children: [
        _kv(context, 'Status', adminStatusLabel(ticket.status)),
        _kv(context, 'Category', TicketStrings.categoryName(ticket.category)),
        const SizedBox(height: 8),
        DropdownButtonFormField<TicketPriority>(
          // Keyed so a server-side change (or reload) replaces the field's one-shot initial value.
          key: ValueKey('priority-${ticket.priority.wire}'),
          initialValue: ticket.priority,
          isExpanded: true,
          decoration: InputDecoration(labelText: tx('Priority'), border: border, isDense: true),
          items: [for (final p in TicketPriority.values) DropdownMenuItem(value: p, child: Text(tx(TicketStrings.priorityLabel(p))))],
          onChanged: ticket.isClosed
              ? null
              : (p) => p == null ? null : _run(context, ref, ticket.id, () => ctl.setPriority(p), done: 'Priority updated'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String?>(
          // Agents load after the ticket; rebuild once they arrive so the current assignee shows.
          key: ValueKey('assignee-${ticket.assignee?.id}-${agents.length}'),
          initialValue: ticket.assignee?.id,
          isExpanded: true,
          decoration: InputDecoration(labelText: tx('Assignee'), border: border, isDense: true),
          items: [
            DropdownMenuItem<String?>(value: null, child: Text(tx('Unassigned'))),
            for (final a in [
              ...agents,
              // An assignee who has since lost the support role still shows.
              if (ticket.assignee != null && !agents.any((a) => a.id == ticket.assignee!.id)) ticket.assignee!,
            ])
              DropdownMenuItem<String?>(value: a.id, child: Text(tx(a.name ?? a.id), overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (id) => _run(context, ref, ticket.id, () => ctl.assign(id), done: id == null ? 'Unassigned' : 'Assigned'),
        ),
        if (myId != null && ticket.assignee?.id != myId)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _run(context, ref, ticket.id, () => ctl.assign(myId), done: 'Assigned to you'),
              child: Text(tx('Assign to me')),
            ),
          ),
      ],
    );
  }
}

class _OperationCard extends StatelessWidget {
  const _OperationCard({required this.op});

  final RelatedOperation op;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final failed = op.status == 'FAILED' || op.status == 'CONFLICT';
    return _Card(
      title: tx('Related operation'),
      children: [
        _kv(context, 'Operation ID', op.clientOperationId, mono: true),
        _kv(context, 'Type', [op.module, op.operationType].whereType<String>().join(' · ')),
        if (!op.receivedByServer)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: StatusBanner(text: 'The server has no record of this operation. It may still be on the shop\'s device.', tone: BannerTone.warning),
          )
        else ...[
          _kv(context, 'Server status', op.status ?? '—'),
          _kv(context, 'Attempts', '${op.attemptCount ?? 0}'),
          _kv(context, 'Device', op.deviceId ?? '—', mono: true),
          if (op.serverResourceId != null) _kv(context, 'Server record', op.serverResourceId!, mono: true),
          if (op.lastErrorCode != null) ...[
            const SizedBox(height: 8),
            StatusBanner(text: '${op.lastErrorCode}: ${op.lastErrorMessage ?? ''}', tone: failed ? BannerTone.error : BannerTone.warning),
          ],
          if (op.attempts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(tx('Attempt history'), style: t.labelLarge),
            const SizedBox(height: 4),
            for (final a in op.attempts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${_when.format(a.timestamp)} · ${a.action} · ${a.result}${a.errorCode == null ? '' : ' (${a.errorCode})'}'
                  '${a.durationMs == null ? '' : ' · ${a.durationMs} ms'}',
                  style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
          ],
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tx(title), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );
}

Widget _kv(BuildContext context, String k, String v, {bool mono = false}) {
  final t = Theme.of(context).textTheme;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 104, child: Text(tx(k), style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
        Expanded(child: SelectableText(tx(v), style: mono ? t.bodySmall?.copyWith(fontFamily: 'monospace') : t.bodyMedium)),
      ],
    ),
  );
}
