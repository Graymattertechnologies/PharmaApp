import 'dart:async';

import 'package:flutter/material.dart';

import '../../../api/api_client.dart';
import '../../../app_config.dart';
import '../../../app_scope.dart';
import '../../../l10n/app_strings.dart';
import '../../../reminders/bulk_queue.dart';
import '../../../reminders/bulk_queue_store.dart';
import '../../../reminders/bulk_reminder_planner.dart';
import '../../../reminders/reminder_helpers.dart';

class GuidedSendingScreen extends StatefulWidget {
  const GuidedSendingScreen({
    super.key,
    required this.entries,
    required this.api,
    required this.settings,
    this.skipped = const [],
    this.restoredQueue,
  });
  final List<RecipientEntry> entries;
  final ApiClient api;
  final ReminderSettings settings;
  final List<SkippedEntry> skipped;
  final BulkQueue? restoredQueue;

  @override
  State<GuidedSendingScreen> createState() => _GuidedSendingScreenState();
}

class _GuidedSendingScreenState extends State<GuidedSendingScreen>
    with WidgetsBindingObserver {
  late final BulkQueue _queue =
      widget.restoredQueue ?? BulkQueue(widget.entries);
  final Set<String> _confirmed = {};
  bool _opening = false;
  bool _confirming = false;
  bool _backgrounded = false;
  bool _showingSummary = false;
  Timer? _resumeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _persist();
    if (_queue.finished) {
      _showingSummary = true;
    } else if (_queue.position > 0) {
      _resumeTimer = Timer(const Duration(seconds: 3), _openCurrent);
    }
  }

  @override
  void dispose() {
    _resumeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      if (_queue.finished) {
        setState(() => _showingSummary = true);
      } else {
        _resumeTimer?.cancel();
        _resumeTimer = Timer(const Duration(seconds: 3), _openCurrent);
      }
    }
  }

  Future<void> _persist() => BulkQueueStore.save(_queue.encode());

  Future<void> _openCurrent() async {
    final entry = _queue.current;
    if (entry == null || _opening) return;
    setState(() => _opening = true);
    final result = await openWhatsAppReminder(
      entry.customer.phone,
      entry.message(widget.settings),
    );
    if (!mounted) return;
    if (result == WhatsAppOpenResult.opened) {
      _confirmed.add(entry.customer.id);
      _queue.opened();
      await _persist();
      setState(() => _opening = false);
      if (_queue.finished) {
        setState(() => _showingSummary = true);
      }
    } else {
      _queue.failed(
        result == WhatsAppOpenResult.invalidPhone
            ? 'invalidPhone'
            : 'couldNotOpenWhatsApp',
      );
      await _persist();
      setState(() => _opening = false);
      _resumeTimer?.cancel();
      _resumeTimer = Timer(const Duration(seconds: 3), _openCurrent);
    }
  }

  void _skipCurrent() {
    _queue.skip();
    _persist();
    setState(() => _showingSummary = _queue.finished);
    if (!_queue.finished) {
      _resumeTimer?.cancel();
      _resumeTimer = Timer(const Duration(seconds: 3), _openCurrent);
    }
  }

  void _beginCountdown() {
    if (!mounted) return;
    setState(() => _showingSummary = _queue.finished);
  }

  Future<void> _confirm() async {
    if (_confirming) return;
    setState(() => _confirming = true);
    final strings = AppScope.of(context).strings;
    final messenger = ScaffoldMessenger.of(context);
    final opened = _queue.recipients.where(
      (entry) =>
          _queue.results[entry.customer.id]?.status == 'opened' &&
          _confirmed.contains(entry.customer.id),
    );
    final customers = opened.toList();
    try {
      for (final entry in customers) {
        await widget.api.recordManualCustomerReminder(
          AppConfig.storeId,
          entry.customer.id,
          entry.cycles.map((cycle) => cycle.id).toList(growable: false),
          entry.customer.language,
          'bulk-' + _queue.idempotencyKey + '-' + entry.customer.id,
          widget.settings.reminderTime,
        );
      }
      await BulkQueueStore.clear();
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text(strings.remindersRecorded(customers.length))),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _confirming = false);
        messenger.showSnackBar(
          SnackBar(content: Text(strings.couldNotSaveReminder)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 48,
        backgroundColor: Theme.of(context).colorScheme.surface,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        titleSpacing: 12,
        title: Text(
          _showingSummary ? strings.confirmSentThese : strings.sendingReminders,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        actions: _showingSummary
            ? null
            : [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: Text(
                      strings.progressOf(
                        _queue.position + 1,
                        _queue.recipients.length,
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
      ),
      body: _showingSummary ? _summary(strings) : _sending(strings),
    );
  }

  Widget _sending(AppStrings strings) {
    final current = _queue.current;
    if (current == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(
            value: (_queue.position + 1) / _queue.recipients.length,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 8),
          Card(
            color: colors.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${current.customer.name} garu',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${current.medicines.join(', ')} · ${_currentDueText(current)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              current.message(widget.settings),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (_queue.position == 0 && widget.skipped.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                strings.skippedCustomersLabel + ' ' +
                    widget.skipped
                        .map((entry) =>
                            entry.customer.name +
                            ' (' +
                            strings.skippedReason(entry.reason) +
                            ')')
                        .join(', '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 8),
          const Spacer(),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: _opening ? null : _openCurrent,
              style: FilledButton.styleFrom(
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.chat_outlined, size: 18),
              label: _opening
                  ? const CircularProgressIndicator()
                  : Text(strings.openWhatsApp),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              textStyle: const TextStyle(decoration: TextDecoration.underline),
            ),
            onPressed: _opening ? null : _skipCurrent,
            child: Text(strings.skipCustomer),
          ),
        ],
      ),
    );
  }

  String _currentDueText(RecipientEntry entry) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(
          DateTime(entry.dueDate.year, entry.dueDate.month, entry.dueDate.day),
        )
        .inDays;
    if (days == 0) return AppScope.of(context).strings.dueToday;
    return days > 0
        ? AppScope.of(context).strings.daysLate(days)
        : AppScope.of(context).strings.dueInDays(-days);
  }

  Widget _summary(AppStrings strings) {
    final opened = _queue.recipients
        .where((entry) => _queue.results[entry.customer.id]?.status == 'opened')
        .toList();
    final notSent = _queue.recipients
        .where(
          (entry) => {
            'skipped',
            'failed',
          }.contains(_queue.results[entry.customer.id]?.status),
        )
        .toList();
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(10),
            children: [
              ...opened.map(
                (entry) => CheckboxListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _confirmed.contains(entry.customer.id),
                  title: Text(
                    entry.customer.name,
                    style: const TextStyle(fontSize: 13),
                  ),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _confirmed.add(entry.customer.id);
                    } else {
                      _confirmed.remove(entry.customer.id);
                    }
                  }),
                ),
              ),
              if (notSent.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                  child: Text(
                    '${strings.notSent}: ${notSent.map((entry) => entry.customer.name).join(', ')} · ${strings.skippedReason(_queue.results[notSent.first.customer.id]?.reason ?? '')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton(
                          onPressed: _confirming ? null : _confirm,
                          style: FilledButton.styleFrom(
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: Text(strings.confirm),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: OutlinedButton(
                          onPressed: () {
                            if (_queue.stopped) {
                              _queue.resume();
                              _persist();
                              _beginCountdown();
                            } else {
                              BulkQueueStore.clear();
                              Navigator.of(context).pop();
                            }
                          },
                          style: OutlinedButton.styleFrom(
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: Text(strings.back),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  strings.thenRemindersRecorded(_confirmed.length),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
