import 'package:flutter/material.dart';

import '../../../../../core/theme/brand_colors.dart';
import '../../../../../l10n/catalog.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../app/theme.dart';
import '../../../data/remote/api_client.dart';
import '../../../admin/save_file.dart';
import '../../../data/remote/tickets_api.dart';
import '../../sync/sync_providers.dart';
import '../../sync/sync_strings.dart';
import '../../sync/widgets/common.dart';
import '../../sync/widgets/op_presentation.dart';
import '../ticket_strings.dart';
import '../ticket_theme.dart';
import '../tickets_providers.dart';
import 'create_ticket_screen.dart' show shortOperationId;

/// Files a shop can add to one reply, and the limits the server keeps.
const _maxReplyFiles = 3;
const _maxReplyBytes = 10 * 1024 * 1024;
const _replyFileTypes = {'pdf', 'jpg', 'jpeg', 'png'};

/// "Today", "Yesterday", "Mon, 21 Dec" or "21 Dec 2025", for the chat's date dividers.
String ticketDayLabel(DateTime day, DateTime now) {
  final d = DateUtils.dateOnly(day.toLocal());
  final today = DateUtils.dateOnly(now);
  final days = today.difference(d).inDays;
  if (days == 0) return tx('Today');
  if (days == 1) return tx('Yesterday');
  return DateFormat(d.year == now.year ? 'EEE, d MMM' : 'd MMM yyyy').format(d);
}

/// A reply on its way to the server, shown at once with "Sending…".
class _Pending {
  _Pending(this.text, this.files);
  final String text;
  final List<String> files;
  final DateTime at = DateTime.now();
}

/// Screen 9 — View Ticket & History (frames I1 detail, I2 waiting for user / resolved).
class TicketDetailScreen extends ConsumerStatefulWidget {
  const TicketDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  ConsumerState<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends ConsumerState<TicketDetailScreen> {
  final _pending = <_Pending>[];

  String get ticketId => widget.ticketId;

  /// Shows the reply straight away and sends it. False when it did not go.
  Future<bool> _send(String body, String requestId, List<String> fileIds, List<String> fileNames) async {
    final p = _Pending(body, fileNames);
    setState(() => _pending.add(p));
    try {
      await ref.read(ticketDetailProvider(ticketId).notifier).reply(body, requestId, attachmentIds: fileIds);
      ref.invalidate(ticketListProvider);
      return true;
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tx(e is ApiNetworkException ? TicketStrings.sendFailed : e.message))));
      }
      return false;
    } finally {
      if (mounted) setState(() => _pending.remove(p));
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(ticketDetailProvider(ticketId));
    final ticket = async.value;
    return TicketTheme(
      child: AutoRefresh(
        onTick: () => ref.invalidate(ticketDetailProvider(ticketId)),
        child: Scaffold(
          appBar: AppBar(
            title: Text(tx(ticket?.ticketNumber ?? TicketStrings.fallbackTitle)),
            actions: [
              if (ticket != null && ticket.canClose)
                PopupMenuButton<String>(
                  onSelected: (_) => _close(context),
                  itemBuilder: (_) => [PopupMenuItem(value: 'close', child: Text(tx(TicketStrings.closeTicket)))],
                ),
            ],
          ),
          body: async.when(
            skipLoadingOnRefresh: true,
            skipLoadingOnReload: true,
            skipError: true, // keeps the ticket, and a half-written reply, if one refresh fails
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => StateMessage(
              icon: Icons.error_outline_rounded,
              title: e is ApiHttpException && e.statusCode == 404
                  ? TicketStrings.notFound
                  : TicketStrings.detailLoadError,
              body: e is ApiHttpException && e.statusCode == 404
                  ? TicketStrings.notFoundBody
                  : TicketStrings.detailLoadErrorBody,
              actionLabel: SyncStrings.retry,
              onAction: () => ref.invalidate(ticketDetailProvider(ticketId)),
            ),
            data: (t) => Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => ref.refresh(ticketDetailProvider(ticketId).future),
                    child: _Timeline(ticket: t, pending: List.of(_pending)),
                  ),
                ),
                _Composer(ticket: t, send: _send),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _close(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx(TicketStrings.closeTitle)),
        content: Text(tx(TicketStrings.closeBody)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tx(SyncStrings.cancel))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tx(TicketStrings.closeTicket))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(ticketDetailProvider(ticketId).notifier).close();
      ref.invalidate(ticketListProvider);
    } on ApiException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(e.message))));
    }
  }
}

