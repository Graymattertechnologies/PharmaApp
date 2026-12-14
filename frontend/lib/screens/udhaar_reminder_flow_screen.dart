import 'dart:math';
import '../l10n/catalog.dart';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../l10n/app_strings.dart';
import '../reminders/reminder_helpers.dart';
import '../widgets/app_back_header.dart';
import '../reminders/udhaar_reminder_helpers.dart';

class UdhaarReminderSkip {
  const UdhaarReminderSkip({
    required this.customerId,
    required this.customerName,
    required this.reason,
    this.daysAgo,
  });

  final String customerId;
  final String customerName;
  final UdhaarReminderSkipReason reason;
  final int? daysAgo;
}

class UdhaarReminderFlowScreen extends StatefulWidget {
  const UdhaarReminderFlowScreen({
    super.key,
    required this.customers,
    required this.skipped,
    required this.lastReminders,
  });

  final List<UdhaarCustomer> customers;
  final List<UdhaarReminderSkip> skipped;
  final Map<String, DateTime> lastReminders;

  @override
  State<UdhaarReminderFlowScreen> createState() => _UdhaarReminderFlowScreenState();
}

class _UdhaarReminderFlowScreenState extends State<UdhaarReminderFlowScreen> {
  late final String _batchKey;
  late final List<UdhaarReminderSkip> _skipped;
  final List<UdhaarCustomer> _opened = [];
  final Map<String, bool> _checked = {};
  final Set<String> _openingIds = {};
  int _index = 0;
  bool _loading = true;
  bool _review = false;
  bool _saving = false;
  bool _settingsLoaded = false;
  Object? _error;
  UdhaarCustomer? _current;

