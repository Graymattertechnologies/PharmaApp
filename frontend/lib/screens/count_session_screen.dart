import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_config.dart';
import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';
import '../data/reconciliation_repository.dart';
import '../models/expiry.dart' show formatQty;
import '../models/reconciliation.dart';
import '../widgets/message_state.dart';
import 'reconciliation_screen.dart' show ReconDialog, ReconStatusBadge;
import '../l10n/catalog.dart';

/// One stock count: enter counted quantities, submit, and (managers) approve.
class CountSessionScreen extends StatefulWidget {
  const CountSessionScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  State<CountSessionScreen> createState() => _CountSessionScreenState();
}

class _CountSessionScreenState extends State<CountSessionScreen> {
  late final ReconciliationRepository _repo = context.read<ReconciliationRepository>();
  final _scroll = ScrollController();

  Reconciliation? _recon;
  List<ReconLine> _lines = [];
  int _total = 0;
  int _page = 1;
  String _view = 'all'; // all | uncounted | variance
  String _query = '';
  Timer? _searchDebounce;
  Timer? _autosave;

  bool _loading = true;
  bool _loadingMore = false;
  bool _busy = false;
  bool _saving = false;
  String? _error;
  String? _actionError;

  /// Edits not yet sent to the server (null value = cleared).
  final Map<String, double?> _pending = {};
  final Set<String> _invalid = {};
  final Map<String, TextEditingController> _ctrls = {};

