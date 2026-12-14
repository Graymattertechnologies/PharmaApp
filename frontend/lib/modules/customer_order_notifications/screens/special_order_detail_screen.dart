import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';
import 'package:intl/intl.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/api/models.dart';

import '../customer_order_scope.dart';
import '../l10n/customer_order_strings.dart';
import '../data/special_order_models.dart';
import '../widgets/order_widgets.dart';
import 'send_notification_sheet.dart';

/// One special order: medicines with ETA/status, the three notification
/// buttons, sent-message history, and collect / cancel actions.
class SpecialOrderDetailScreen extends StatefulWidget {
  const SpecialOrderDetailScreen({super.key, required this.orderId});

  final String orderId;

  @override
  State<SpecialOrderDetailScreen> createState() => _SpecialOrderDetailScreenState();
}

class _SpecialOrderDetailScreenState extends State<SpecialOrderDetailScreen> {
  SpecialOrder? _order;
  Customer? _customer;
  List<SpecialOrderMessage> _messages = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final scope = context.orderScope;
    final appApi = context.appApi;
    try {
      final order = await scope.orders.getOrder(scope.storeId, widget.orderId);
      final messages = await scope.orders.listMessages(scope.storeId, widget.orderId);
      Customer? customer = _customer;
      if (customer == null || customer.id != order.customerId) {
        try {
          customer = await appApi.getCustomer(scope.storeId, order.customerId);
        } catch (_) {
          customer = null; // name falls back to the id
        }
      }
      if (!mounted) return;
      setState(() {
        _order = order;
        _messages = messages;
        _customer = customer;
        _loading = false;
        _error = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    final s = context.orderStrings;
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } on ApiException catch (error) {
      final reason = s.blockedReason(error.code);
      messenger.showSnackBar(SnackBar(content: Text(tx(reason == error.code ? error.message : reason))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _notify(MessageKind kind) async {
    await showSendNotificationSheet(
      context,
      orderId: widget.orderId,
      kind: kind,
      customerId: _order?.customerId,
    );
    if (mounted) await _load();
  }

  Future<void> _editItem(SpecialOrderItem item) async {
    final scope = context.orderScope;
    final changes = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => CustomerOrderScope(
        orders: scope.orders,
        storeId: scope.storeId,
        openWhatsApp: scope.openWhatsApp,
        child: Theme(data: Theme.of(context), child: _ItemEditSheet(item: item)),
      ),
    );
    if (changes == null || changes.isEmpty || !mounted) return;
    await _run(() => scope.orders.updateItem(scope.storeId, widget.orderId, item.id, changes));
  }

  Future<void> _cancel() async {
    final s = context.orderStrings;
    final scope = context.orderScope;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx(s.cancelOrderConfirm)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tx(s.keepOrder))),
          FilledButton(
            key: const Key('special_order_confirm_cancel'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tx(s.cancelOrder)),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _run(() => scope.orders.updateOrder(scope.storeId, widget.orderId, {'status': 'cancelled'}));
    }
  }

  /// Hands over the verified medicines. When others are still on the way, asks first and
  /// keeps the order open for them; otherwise the order is closed as collected.
  Future<void> _collect(SpecialOrder order) async {
    final s = context.orderStrings;
    final scope = context.orderScope;
    final ready = order.items.where((i) => i.status == 'verified').toList();
    final waiting = order.items.where((i) => i.status != 'verified' && !isDoneItemStatus(i.status)).toList();
    if (ready.isEmpty) return;
    if (waiting.isNotEmpty) {
      final t = Theme.of(context).textTheme;
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tx(s.handOverTitle)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tx(s.handOverNow), style: t.titleSmall),
                for (final item in ready) Text('• ${item.medicineName} × ${item.quantity} ${item.unit}'),
                const SizedBox(height: 12),
                Text(tx(s.stillToCome), style: t.titleSmall),
                for (final item in waiting)
                  Text('• ${item.medicineName} × ${item.quantity} ${item.unit} – ${_statusLine(s, item)}'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tx(s.keepOrder))),
            FilledButton(
              key: const Key('special_order_confirm_hand_over'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(tx(s.handOverCount(ready.length))),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _run(() => scope.orders.collect(scope.storeId, widget.orderId, itemIds: [for (final i in ready) i.id]));
  }

  /// One line per medicine, matching what the customer is told.
  String _statusLine(CustomerOrderStrings s, SpecialOrderItem item) {
    final eta = item.etaDays == null
        ? s.etaNotSet
        : [
            s.etaInDays(item.etaDays!),
            if (item.expectedDate != null && item.etaDays! > 0) s.expectedOn(_date(item.expectedDate!)),
          ].join(' · ');
    return switch (item.status) {
      'verified' => s.verifiedReadyToCollect,
      'arrived' => s.arrivedBeingChecked,
      'delayed' => item.etaDays == null ? s.delayedNoNewDate : s.delayedNowExpected(eta),
      'collected' => s.givenToCustomer,
      'cancelled' => s.cancelledNotNeeded,
      _ => eta,
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    final order = _order;
    final items = order?.items ?? const <SpecialOrderItem>[];
    final hasReady = items.any((i) => i.status == 'verified');
    final othersWaiting = items.any((i) => i.status != 'verified' && !isDoneItemStatus(i.status));
    return Scaffold(
      appBar: AppBar(title: Text(tx(s.orderDetails))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null || order == null
          ? StateMessage(
              icon: Icons.cloud_off_rounded,
              title: s.loadError,
              body: _error ?? '',
              actionLabel: s.retry,
              onAction: () {
                setState(() => _loading = true);
                _load();
              },
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _header(context, order),
                  if (order.isClosed) ...[
                    const SizedBox(height: 12),
                    StatusBanner(text: s.closedOrderBanner, tone: BannerTone.neutral, icon: Icons.lock_outline_rounded),
                  ] else if (order.items.any((i) => i.status == 'collected')) ...[
                    const SizedBox(height: 12),
                    StatusBanner(
                      key: const Key('special_order_partly_collected'),
                      text: s.partlyCollected(
                        order.items.where((i) => i.status == 'collected').length,
                        order.items.where((i) => i.status != 'cancelled').length,
                      ),
                      tone: BannerTone.info,
                      icon: Icons.inventory_2_outlined,
                    ),
                  ],
                  const SizedBox(height: 16),
                  SectionTitle(s.medicines),
                  Card(
                    child: Column(
                      children: [
                        for (final (i, item) in order.items.indexed) ...[
                          if (i > 0) Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
                          _itemTile(context, order, item),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SectionTitle(s.notifyCustomer),
                  for (final kind in MessageKind.values) ...[
                    _notifyButton(context, order, kind),
                    const SizedBox(height: 8),
                  ],
                  const SizedBox(height: 8),
                  SectionTitle(s.messageHistory),
                  if (_messages.isEmpty)
                    Text(tx(s.noMessagesYet), style: Theme.of(context).textTheme.bodyMedium)
                  else
                    Card(
                      child: Column(
                        children: [
                          for (final (i, message) in _messages.indexed) ...[
                            if (i > 0) Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
                            _messageTile(context, message),
                          ],
                        ],
                      ),
                    ),
                  if (!order.isClosed) ...[
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      key: const Key('special_order_mark_collected'),
                      onPressed: hasReady && !_busy ? () => _collect(order) : null,
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: Text(tx(othersWaiting ? s.handOverReady : s.markCollected)),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('special_order_cancel'),
                      onPressed: _busy ? null : _cancel,
                      icon: const Icon(Icons.cancel_outlined),
                      label: Text(tx(s.cancelOrder)),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _header(BuildContext context, SpecialOrder order) {
    final s = context.orderStrings;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final customer = _customer;
    final phone = customer?.mobileMasked ?? customer?.mobile;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tx(customer?.name ?? order.customerId),
                    style: t.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                StatusPill(label: s.orderStatusLabel(order.status), tone: StatusPill.forOrder(order.status)),
              ],
            ),
            if (phone != null) ...[const SizedBox(height: 4), Text(tx(phone), style: t.bodyMedium)],
            if (order.poRef != null) ...[
              const SizedBox(height: 4),
              Text(tx(s.poLabel(order.poRef!)), style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ],
            if (order.note != null) ...[const SizedBox(height: 8), Text(tx(order.note!), style: t.bodyMedium)],
          ],
        ),
      ),
    );
  }

  Widget _itemTile(BuildContext context, SpecialOrder order, SpecialOrderItem item) {
    final s = context.orderStrings;
    final scheme = Theme.of(context).colorScheme;
    final statusLine = _statusLine(s, item);
    final collected = item.status == 'collected';
    final cancelled = item.status == 'cancelled';
    final editable = !order.isClosed && !collected && !_busy;
    final t = Theme.of(context).textTheme;
    return InkWell(
      key: Key('special_order_item_${item.id}'),
      onTap: editable ? () => _editItem(item) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    '${item.medicineName} × ${item.quantity} ${item.unit}',
                    style: t.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: order.isClosed || collected || cancelled ? scheme.onSurfaceVariant : null,
                      decoration: cancelled ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(label: s.itemStatusLabel(item.status), tone: StatusPill.forItem(item.status)),
                if (!order.isClosed && !collected) ...[
                  const SizedBox(width: 4),
                  TextButton.icon(
                    key: Key('special_order_item_edit_${item.id}'),
                    onPressed: editable ? () => _editItem(item) : null,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(tx(s.editStatus)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Text(tx(statusLine), style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            if (item.status == 'delayed' && item.delayNote != null)
              Text(tx(s.reasonLabel(item.delayNote!)), style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  Widget _notifyButton(BuildContext context, SpecialOrder order, MessageKind kind) {
    final s = context.orderStrings;
    final sentBefore = _messages.any((m) => m.kind == kind);
    return OutlinedButton(
      key: Key('special_order_notify_${kind.wire}'),
      onPressed: order.isClosed || _busy ? null : () => _notify(kind),
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      child: Row(
        children: [
          Icon(switch (kind) {
            MessageKind.orderPlaced => Icons.shopping_bag_outlined,
            MessageKind.etaUpdate => Icons.schedule_rounded,
            MessageKind.readyToCollect => Icons.check_circle_outline_rounded,
          }),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tx(s.kindLabel(kind)), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(tx(s.kindHint(kind)), style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          if (sentBefore) const Icon(Icons.done_all_rounded, size: 18),
        ],
      ),
    );
  }

  Widget _messageTile(BuildContext context, SpecialOrderMessage message) {
    final s = context.orderStrings;
    return ExpansionTile(
      title: Text(tx(s.kindLabel(message.kind)), style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text('${_dateTime(message.sentAt)} · ${message.language == 'te' ? 'తెలుగు' : 'English'}'),
      shape: const Border(),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [SelectableText(tx(message.message))],
    );
  }

  static String _date(String iso) {
    final parsed = DateTime.tryParse(iso);
    return parsed == null ? iso : DateFormat('dd-MM-yyyy').format(parsed);
  }

  static String _dateTime(String iso) {
    // Backend times are UTC; a value without a zone (e.g. from SQLite) is treated as UTC too.
    final hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(iso);
    final parsed = DateTime.tryParse(hasZone ? iso : '${iso}Z');
    return parsed == null ? iso : DateFormat('dd-MM-yyyy HH:mm').format(parsed.toLocal());
  }
}

/// Bottom sheet to change one medicine's status, ETA and delay note.
/// Pops with only the fields that changed.
class _ItemEditSheet extends StatefulWidget {
  const _ItemEditSheet({required this.item});

  final SpecialOrderItem item;

  @override
  State<_ItemEditSheet> createState() => _ItemEditSheetState();
}

/// The three choices shown in the editor. "Verified" is not a separate choice:
/// it is "Arrived" + the "Verified by pharmacist" tick.
enum _Choice { ordered, delayed, arrived, cancelled }

class _ItemEditSheetState extends State<_ItemEditSheet> {
  late _Choice _choice = switch (widget.item.status) {
    'delayed' => _Choice.delayed,
    'arrived' || 'verified' => _Choice.arrived,
    'cancelled' => _Choice.cancelled,
    _ => _Choice.ordered,
  };
  late bool _verified = widget.item.status == 'verified';
  late final _arrivesIn = TextEditingController(
    text: widget.item.status == 'ordered' ? (widget.item.etaDays?.toString() ?? '') : '',
  );
  final _delayedBy = TextEditingController();
  late final _reason = TextEditingController(text: widget.item.delayNote ?? '');
  String? _error;

  static DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// The date the medicine is currently expected, if any (never earlier than today).
  DateTime? get _currentExpected {
    final parsed = widget.item.expectedDate == null ? null : DateTime.tryParse(widget.item.expectedDate!);
    if (parsed == null) return null;
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    return day.isBefore(_today) ? _today : day;
  }

  /// "Delayed by N days": N is added to the current expected date (or today if none).
  int? get _delayDays {
    final raw = _delayedBy.text.trim();
    return raw.isEmpty ? null : int.tryParse(raw);
  }

  DateTime? get _newExpected {
    final days = _delayDays;
    if (days == null || days < 1) return null;
    return (_currentExpected ?? _today).add(Duration(days: days));
  }

  @override
  void dispose() {
    _arrivesIn.dispose();
    _delayedBy.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _save() {
    final s = context.orderStrings;
    final item = widget.item;
    final changes = <String, dynamic>{};
    void setIfChanged(String key, Object? value, Object? current) {
      if (value != current) changes[key] = value;
    }

    switch (_choice) {
      case _Choice.ordered:
        final raw = _arrivesIn.text.trim();
        final eta = raw.isEmpty ? null : int.tryParse(raw);
        if (raw.isNotEmpty && (eta == null || eta < 0 || eta > 365)) {
          setState(() => _error = s.invalidDays(0));
          return;
        }
        setIfChanged('status', 'ordered', item.status);
        setIfChanged('eta_days', eta, item.etaDays);
        setIfChanged('delay_note', null, item.delayNote); // no longer delayed
      case _Choice.delayed:
        if (_delayedBy.text.trim().isNotEmpty) {
          final newDate = _newExpected;
          final etaDays = newDate?.difference(_today).inDays;
          if (newDate == null || etaDays == null || etaDays > 365) {
            setState(() => _error = s.invalidDays(1));
            return;
          }
          setIfChanged('eta_days', etaDays, item.etaDays);
        }
        setIfChanged('status', 'delayed', item.status);
        final reason = _reason.text.trim();
        setIfChanged('delay_note', reason.isEmpty ? null : reason, item.delayNote);
      case _Choice.cancelled:
        setIfChanged('status', 'cancelled', item.status);
      case _Choice.arrived:
        setIfChanged('status', _verified ? 'verified' : 'arrived', item.status);
        setIfChanged('delay_note', null, item.delayNote); // it is here now
    }
    Navigator.pop(context, changes.isEmpty ? null : changes);
  }

  String _fmt(DateTime day) => DateFormat('dd-MM-yyyy').format(day);

  Widget _choiceChip(_Choice choice, String status) {
    final s = context.orderStrings;
    return ChoiceChip(
      key: Key('special_order_item_status_$status'),
      label: Text(tx(s.itemStatusLabel(status))),
      selected: _choice == choice,
      onSelected: (_) => setState(() {
        _choice = choice;
        _error = null;
      }),
    );
  }

  List<Widget> _orderedFields() {
    final s = context.orderStrings;
    return [
      TextField(
        key: const Key('special_order_item_eta'),
        controller: _arrivesIn,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: s.etaDays, helperText: s.etaHint, errorText: _error),
      ),
    ];
  }

  List<Widget> _delayedFields() {
    final s = context.orderStrings;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final current = _currentExpected;
    final newDate = _newExpected;
    return [
      Text(
        tx(current == null ? s.noExpectedDateYet : s.currentlyExpected(_fmt(current))),
        style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('special_order_item_delay_days'),
        controller: _delayedBy,
        keyboardType: TextInputType.number,
        onChanged: (_) => setState(() => _error = null),
        decoration: InputDecoration(
          labelText: s.delayedBy,
          helperText: newDate == null ? s.delayedByHint : s.newExpectedDate(_fmt(newDate)),
          errorText: _error,
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('special_order_item_delay_note'),
        controller: _reason,
        maxLength: 240,
        decoration: InputDecoration(labelText: s.delayNote),
      ),
    ];
  }

  List<Widget> _arrivedFields() {
    final s = context.orderStrings;
    return [
      Card(
        child: CheckboxListTile(
          key: const Key('special_order_item_verified'),
          value: _verified,
          onChanged: (value) => setState(() => _verified = value ?? false),
          title: Text(tx(s.verifiedByPharmacist), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(tx(s.verifiedByPharmacistHint)),
          secondary: const Icon(Icons.verified_outlined),
          controlAffinity: ListTileControlAffinity.trailing,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final hint = switch (_choice) {
      _Choice.ordered => s.statusOrderedHint,
      _Choice.delayed => s.statusDelayedHint,
      _Choice.arrived => s.statusArrivedHint,
      _Choice.cancelled => s.statusCancelledHint,
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tx(s.updateMedicine), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('${widget.item.medicineName} × ${widget.item.quantity} ${widget.item.unit}', style: t.bodyLarge),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _choiceChip(_Choice.ordered, 'ordered'),
                _choiceChip(_Choice.delayed, 'delayed'),
                _choiceChip(_Choice.arrived, 'arrived'),
                _choiceChip(_Choice.cancelled, 'cancelled'),
              ],
            ),
            const SizedBox(height: 8),
            Text(tx(hint), style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 16),
            ...switch (_choice) {
              _Choice.ordered => _orderedFields(),
              _Choice.delayed => _delayedFields(),
              _Choice.arrived => _arrivedFields(),
              _Choice.cancelled => const <Widget>[],
            },
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tx(s.cancel))),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(key: const Key('special_order_item_save'), onPressed: _save, child: Text(tx(s.save))),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
