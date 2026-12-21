import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';
import '../data/reconciliation_repository.dart';
import '../models/reconciliation.dart';
import '../widgets/message_state.dart';
import 'count_session_screen.dart';
import '../l10n/catalog.dart';

/// In progress / Waiting / Approved / Cancelled badge, in the app's status
/// colours. Used on the list and on the count itself.
class ReconStatusBadge extends StatelessWidget {
  const ReconStatusBadge(this.status, {super.key});
  final ReconStatus status;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      ReconStatus.inProgress => (BrandColors.infoBg, BrandColors.info),
      ReconStatus.pendingApproval => (BrandColors.warningBg, BrandColors.warningFg),
      ReconStatus.approved => (BrandColors.successBg, BrandColors.successFg),
      ReconStatus.cancelled => (BrandColors.outline, BrandColors.neutralFg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        tx(status.label),
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg),
      ),
    );
  }
}

/// White popup with two equal buttons, used by the stock count screens.
class ReconDialog extends StatelessWidget {
  const ReconDialog({
    super.key,
    required this.title,
    required this.content,
    required this.backLabel,
    required this.onBack,
    required this.actionLabel,
    required this.onAction,
  });
  final String title;
  final Widget content;
  final String backLabel;
  final VoidCallback onBack;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: BrandColors.surface,
        surfaceTintColor: Colors.transparent,
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          tx(title),
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: BrandColors.ink,
          ),
        ),
        contentTextStyle: const TextStyle(fontSize: 14, height: 1.4, color: BrandColors.body),
        content: content,
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: BrandButtons.second(),
                  onPressed: onBack,
                  child: Text(tx(backLabel), textAlign: TextAlign.center),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  style: BrandButtons.main(),
                  onPressed: onAction,
                  child: Text(tx(actionLabel), textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ],
      );
}

/// Reconciliation tab: history of stock counts + start a new one.
class ReconciliationScreen extends StatefulWidget {
  const ReconciliationScreen({super.key});

  @override
  State<ReconciliationScreen> createState() => _ReconciliationScreenState();
}

class _ReconciliationScreenState extends State<ReconciliationScreen> {
  late final ReconciliationRepository _repo = context.read<ReconciliationRepository>();
  final _scroll = ScrollController();

  List<Reconciliation> _items = [];
  int _total = 0;
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _starting = false;
  String? _error;

  Reconciliation? get _open {
    for (final r in _items) {
      if (r.status.isOpen) return r;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 300) _loadMore();
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _repo.list();
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _total = page.total;
        _page = 1;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _items.length >= _total) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _repo.list(page: _page + 1);
      if (!mounted) return;
      setState(() {
        _items = [..._items, ...page.items];
        _total = page.total;
        _page++;
      });
    } on ApiException {
      // Ignore: scrolling again retries.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openSession(Reconciliation r) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CountSessionScreen(sessionId: r.id)),
    );
    if (mounted) _load();
  }

  Future<void> _start() async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => const _StartDialog(),
    );
    if (note == null || !mounted) return;
    setState(() => _starting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await _repo.start(note: note);
      if (!mounted) return;
      await _openSession(r);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tx(e.message))));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBar(
        title: Text(tx('Reconciliation'), style: BrandColors.appBar.titleTextStyle),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                child: open != null
                    ? _OpenBanner(recon: open, onOpen: () => _openSession(open))
                    : FilledButton.icon(
                        style: BrandButtons.main(height: 50),
                        onPressed: _starting || _loading ? null : _start,
                        icon: _starting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.fact_check_outlined),
                        label: Text(tx('Start new stock count')),
                      ),
              ),
            ),
            ..._body(),
          ],
        ),
      ),
    );
  }

  List<Widget> _body() {
    const pad = EdgeInsets.symmetric(horizontal: 16);
    if (_loading && _items.isEmpty) {
      return [
        SliverPadding(
          padding: pad,
          sliver: SliverList.builder(itemCount: 4, itemBuilder: (_, __) => const SkeletonCard()),
        ),
      ];
    }
    if (_error != null && _items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: MessageState(
            icon: Icons.cloud_off,
            title: tx('Could not load stock counts'),
            message: _error!,
            actionLabel: tx('Retry'),
            onAction: _load,
          ),
        ),
      ];
    }
    if (_items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: MessageState(
            icon: Icons.fact_check_outlined,
            title: tx('No stock counts yet'),
            message: tx('Start a count to compare the shelf with the system and fix differences.'),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: pad,
        sliver: SliverList.builder(
          itemCount: _items.length + (_loadingMore ? 1 : 0),
          itemBuilder: (_, i) {
            if (i >= _items.length) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final r = _items[i];
            return _CountCard(recon: r, onTap: () => _openSession(r));
          },
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }
}

class _OpenBanner extends StatelessWidget {
  const _OpenBanner({required this.recon, required this.onOpen});
  final Reconciliation recon;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: BrandColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BrandColors.primary),
      ),
      child: ListTile(
        leading: const CircleAvatar(
          backgroundColor: BrandColors.primarySurface,
          child: Icon(Icons.fact_check_outlined, color: BrandColors.primary),
        ),
        title: Text(
          tx(recon.status == ReconStatus.inProgress
              ? 'A stock count is in progress'
              : 'A stock count is waiting for approval'),
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: BrandColors.ink,
          ),
        ),
        subtitle: Text(
          tx('Finish or cancel it before starting another.'),
          style: const TextStyle(fontSize: 12.5, color: BrandColors.muted),
        ),
        trailing: const Icon(Icons.chevron_right, color: BrandColors.muted),
        onTap: onOpen,
      ),
    );
  }
}

class _CountCard extends StatelessWidget {
  const _CountCard({required this.recon, required this.onTap});
  final Reconciliation recon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 12.5, color: BrandColors.muted);
    final when = DateFormat('dd MMM yyyy, hh:mm a').format(recon.createdAt);
    return Card(
      color: BrandColors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BrandColors.outline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx(when),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: BrandColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ReconStatusBadge(recon.status),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${recon.linesCounted} of ${recon.linesTotal} batches counted'
                '${recon.linesWithVariance > 0 ? ' · ${recon.linesWithVariance} with differences' : ''}',
                style: const TextStyle(fontSize: 13.5, color: BrandColors.body),
              ),
              const SizedBox(height: 2),
              Text(tx('Started by ${recon.createdBy}'), style: small),
              if (recon.note != null && recon.note!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.notes_rounded, size: 16, color: BrandColors.muted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tx(recon.note!),
                          style: small.copyWith(color: BrandColors.body),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StartDialog extends StatefulWidget {
  const _StartDialog();

  @override
  State<_StartDialog> createState() => _StartDialogState();
}

class _StartDialogState extends State<_StartDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ReconDialog(
      title: 'Start stock count',
      backLabel: 'Cancel',
      onBack: () => Navigator.pop(context),
      actionLabel: 'Start',
      onAction: () => Navigator.pop(context, _note.text),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This takes a snapshot of the system stock for every batch in the store. '
            'Differences you find will be adjusted once a manager approves.',
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            maxLength: 500,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: tx('Note (optional)'),
              hintText: tx('e.g. Monthly count, shelf A–C'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      ),
    );
  }
}