  bool get _editable => _recon?.status == ReconStatus.inProgress;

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
    _searchDebounce?.cancel();
    _autosave?.cancel();
    // Best effort: don't lose edits when leaving the screen.
    if (_pending.isNotEmpty) {
      unawaited(_repo.saveCounts(widget.sessionId, Map.of(_pending)).catchError((_) {}));
    }
    for (final c in _ctrls.values) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ loading
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _flush(silent: true);
      final d = await _repo.detail(widget.sessionId, view: _view, query: _query);
      if (!mounted) return;
      setState(() {
        _recon = d.recon;
        _lines = d.lines;
        _total = d.total;
        _page = 1;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _lines.length >= _total) return;
    setState(() => _loadingMore = true);
    try {
      final d = await _repo.detail(widget.sessionId, view: _view, query: _query, page: _page + 1);
      if (!mounted) return;
      setState(() {
        _lines = [..._lines, ...d.lines];
        _total = d.total;
        _page++;
      });
    } on ApiException {
      // Ignore: scrolling again retries.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _setView(String v) {
    if (v == _view) return;
    _view = v;
    _load();
  }

  void _onSearch(String v) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (v == _query) return;
      _query = v;
      _load();
    });
  }

  // ------------------------------------------------------------------ editing
  TextEditingController _ctrl(ReconLine l) => _ctrls.putIfAbsent(
        l.batchId,
        () => TextEditingController(
          text: _pending.containsKey(l.batchId)
              ? (_pending[l.batchId] == null ? '' : formatQty(_pending[l.batchId]!))
              : (l.countedBase == null ? '' : formatQty(l.countedBase!)),
        ),
      );

  double? _currentCount(ReconLine l) =>
      _pending.containsKey(l.batchId) ? _pending[l.batchId] : l.countedBase;

  void _onCountChanged(ReconLine l, String text) {
    final t = text.trim();
    setState(() {
      if (t.isEmpty) {
        _invalid.remove(l.batchId);
        _pending[l.batchId] = null;
      } else {
        final n = double.tryParse(t);
        if (n == null || n < 0) {
          _invalid.add(l.batchId);
          _pending.remove(l.batchId);
        } else {
          _invalid.remove(l.batchId);
          _pending[l.batchId] = n;
        }
      }
    });
    _autosave?.cancel();
    _autosave = Timer(const Duration(milliseconds: 1500), () => _flush(silent: true));
  }

  /// Sends pending edits. Returns false if it failed.
  Future<bool> _flush({bool silent = false}) async {
    if (_pending.isEmpty) return true;
    final batch = Map<String, double?>.of(_pending);
    if (mounted) setState(() => _saving = true);
    try {
      await _repo.saveCounts(widget.sessionId, batch);
      if (!mounted) return true;
      setState(() {
        batch.forEach((id, v) {
          // Only drop what we sent; the user may have typed more meanwhile.
          if (_pending.containsKey(id) && _pending[id] == v) _pending.remove(id);
        });
        _lines = [
          for (final l in _lines) batch.containsKey(l.batchId) ? l.withCount(batch[l.batchId]) : l,
        ];
        _actionError = null;
      });
      // Keep the "N of M counted" totals in step with what was just saved.
      await _refreshTotals();
      return true;
    } on ApiException catch (e) {
      if (mounted && !silent) setState(() => _actionError = e.message);
      if (mounted && silent) setState(() => _actionError = tx('Could not save counts. ${e.message}'));
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Re-reads only the count totals (counted, with differences) from the
  /// server, leaving the list and scroll position as they are.
  Future<void> _refreshTotals() async {
    try {
      final d = await _repo.detail(widget.sessionId, view: _view, query: _query, pageSize: 1);
      if (mounted) setState(() => _recon = d.recon);
    } on ApiException {
      // The totals refresh again on the next save or load.
    }
  }

  /// Saves any unsaved counts, then fetches fresh totals. The Submit and
  /// Update stock buttons call this first so they never act on old totals.
  Future<bool> _saveAndRefresh() async {
    if (!await _flush()) return false;
    await _refreshTotals();
    return true;
  }

  // ------------------------------------------------------------------ actions
  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ReconDialog(
        title: title,
        content: Text(tx(body)),
        backLabel: 'Back',
        onBack: () => Navigator.pop(ctx, false),
        actionLabel: action,
        onAction: () => Navigator.pop(ctx, true),
      ),
    );
    return ok ?? false;
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await job();
    } on ApiException catch (e) {
      if (mounted) setState(() => _actionError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_invalid.isNotEmpty) {
      setState(() => _actionError = 'Fix the quantities marked in red first.');
      return;
    }
    var ready = false;
    await _run(() async => ready = await _saveAndRefresh());
    if (!ready || !mounted) return;
    final r = _recon!;
    final counted = r.linesCounted;
    if (counted == 0) {
      setState(() => _actionError = 'Enter at least one counted quantity first.');
      return;
    }
    final skipped = r.linesTotal - counted;
    if (!await _confirm(
      'Submit this count?',
      '$counted of ${r.linesTotal} batches counted'
      '${skipped > 0 ? '. The $skipped batches you did not count will be left unchanged' : ''}. '
      'You cannot edit counts after submitting.',
      'Submit',
    )) {
      return;
    }
    await _run(() async {
      if (!await _flush()) return;
      await _repo.submit(widget.sessionId);
      _view = 'variance';
      await _load();
    });
  }

  /// Owners and managers: submit and apply the count in one step, so the
  /// counted quantities become the stock straight away.
  Future<void> _updateStock() async {
    if (_invalid.isNotEmpty) {
      setState(() => _actionError = 'Fix the quantities marked in red first.');
      return;
    }
    // Always save and re-read the totals first: they can be out of date after
    // an auto-save, which used to make this say nothing was counted.
    var ready = false;
    await _run(() async => ready = await _saveAndRefresh());
    if (!ready || !mounted) return;
    final r = _recon!;
    final counted = r.linesCounted;
    if (counted == 0) {
      setState(() => _actionError = 'Enter at least one counted quantity first.');
      return;
    }
    final skipped = r.linesTotal - counted;
    if (!await _confirm(
      'Update stock to your count?',
      '${r.linesWithVariance} of the $counted counted batches will be corrected to the '
      'quantity you counted and recorded in the stock ledger'
      '${skipped > 0 ? '. The $skipped batches you did not count stay unchanged' : ''}. '
      'This cannot be undone.',
      'Update stock',
    )) {
      return;
    }
    await _run(() async {
      // Already submitted (an earlier try stopped before approving): only
      // approve. Submitting again is refused by the server.
      if (_recon!.status == ReconStatus.inProgress) {
        await _repo.submit(widget.sessionId);
      }
      await _repo.approve(widget.sessionId);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Stock updated to your count.'))),
        );
      }
    });
  }

  Future<void> _approve() async {
    if (!await _confirm(
      'Approve and post adjustments?',
      'Stock will be corrected for ${_recon!.linesWithVariance} batches and recorded in the '
      'stock ledger. This cannot be undone.',
      'Approve & post',
    )) {
      return;
    }
    await _run(() async {
      await _repo.approve(widget.sessionId);
      await _load();
    });
  }

  Future<void> _cancel() async {
    if (!await _confirm(
      'Cancel this count?',
      'Nothing will be changed in stock. You can start a new count afterwards.',
      'Cancel count',
    )) {
      return;
    }
    await _run(() async {
      _pending.clear();
      await _repo.cancel(widget.sessionId);
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  // ---------------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    final r = _recon;
    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBar(
        title: Text(tx('Stock count'), style: BrandColors.appBar.titleTextStyle),
        actions: [
          if (_saving)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: BrandColors.onHeader,
                  ),
                ),
              ),
            ),
          if (r != null && r.status.isOpen)
            PopupMenuButton<String>(
              onSelected: (_) => _busy ? null : _cancel(),
              itemBuilder: (_) => [PopupMenuItem(value: 'cancel', child: Text(tx('Cancel count')))],
            ),
        ],
      ),
      body: _body(),
      bottomNavigationBar: r == null ? null : _actions(r),
    );
  }

  Widget _body() {
    if (_loading && _recon == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _recon == null) {
      return MessageState(
        icon: Icons.cloud_off,
        title: tx('Could not load this count'),
        message: _error!,
        actionLabel: tx('Retry'),
        onAction: _load,
      );
    }
    final r = _recon!;
    return Column(
      children: [
        _header(r),
        Expanded(
          child: _lines.isEmpty
              ? (_loading
                  ? const Center(child: CircularProgressIndicator())
                  : MessageState(
                      icon: Icons.inventory_2_outlined,
                      title: _query.trim().isNotEmpty ? 'No matching batches' : _emptyTitle(),
                      message: _view == 'all' ? 'Nothing to show.' : 'Try the All filter.',
                    ))
              : ListView.builder(
                  controller: _scroll,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: _lines.length + (_loadingMore ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i >= _lines.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final l = _lines[i];
                    return _LineTile(
                      key: ValueKey(l.batchId),
                      line: l,
                      controller: _ctrl(l),
                      counted: _currentCount(l),
                      editable: _editable && !_busy,
                      invalid: _invalid.contains(l.batchId),
                      onChanged: (t) => _onCountChanged(l, t),
                    );
                  },
                ),
        ),
      ],
    );
  }

  String _emptyTitle() => switch (_view) {
        'uncounted' => 'Everything has been counted',
        'variance' => 'No differences found',
        _ => 'No batches',
      };

  Widget _header(Reconciliation r) {
    final progress = r.linesTotal == 0 ? 0.0 : r.linesCounted / r.linesTotal;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tx(DateFormat('dd MMM yyyy, hh:mm a').format(r.createdAt)),
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: BrandColors.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ReconStatusBadge(r.status),
            ],
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            color: BrandColors.header,
            backgroundColor: BrandColors.outline,
          ),
          const SizedBox(height: 6),
          Text(
            tx('${r.linesCounted} of ${r.linesTotal} counted · ${r.linesWithVariance} with differences'),
            style: const TextStyle(fontSize: 12.5, color: BrandColors.muted),
          ),
          if (_actionError != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: BrandColors.dangerBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(tx(_actionError!),
                  style: const TextStyle(color: BrandColors.dangerFg)),
            ),
          const SizedBox(height: 8),
          TextField(
            onChanged: _onSearch,
            decoration: InputDecoration(
              hintText: tx('Search medicine or batch number'),
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: BrandColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: BrandColors.outline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: BrandColors.outline),
              ),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final v in const [
                ('all', 'All'),
                ('uncounted', 'Not counted'),
                ('variance', 'Differences'),
              ])
                ChoiceChip(
                  label: Text(tx(v.$2)),
                  selected: _view == v.$1,
                  showCheckmark: false,
                  selectedColor: BrandColors.primarySurface,
                  backgroundColor: BrandColors.surface,
                  side: BorderSide(
                    color: _view == v.$1 ? BrandColors.primary : BrandColors.outline,
                  ),
                  labelStyle: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _view == v.$1 ? BrandColors.header : BrandColors.body,
                  ),
                  onSelected: (_) => _setView(v.$1),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget? _actions(Reconciliation r) {
    if (!r.status.isOpen) return null; // approved / cancelled: read-only

    final Widget child;
    if (r.status == ReconStatus.inProgress) {
      child = Row(
        children: [
          Expanded(
            child: OutlinedButton(
              style: BrandButtons.second(height: 48),
              onPressed: _busy || _saving || _pending.isEmpty
                  ? null
                  : () => _run(() async {
                        await _flush();
                      }),
              child: Text(tx(_pending.isEmpty ? 'Saved' : 'Save progress')),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              key: const Key('count_primary_action'),
              style: BrandButtons.main(height: 48),
              onPressed: _busy ? null : (AppConfig.canApprove ? _updateStock : _submit),
              child: _busy
                  ? const _Spinner()
                  : Text(tx(AppConfig.canApprove ? 'Update stock' : 'Submit for approval')),
            ),
          ),
        ],
      );
    } else if (AppConfig.canApprove) {
      child = FilledButton(
        style: BrandButtons.main(height: 48),
        onPressed: _busy ? null : _approve,
        child: _busy ? const _Spinner() : Text(tx('Approve & post adjustments')),
      );
    } else {
      child = Text(
        tx('Submitted. An owner or manager needs to approve before stock changes.'),
        textAlign: TextAlign.center,
      );
    }
    return Container(
      decoration: const BoxDecoration(
        color: BrandColors.surface,
        border: Border(top: BorderSide(color: BrandColors.outline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), child: child),
      ),
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({
    super.key,
    required this.line,
    required this.controller,
    required this.counted,
    required this.editable,
    required this.invalid,
    required this.onChanged,
  });

  final ReconLine line;
  final TextEditingController controller;
  final double? counted;
  final bool editable;
  final bool invalid;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 12.5, color: BrandColors.muted);
    final variance = counted == null ? null : counted! - line.systemBase;
    final expiry =
        line.expiryDate == null ? 'No expiry' : 'Exp ${DateFormat('MM/yyyy').format(line.expiryDate!)}';

    Color vColor = BrandColors.muted;
    String vText = 'Not counted';
    if (variance != null) {
      if (variance.abs() < 1e-9) {
        vColor = BrandColors.successFg;
        vText = 'Matches';
      } else if (variance < 0) {
        vColor = BrandColors.dangerFg;
        vText = tx('Short ${formatQty(-variance)} ${line.baseUnit}');
      } else {
        vColor = BrandColors.warningFg;
        vText = tx('Extra ${formatQty(variance)} ${line.baseUnit}');
      }
    }

    return Card(
      color: BrandColors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BrandColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tx(line.productName),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: BrandColors.ink,
                      )),
                  const SizedBox(height: 2),
                  Text(tx('Batch ${line.batchNumber} · $expiry'), style: small),
                  const SizedBox(height: 4),
                  Text(tx('System: ${formatQty(line.systemBase)} ${line.baseUnit}'),
                      style: const TextStyle(fontSize: 13.5, color: BrandColors.body)),
                  const SizedBox(height: 2),
                  Text(tx(vText),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: vColor,
                      )),
                  if (line.transactionId != null)
                    Text(tx('Posted · ${line.transactionId}'), style: small),
                ],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 104,
              child: TextField(
                controller: controller,
                enabled: editable,
                onChanged: onChanged,
                textAlign: TextAlign.end,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: tx('Counted'),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  errorText: invalid ? 'Invalid' : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();
  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
}