class _Timeline extends ConsumerStatefulWidget {
  const _Timeline({required this.ticket, required this.pending});

  final TicketDetail ticket;
  final List<_Pending> pending;

  @override
  ConsumerState<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends ConsumerState<_Timeline> {
  final _scroll = ScrollController();
  int _shown = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _download(TicketAttachment file) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await ref
          .read(ticketsApiProvider)
          .download(storeId: ref.read(authSessionProvider).storeId, id: widget.ticket.id, attachmentId: file.id);
      if (!await saveFile(bytes, file.fileName, file.contentType)) {
        messenger.showSnackBar(SnackBar(content: Text(tx('Open the app in a browser to download files.'))));
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tx(e.message))));
    }
  }

  /// Like a chat: open at the latest message, and follow new ones.
  void _followNewest(int count) {
    if (count == _shown) return;
    final first = _shown < 0;
    _shown = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      final nearEnd = end - _scroll.offset < 240;
      if (first) {
        _scroll.jumpTo(end);
      } else if (nearEnd) {
        _scroll.animateTo(end, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ticket = widget.ticket;
    final t = Theme.of(context).textTheme;
    final now = DateTime.now();
    final byId = {for (final a in ticket.attachments) a.id: a};
    final inMessages = {for (final e in ticket.events) ...e.attachmentIds};
    final loose = [for (final a in ticket.attachments) if (!inMessages.contains(a.id)) a];

    // Oldest first, as in a chat, with a divider at each new day.
    final rows = <Widget>[];
    DateTime? lastDay;
    void dayDivider(DateTime at) {
      final day = DateUtils.dateOnly(at.toLocal());
      if (lastDay == day) return;
      lastDay = day;
      rows.add(TicketDayDivider(label: ticketDayLabel(day, now)));
    }

    for (final e in ticket.events) {
      dayDivider(e.createdAt);
      rows.add(_EventTile(
        event: e,
        description: ticket.description,
        files: [for (final id in e.attachmentIds) ?byId[id]],
        onOpen: _download,
      ));
    }
    for (final p in widget.pending) {
      dayDivider(p.at);
      rows.add(_Bubble(
        key: const Key('ticket_pending_reply'),
        mine: true,
        author: tx(TicketStrings.you),
        body: p.text,
        at: p.at,
        sending: true,
        fileNames: p.files,
      ));
    }
    _followNewest(rows.length);

    return ListView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx(ticket.subject),
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: BrandColors.ink, fontSize: 17),
                ),
                const SizedBox(height: 4),
                Text(
                  tx(TicketStrings.detailMeta(ticket, now)),
                  style: t.bodySmall?.copyWith(color: BrandColors.muted),
                ),
                const SizedBox(height: 16),
                _Steps(current: ticket.status),
                if (ticket.relatedOperationId != null) ...[
                  const SizedBox(height: 14),
                  _RelatedOperationLink(operationId: ticket.relatedOperationId!, module: ticket.relatedModule),
                ],
                if (loose.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [for (final a in loose) _FileChip(file: a, onOpen: _download)],
                  ),
                ],
              ],
            ),
          ),
        ),
        if (ticket.status == TicketStatus.waitingForUser) ...[
          const SizedBox(height: 12),
          StatusBanner(text: TicketStrings.waitingBanner, tone: BannerTone.warning, icon: Icons.reply_rounded),
        ],
        if (ticket.status == TicketStatus.resolved && ticket.canReply) ...[
          const SizedBox(height: 12),
          const StatusBanner(
            text: 'Support marked this as solved. If it is still not right, reply within 14 days and it opens again.',
            tone: BannerTone.success,
            icon: Icons.task_alt_rounded,
          ),
        ],
        const SizedBox(height: 4),
        ...rows,
      ],
    );
  }
}

/// A day's label between chat messages; also used by the Support Console.
class TicketDayDivider extends StatelessWidget {
  const TicketDayDivider({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        const Expanded(child: Divider(color: BrandColors.outline)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BrandColors.muted),
          ),
        ),
        const Expanded(child: Divider(color: BrandColors.outline)),
      ],
    ),
  );
}

/// Where the ticket is, as a read-only tracker: Open → In progress →
/// Resolved → Closed. Steps already passed get a tick, the current one is
/// filled, later ones are hollow. "Waiting for you" takes the place of
/// "In progress" (in amber) while support waits for the shop's reply (I1).
class _Steps extends StatelessWidget {
  const _Steps({required this.current});

  final TicketStatus current;