  @override
  void initState() {
    super.initState();
    _batchKey = 'udhaar-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(0x7fffffff)}';
    _skipped = [...widget.skipped];
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrent());
  }

  UdhaarCustomer _withLiveBalance(UdhaarCustomer customer, double balance) =>
      UdhaarCustomer(
        customerId: customer.customerId,
        customerName: customer.customerName,
        honorific: customer.honorific,
        mobile: customer.mobile,
        reminderLanguage: customer.reminderLanguage,
        whatsappConsent: customer.whatsappConsent,
        archived: customer.archived,
        outstandingBalance: balance,
        pendingSince: customer.pendingSince,
        pendingDays: customer.pendingDays,
        createdAt: customer.createdAt,
      );

  Future<void> _loadCurrent() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; });
    final api = AppScope.of(context).api;
    if (!_settingsLoaded) {
      await ReminderSettingsStore.instance.load();
      _settingsLoaded = true;
    }
    while (_index < widget.customers.length) {
      final listed = widget.customers[_index];
      try {
        final ledger = await api.getUdhaarLedger(AppConfig.storeId, listed.customerId);
        final status = await api.listUdhaarReminderStatus(AppConfig.storeId);
        final latest = status[listed.customerId] ?? widget.lastReminders[listed.customerId];
        final freshSummary = ledger.customer;
        if (ledger.outstandingBalance <= 0 || freshSummary == null) {
          _skipped.add(UdhaarReminderSkip(
            customerId: listed.customerId,
            customerName: listed.customerName,
            reason: UdhaarReminderSkipReason.collected,
          ));
          _index++;
          continue;
        }
        final live = _withLiveBalance(freshSummary, ledger.outstandingBalance);
        final reason = udhaarReminderSkipReason(
          live,
          now: DateTime.now(),
          lastReminderAt: latest,
          requireOverdue: true,
        );
        if (reason != null) {
          _skipped.add(UdhaarReminderSkip(
            customerId: live.customerId,
            customerName: live.customerName,
            reason: reason,
            daysAgo: udhaarReminderDaysAgo(latest, DateTime.now()),
          ));
          _index++;
          continue;
        }
        if (mounted) setState(() { _current = live; _loading = false; });
        return;
      } catch (error) {
        if (mounted) setState(() { _error = error; _loading = false; });
        return;
      }
    }
    if (mounted) {
      setState(() {
        _current = null;
        _loading = false;
        _review = true;
      });
    }
  }

  String _message(UdhaarCustomer customer) => buildUdhaarPaymentReminderMessage(
    language: customer.reminderLanguage,
    customerName: customer.customerName,
    amount: customer.outstandingBalance,
    pendingSince: customer.pendingSince,
    shopName: _shopName,
  );

  String get _shopName {
    final configured = ReminderSettingsStore.instance.current.shopName.trim();
    return configured.isEmpty ? AppConfig.storeName : configured;
  }

  void _openWhatsApp(UdhaarCustomer customer) {
    if (_openingIds.contains(customer.customerId)) return;
    final message = _message(customer);
    // launchUrl runs synchronously from the tap handler before this future is
    // awaited, preserving the browser's external-window gesture.
    final launch = openUdhaarWhatsAppReminder(customer.mobile, message);
    setState(() => _openingIds.add(customer.customerId));
    _finishOpen(customer, launch);
  }

  Future<void> _finishOpen(
    UdhaarCustomer customer,
    Future<WhatsAppOpenResult> launch,
  ) async {
    final strings = AppScope.of(context).strings;
    final result = await launch;
    if (!mounted) return;
    setState(() => _openingIds.remove(customer.customerId));
    if (result != WhatsAppOpenResult.opened) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tx(result == WhatsAppOpenResult.invalidPhone
            ? strings.invalidPhoneReason
            : strings.couldNotOpenWhatsAppPopup)),
      ));
      return;
    }
    _opened.add(customer);
    _checked[customer.customerId] = true;
    _index++;
    await _loadCurrent();
  }

  Future<void> _skipCurrent() async {
    final customer = _current;
    if (customer == null) return;
    _skipped.add(UdhaarReminderSkip(
      customerId: customer.customerId,
      customerName: customer.customerName,
      reason: UdhaarReminderSkipReason.userSkipped,
    ));
    _index++;
    await _loadCurrent();
  }

  Future<void> _confirm() async {
    if (_saving) return;
    setState(() => _saving = true);
    final api = AppScope.of(context).api;
    final messenger = ScaffoldMessenger.of(context);
    final strings = AppScope.of(context).strings;
    var recorded = 0;
    try {
      final statuses = await api.listUdhaarReminderStatus(AppConfig.storeId);
      for (final customer in _opened.where((item) => _checked[item.customerId] == true)) {
        // Re-read collection state immediately before logging. The API also
        // rechecks the same source of truth before inserting the log.
        final ledger = await api.getUdhaarLedger(AppConfig.storeId, customer.customerId);
        if (ledger.outstandingBalance <= 0) {
          _skipped.add(UdhaarReminderSkip(
            customerId: customer.customerId,
            customerName: customer.customerName,
            reason: UdhaarReminderSkipReason.collected,
          ));
          continue;
        }
        final latest = statuses[customer.customerId];
        final daysAgo = udhaarReminderDaysAgo(latest, DateTime.now());
        if (daysAgo != null && daysAgo < UDHAAR_REMINDER_GAP_DAYS) {
          _skipped.add(UdhaarReminderSkip(
            customerId: customer.customerId,
            customerName: customer.customerName,
            reason: UdhaarReminderSkipReason.recentlyReminded,
            daysAgo: daysAgo,
          ));
          continue;
        }
        try {
          await api.recordUdhaarReminder(
            AppConfig.storeId,
            customer.customerId,
            idempotencyKey: '$_batchKey-${customer.customerId}',
          );
          recorded++;
        } on ApiException catch (error) {
          if (error.code == 'UDHAAR_ALREADY_COLLECTED') {
            _skipped.add(UdhaarReminderSkip(
              customerId: customer.customerId,
              customerName: customer.customerName,
              reason: UdhaarReminderSkipReason.collected,
            ));
            continue;
          }
          rethrow;
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(recorded);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        messenger.showSnackBar(SnackBar(content: Text(tx(strings.retry))));
      }
    }
  }

  Widget _skippedPanel(AppStrings strings) {
    if (_skipped.isEmpty) return const SizedBox.shrink();
    return Card(
      child: ExpansionTile(
        title: Text(tx(strings.skippedCustomers)),
        children: [
          for (final row in _skipped)
            ListTile(
              dense: true,
              title: Text(tx(row.customerName)),
              subtitle: Text(tx(udhaarReminderSkipText(
                strings,
                row.reason,
                daysAgo: row.daysAgo,
              ))),
            ),
        ],
      ),
    );
  }

  Widget _reviewPage(AppStrings strings) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(tx(strings.didYouSendIt), style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 6),
      Text(tx(strings.t('అన్‌చెక్ చేస్తే ఆ కస్టమర్‌ను మినహాయిస్తారు', 'Untick anyone you did not send to.'))),
      const SizedBox(height: 8),
      Expanded(
        child: ListView(children: [
          ..._opened.map((customer) => CheckboxListTile(
            value: _checked[customer.customerId] ?? false,
            onChanged: _saving ? null : (value) => setState(() => _checked[customer.customerId] = value ?? false),
            title: Text(tx(customer.customerName)),
            subtitle: Text(tx(_money(customer.outstandingBalance))),
            controlAffinity: ListTileControlAffinity.leading,
          )),
          _skippedPanel(strings),
        ]),
      ),
      Row(children: [
        Expanded(child: FilledButton(
          onPressed: _saving ? null : _confirm,
          child: Text(tx(_saving ? strings.saving : strings.confirmUdhaarReminders)),
        )),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tx(strings.back)),
        )),
      ]),
    ],
  );

  String _money(num value) => '₹${NumberFormat('#,##0.##', 'en_IN').format(value)}';

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final customer = _current;
    return Scaffold(
      appBar: AppBackHeader(title: Text(tx(strings.remindOnWhatsApp))),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(tx(strings.retry)),
                      const SizedBox(height: 8),
                      FilledButton(onPressed: _loadCurrent, child: Text(tx(strings.retry))),
                    ]))
                  : _review
                      ? _reviewPage(strings)
                      : customer == null
                          ? const SizedBox.shrink()
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(tx(strings.progressOf(_index + 1, widget.customers.length)), style: Theme.of(context).textTheme.titleMedium),
                                const SizedBox(height: 8),
                                LinearProgressIndicator(value: (_index + 1) / widget.customers.length),
                                const SizedBox(height: 14),
                                Expanded(child: ListView(children: [
                                  if (_index == 0) _skippedPanel(strings),
                                  Card(child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text(tx(customer.customerName), style: Theme.of(context).textTheme.titleLarge),
                                      const SizedBox(height: 8),
                                      Text('${strings.outstanding}: ${_money(customer.outstandingBalance)}'),
                                      Text('${strings.since} ${formatUdhaarReminderDate(customer.pendingSince)}'),
                                    ]),
                                  )),
                                  const SizedBox(height: 12),
                                  Text(tx(strings.messageReadyToSend), style: Theme.of(context).textTheme.titleMedium),
                                  const SizedBox(height: 6),
                                  Card(child: Padding(padding: const EdgeInsets.all(16), child: SelectableText(tx(_message(customer))))),
                                ])),
                                SizedBox(
                                  height: 48,
                                  child: FilledButton.icon(
                                    onPressed: _openingIds.contains(customer.customerId) ? null : () => _openWhatsApp(customer),
                                    icon: const Icon(Icons.chat_bubble_outline),
                                    label: Text(tx(strings.openWhatsApp)),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                OutlinedButton(
                                  onPressed: _skipCurrent,
                                  child: Text(tx(strings.skipThisCustomer)),
                                ),
                              ],
                            ),
        ),
      ),
    );
  }
}