  static const _track = [
    TicketStatus.open,
    TicketStatus.inProgress,
    TicketStatus.resolved,
    TicketStatus.closed,
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final waiting = current == TicketStatus.waitingForUser;
    final reached = _track.indexOf(waiting ? TicketStatus.inProgress : current);
    final waitingFg = context.status.warningFg;
    final waitingBg = context.status.warningBg;

    Widget line(bool done) => Expanded(
          child: Container(
            height: 2,
            color: done ? scheme.primary : scheme.outlineVariant,
          ),
        );

    return Semantics(
      label: TicketStrings.statusA11y(current),
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < _track.length; i++)
            Expanded(
              child: Builder(builder: (context) {
                final isCurrent = i == reached;
                final done = i < reached;
                final isWaiting = isCurrent && waiting;
                final step = isWaiting ? TicketStatus.waitingForUser : _track[i];
                final fill = isWaiting ? waitingFg : scheme.primary;
                return Column(
                  children: [
                    SizedBox(
                      height: 24,
                      child: Row(
                        children: [
                          if (i == 0) const Spacer() else line(i <= reached),
                          Container(
                            key: ValueKey('ticket_step_${step.wire}'),
                            width: isCurrent ? 22 : 18,
                            height: isCurrent ? 22 : 18,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: done || isCurrent
                                  ? fill
                                  : scheme.surface,
                              border: Border.all(
                                color: done || isCurrent
                                    ? fill
                                    : scheme.outlineVariant,
                                width: 2,
                              ),
                              boxShadow: isCurrent
                                  ? [
                                      BoxShadow(
                                        color: (isWaiting ? waitingBg : scheme.primaryContainer),
                                        spreadRadius: 3,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: done
                                ? Icon(Icons.check_rounded, size: 12, color: scheme.onPrimary)
                                : isWaiting
                                    ? Icon(Icons.priority_high_rounded, size: 13, color: waitingBg)
                                    : null,
                          ),
                          if (i == _track.length - 1) const Spacer() else line(i < reached),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tx(TicketStrings.statusLabel(step)),
                      textAlign: TextAlign.center,
                      style: t.labelSmall?.copyWith(
                        color: isWaiting
                            ? waitingFg
                            : isCurrent
                                ? scheme.primary
                                : done
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                        fontWeight: isCurrent ? FontWeight.w700 : null,
                      ),
                    ),
                  ],
                );
              }),
            ),
        ],
      ),
    );
  }
}

class _RelatedOperationLink extends ConsumerWidget {
  const _RelatedOperationLink({required this.operationId, this.module});

  final String operationId;
  final String? module;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final op = ref.watch(operationOnceProvider(operationId)).value;
    final catalog = ref.watch(offlineCatalogProvider);
    final text = [
      if (op != null) op.title(catalog) else if (module != null) catalog.moduleLabel(module!),
      shortOperationId(operationId),
    ].join(' · ');
    return Material(
      color: context.status.offlineBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: op == null ? null : () => context.push('/sync/operations/$operationId'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.link_rounded, size: 18, color: context.status.offlineFg),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tx(TicketStrings.related(text)), style: TextStyle(color: context.status.offlineFg)),
              ),
              if (op != null) Icon(Icons.chevron_right_rounded, color: context.status.offlineFg),
            ],
          ),
        ),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event, required this.description, required this.files, required this.onOpen});

  final TicketEvent event;
  final String description;
  final List<TicketAttachment> files;
  final ValueChanged<TicketAttachment> onOpen;

  String get _supportName {
    final name = event.authorName?.trim() ?? '';
    return name.isEmpty ? tx(TicketStrings.team) : '$name · ${tx(TicketStrings.team)}';
  }

  @override
  Widget build(BuildContext context) {
    if (event.type == TicketEventType.statusChange) {
      final to = event.toStatus;
      final status = to == null ? '' : tx(TicketStrings.statusLabel(to));
      final String text;
      if (event.bySupport) {
        final who = event.authorName?.trim().isNotEmpty == true ? event.authorName!.trim() : tx(TicketStrings.team);
        text = tx('{} changed the status to {}').replaceFirst('{}', who).replaceFirst('{}', status);
      } else if (to == TicketStatus.closed) {
        text = tx('You closed this ticket');
      } else if (event.fromStatus == TicketStatus.resolved) {
        text = tx('You reopened this ticket');
      } else {
        text = tx('Status changed to {}').replaceFirst('{}', status);
      }
      return _StatusLine(text: text, at: event.createdAt, note: event.body);
    }

    final mine = event.byViewer;
    final author = event.bySupport
        ? _supportName
        : mine
        ? tx(TicketStrings.you)
        : tx(TicketStrings.teammate);
    final body = event.type == TicketEventType.created ? description : (event.body ?? '');
    return _Bubble(
      mine: mine,
      support: event.bySupport,
      author: author,
      body: body,
      at: event.createdAt,
      files: files,
      onOpen: onOpen,
    );
  }
}

/// A status change, centred between the messages like in chat apps.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.text, required this.at, this.note});

  final String text;
  final DateTime at;
  final String? note;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: BrandColors.neutralBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: BrandColors.outline),
            ),
            child: Text(
              '$text · ${SyncStrings.time(at.toLocal())}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: BrandColors.neutralFg, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (note != null && note!.trim().isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: BrandColors.successBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              tx(note!),
              style: const TextStyle(fontSize: 14, color: BrandColors.successFg),
            ),
          ),
      ],
    ),
  );
}

/// One message. The shop's own sit on the right in green; support's on the left in white.
class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.mine,
    required this.author,
    required this.body,
    required this.at,
    this.support = false,
    this.sending = false,
    this.files = const [],
    this.fileNames = const [],
    this.onOpen,
  });

  final bool mine;
  final bool support;
  final String author;
  final String body;
  final DateTime at;
  final bool sending;
  final List<TicketAttachment> files;
  final List<String> fileNames;
  final ValueChanged<TicketAttachment>? onOpen;

  @override
  Widget build(BuildContext context) {
    final maxWidth = MediaQuery.sizeOf(context).width * 0.8;
    final bubble = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        decoration: BoxDecoration(
          color: mine ? BrandColors.primarySurface : BrandColors.surface,
          border: mine ? null : Border.all(color: BrandColors.outline),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              author,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: support ? BrandColors.primary : BrandColors.header,
              ),
            ),
            if (body.trim().isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(tx(body), style: const TextStyle(fontSize: 14.5, height: 1.35, color: BrandColors.ink)),
            ],
            if (files.isNotEmpty || fileNames.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final f in files) _FileChip(file: f, onOpen: onOpen),
                  for (final name in fileNames) _FileChip(name: name),
                ],
              ),
            ],
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  SyncStrings.time(at.toLocal()),
                  style: const TextStyle(fontSize: 11, color: BrandColors.muted),
                ),
                if (mine) ...[
                  const SizedBox(width: 6),
                  Icon(
                    sending ? Icons.schedule_rounded : Icons.done_rounded,
                    size: 13,
                    color: sending ? BrandColors.muted : BrandColors.primary,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    tx(sending ? 'Sending…' : 'Sent'),
                    style: TextStyle(fontSize: 11, color: sending ? BrandColors.muted : BrandColors.primary),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine) ...[
            CircleAvatar(
              radius: 14,
              backgroundColor: support ? BrandColors.header : BrandColors.neutralBg,
              child: Icon(
                support ? Icons.support_agent_rounded : Icons.storefront_outlined,
                size: 16,
                color: support ? BrandColors.onHeader : BrandColors.neutralFg,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(child: bubble),
        ],
      ),
    );
  }
}

/// A file on a message: tap to download it. With only [name] it is still being sent.
class _FileChip extends StatelessWidget {
  const _FileChip({this.file, this.name, this.onOpen});

  final TicketAttachment? file;
  final String? name;
  final ValueChanged<TicketAttachment>? onOpen;

  @override
  Widget build(BuildContext context) {
    final fileName = file?.fileName ?? name ?? '';
    final isImage = RegExp(r'\.(png|jpe?g)$', caseSensitive: false).hasMatch(fileName);
    final label = file == null ? fileName : '$fileName · ${TicketStrings.fileSize(file!.size)}';
    return Material(
      color: BrandColors.surfaceMuted,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: BrandColors.outline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: file == null || onOpen == null ? null : () => onOpen!(file!),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined,
                size: 17,
                color: BrandColors.header,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: BrandColors.body, fontWeight: FontWeight.w600),
                ),
              ),
              if (file != null) ...[
                const SizedBox(width: 4),
                const Icon(Icons.download_rounded, size: 15, color: BrandColors.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A file picked for the reply being written.
class _ReplyFile {
  _ReplyFile(this.name);
  final String name;
  String? id;
  bool failed = false;
  bool get uploading => id == null && !failed;
}

typedef _SendReply = Future<bool> Function(String body, String requestId, List<String> fileIds, List<String> fileNames);

class _Composer extends ConsumerStatefulWidget {
  const _Composer({required this.ticket, required this.send});

  final TicketDetail ticket;
  final _SendReply send;

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final _text = TextEditingController();
  final _files = <_ReplyFile>[];
  bool _sending = false;

  /// One id per reply text; reused if the send is retried, so a reply is never posted twice.
  String _requestId = const Uuid().v4();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(text))));
  }

  bool get _canSend =>
      !_sending &&
      !_files.any((f) => f.uploading) &&
      (_text.text.trim().isNotEmpty || _files.any((f) => f.id != null));

  Future<void> _addFile() async {
    if (_files.length >= _maxReplyFiles) return _snack(TicketStrings.tooManyFiles);
    final picked = await ref.read(attachmentPickerProvider).pick();
    if (picked == null) return;
    final ext = picked.name.split('.').last.toLowerCase();
    if (!_replyFileTypes.contains(ext)) return _snack(TicketStrings.fileTypeNotAllowed);
    if (picked.size > _maxReplyBytes) return _snack(TicketStrings.fileTooLarge);
    final f = _ReplyFile(picked.name);
    setState(() => _files.add(f));
    try {
      final uploaded = await ref.read(ticketsApiProvider).upload(
            storeId: ref.read(authSessionProvider).storeId,
            bytes: picked.bytes,
            fileName: picked.name,
          );
      f.id = uploaded.id;
    } on ApiException catch (e) {
      f.failed = true;
      _snack(e.message);
    }
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    if (!_canSend) return;
    final body = _text.text.trim();
    final ready = [for (final f in _files) if (f.id != null) f];
    final kept = List.of(_files);
    // Clear the box at once, as chat apps do; put it back if the send fails.
    setState(() {
      _sending = true;
      _text.clear();
      _files.clear();
    });
    final ok = await widget.send(body, _requestId, [for (final f in ready) f.id!], [for (final f in ready) f.name]);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) {
        _requestId = const Uuid().v4();
      } else {
        _text.text = body;
        _files.addAll(kept);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final online = ref.watch(isOnlineProvider).value ?? true;

    if (!widget.ticket.canReply) {
      return SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(
            color: BrandColors.surface,
            border: Border(top: BorderSide(color: BrandColors.outline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.lock_outline_rounded, size: 18, color: BrandColors.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx(TicketStrings.closedNote),
                      style: const TextStyle(fontSize: 14, color: BrandColors.body),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => context.push('/support/new'),
                icon: const Icon(Icons.add_rounded),
                label: Text(tx(TicketStrings.createTicket)),
              ),
            ],
          ),
        ),
      );
    }

    const round = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(22)),
      borderSide: BorderSide(color: BrandColors.outline),
    );
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: const BoxDecoration(
          color: BrandColors.surface,
          border: Border(top: BorderSide(color: BrandColors.outline)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_files.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final f in _files)
                      InputChip(
                        key: ValueKey('reply_file_${f.name}'),
                        avatar: f.uploading
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            : Icon(
                                f.failed ? Icons.error_outline_rounded : Icons.attach_file_rounded,
                                size: 16,
                                color: f.failed ? BrandColors.danger : BrandColors.header,
                              ),
                        label: Text(
                          f.failed ? '${f.name} · ${tx(TicketStrings.uploadFailed)}' : f.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onDeleted: _sending ? null : () => setState(() => _files.remove(f)),
                      ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  key: const Key('reply_attach'),
                  tooltip: tx('Attach a photo or PDF'),
                  onPressed: online && !_sending && _files.length < _maxReplyFiles ? _addFile : null,
                  icon: const Icon(Icons.attach_file_rounded, color: BrandColors.header),
                ),
                Expanded(
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 5,
                    maxLength: 5000,
                    enabled: !_sending,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: online ? TicketStrings.replyHint : TicketStrings.connectToReply,
                      isDense: true,
                      counterText: '',
                      fillColor: BrandColors.surfaceMuted,
                      border: round,
                      enabledBorder: round,
                      focusedBorder: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(22)),
                        borderSide: BorderSide(color: BrandColors.primary, width: 1.6),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  key: const Key('reply_send'),
                  tooltip: tx(TicketStrings.send),
                  style: IconButton.styleFrom(
                    backgroundColor: BrandColors.header,
                    foregroundColor: BrandColors.onHeader,
                    disabledBackgroundColor: BrandColors.outline,
                    disabledForegroundColor: BrandColors.muted,
                    minimumSize: const Size(46, 46),
                  ),
                  onPressed: online && _canSend ? _send : null,
                  icon: const Icon(Icons.send_rounded, size: 20),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
