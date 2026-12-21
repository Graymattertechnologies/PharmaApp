import 'package:flutter/material.dart';
import '../l10n/catalog.dart';

import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';

import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../l10n/app_strings.dart';
import '../reminders/bulk_reminder_planner.dart';
import '../reminders/bulk_sender.dart';
import '../reminders/bulk_queue.dart';
import '../reminders/bulk_queue_store.dart';
import '../reminders/reminder_engine.dart';
import '../reminders/reminder_helpers.dart';
import '../reminders/notification_actions.dart';
import '../widgets/notification_bell.dart';
import '../widgets/app_back_header.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import '../widgets/state_views.dart';
import 'customers_list_screen.dart';
import 'messages_log_screen.dart';
import 'udhaar_screen.dart';

class RefillsDueScreen extends StatefulWidget {
  const RefillsDueScreen({super.key});

  @override
  State<RefillsDueScreen> createState() => _RefillsDueScreenState();
}

class _RefillsDueScreenState extends State<RefillsDueScreen>
    with WidgetsBindingObserver {
  String _bucket = 'due';
  bool _loading = true;
  Object? _error;
  List<Refill> _refills = const [];
  Map<String, Customer> _customers = const {};
  BulkReminderPlan _bulkPlan = const BulkReminderPlan(
    recipients: [],
    skipped: [],
  );
  ReminderSettings _reminderSettings = const ReminderSettings();
  bool _resumingQueue = false;
  String? _busyRefillId;
  bool _started = false;
  List<Refill>? _pendingCustomerReminder;
  String _pendingLanguage = 'en';
  int _dueCount = 0;
  int _weekCount = 0;
  bool _confirming = false;
  bool _openingWhatsApp = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      WidgetsBinding.instance.addObserver(this);
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _pendingCustomerReminder != null &&
        mounted) {
      _confirmCustomerReminder(_pendingCustomerReminder!);
    } else if (state == AppLifecycleState.resumed && _started && mounted) {
      _load();
    }
  }

  Future<void> _load() async {
    final api = AppScope.of(context).api;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final refills = await api.listDueRefills(
        AppConfig.storeId,
        bucket: _bucket,
      );
      if (_bucket == 'due') {
        _dueCount = refills.map((refill) => refill.customerId).toSet().length;
      }
      if (_bucket == 'this_week') {
        _weekCount = refills.map((refill) => refill.customerId).toSet().length;
      }
      final loadedSettings = await ReminderSettingsStore.instance.load();
      _reminderSettings = loadedSettings.shopName.isEmpty
          ? ReminderSettings(
              reminderTime: loadedSettings.reminderTime,
              quietHoursStart: loadedSettings.quietHoursStart,
              quietHoursEnd: loadedSettings.quietHoursEnd,
              maxRemindersPerCycle: loadedSettings.maxRemindersPerCycle,
              minHoursBetweenReminders: loadedSettings.minHoursBetweenReminders,
              defaultLanguage: loadedSettings.defaultLanguage,
              shopName: AppConfig.storeName,
              sendingMode: loadedSettings.sendingMode,
            )
          : loadedSettings;
      final thisWeekRefills = _bucket == 'due'
          ? await api.listDueRefills(AppConfig.storeId, bucket: 'this_week')
          : refills;
      final engineRefills = [...refills, ...thisWeekRefills];
      if (_bucket == 'due') {
        _weekCount = thisWeekRefills
            .map((refill) => refill.customerId)
            .toSet()
            .length;
      }
      final ids = engineRefills.map((refill) => refill.customerId).toSet();
      final fetched = await Future.wait(
        ids.map((id) => api.getCustomer(AppConfig.storeId, id)),
      );
      final customers = {for (final customer in fetched) customer.id: customer};
      final plan = BulkReminderPlanner.plan(
        refills
            .map(
              (refill) => BulkRefillCycle(
                id: refill.id,
                customerId: refill.customerId,
                medicineName: refill.medicineName,
                quantity: refill.quantity,
                unit: refill.unit,
                dueDate:
                    DateTime.tryParse(refill.nextDueDate) ?? DateTime.now(),
                remindOffset: refill.remindOffset,
                status: refill.status,
                reminderCount: refill.reminderSendCount,
                lastReminderAt: DateTime.tryParse(
                  refill.reminderLastSentAt ?? '',
                ),
              ),
            )
            .toList(),
        {
          for (final customer in customers.values)
            customer.id: BulkCustomer(
              id: customer.id,
              name: customer.name,
              phone: customer.mobile,
              language: customer.reminderLanguage,
              optedOut: !customer.whatsappConsent,
              deleted: customer.archived,
            ),
        },
        _reminderSettings,
        DateTime.now(),
      );
      if (_bucket == 'due') {
        final alerts = ReminderEngine.findDue(
          now: DateTime.now(),
          cycles: engineRefills
              .map(
                (refill) => BulkRefillCycle(
                  id: refill.id,
                  customerId: refill.customerId,
                  medicineName: refill.medicineName,
                  quantity: refill.quantity,
                  unit: refill.unit,
                  dueDate:
                      DateTime.tryParse(refill.nextDueDate) ?? DateTime.now(),
                  remindOffset: refill.remindOffset,
                  status: refill.status,
                  reminderCount: refill.reminderSendCount,
                  lastReminderAt: DateTime.tryParse(
                    refill.reminderLastSentAt ?? '',
                  ),
                ),
              )
              .toList(),
          customers: {
            for (final customer in customers.values)
              customer.id: BulkCustomer(
                id: customer.id,
                name: customer.name,
                phone: customer.mobile,
                language: customer.reminderLanguage,
                optedOut: !customer.whatsappConsent,
                deleted: customer.archived,
              ),
          },
          settings: _reminderSettings,
        );
        for (final alert in alerts) {
          ReminderNotificationCenter.instance.add(alert);
        }
      }
      if (!mounted) return;
      setState(() {
        _refills = refills;
        _customers = customers;
        _bulkPlan = plan;
        _loading = false;
      });
      if (_bucket == 'due' && !_resumingQueue) {
        final saved = await BulkQueueStore.load();
        if (!mounted || saved == null) return;
        final queue = BulkQueue.decode(saved);
        _resumingQueue = true;
        await GuidedBulkSender(
          navigator: Navigator.of(context),
          api: api,
          settings: _reminderSettings,
        ).resume(queue);
        _resumingQueue = false;
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _startGuidedSend() async {
    if (_bulkPlan.recipients.isEmpty) return;
    final sender = GuidedBulkSender(
      navigator: Navigator.of(context),
      api: AppScope.of(context).api,
      settings: _reminderSettings,
    );
    await sender.start(_bulkPlan.recipients, skipped: _bulkPlan.skipped);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBackHeader(
        backgroundColor: BrandColors.header,
        foregroundColor: Colors.white,
        title: Text(
          tx(strings.refills),
          style: BrandColors.appBar.titleTextStyle,
        ),
        actions: [NotificationBell(strings: strings, onOpenRefill: (_) => _load(), onOpenDue: (_) => _load(), onOpenCustomer: (id) => ReminderNotificationActions.openCustomerProfile(context, AppScope.of(context).api, id), onFixNumber: (id) => ReminderNotificationActions.openCustomerProfile(context, AppScope.of(context).api, id, editPhone: true), onCall: (id) => ReminderNotificationActions.call(context, AppScope.of(context).api, id))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                _filterChip('${strings.due} $_dueCount', 'due'),
                const SizedBox(width: 8),
                _filterChip('${strings.thisWeek} $_weekCount', 'this_week'),
                const SizedBox(width: 8),
                _filterChip(strings.delivered, 'delivered'),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Text(
              tx(strings.remindersNote),
              style: const TextStyle(color: BrandColors.muted, fontSize: 12.5),
            ),
          ),
          Expanded(child: _buildContent(strings)),
          if (_bucket == 'due' && !_loading && _error == null)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: const BoxDecoration(
                color: BrandColors.surface,
                border: Border(top: BorderSide(color: BrandColors.outline)),
              ),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: BrandButtons.main(height: 50),
                  onPressed: _bulkPlan.recipients.isEmpty
                      ? null
                      : _startGuidedSend,
                  child: Text(
                    tx(_bulkPlan.recipients.isEmpty
                        ? strings.noRemindersToSend
                        : strings.sendAll(_bulkPlan.recipients.length)),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: PharmacyBottomNavigation(
        strings: strings,
        selectedIndex: 0,
        onSelected: (index) {
          final navigator = Navigator.of(context);
          if (index == 0) {
            navigator.popUntil((route) => route.isFirst);
          } else if (index == 2) {
            navigator.popUntil((route) => route.isFirst);
            navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => const CustomersListScreen(),
              ),
            );
          } else if (index == 3) {
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()));
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tx(strings.openBookNextRelease))),
            );
          }
        },
      ),
    );
  }

  Widget _buildContent(AppStrings strings) {
    if (_loading) return LoadingView(label: strings.loading);
    if (_error != null) {
      return ErrorRetryView(
        error: _error!,
        retryLabel: strings.retry,
        onRetry: _load,
      );
    }
    if (_refills.isEmpty) {
      return EmptyView(
        message: strings.emptyCustomers,
        icon: Icons.notifications_none,
      );
    }
    final grouped = <String, List<Refill>>{};
    for (final refill in _refills) {
      grouped.putIfAbsent(refill.customerId, () => []).add(refill);
    }
    final customerGroups = grouped.values.toList(growable: false);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        itemCount: customerGroups.length,
        itemBuilder: (context, index) =>
            _customerRefillCard(strings, customerGroups[index]),
      ),
    );
  }

  Widget _filterChip(String label, String value) {
    final selected = _bucket == value;
    return Expanded(
      child: ChoiceChip(
        label: SizedBox(
          width: double.infinity,
          child: Center(
            child: Text(tx(label), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
        selected: selected,
        onSelected: (_) {
          if (_bucket == value) return;
          setState(() => _bucket = value);
          _load();
        },
        selectedColor: BrandColors.primarySurface,
        backgroundColor: BrandColors.surface,
        side: BorderSide(
          color: selected ? BrandColors.primary : BrandColors.outline,
        ),
        labelStyle: TextStyle(
          color: selected ? BrandColors.header : BrandColors.body,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      ),
    );
  }

  Future<void> showBulkSheet(AppStrings strings) async {
    final selected = _bulkPlan.recipients
        .map((entry) => entry.customer.id)
        .toSet();
    var showSkipped = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: BrandColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final entries = _bulkPlan.recipients
              .where((entry) => selected.contains(entry.customer.id))
              .toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .52,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                    child: Text(
                      tx(strings.sendToCustomers(
                        _bulkPlan.recipients.length + _bulkPlan.skipped.length,
                      )),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        ..._bulkPlan.recipients.map(
                          (entry) => CheckboxListTile(
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            value: selected.contains(entry.customer.id),
                            title: Text(tx(entry.customer.name)),
                            subtitle: Text(
                              '${entry.medicines.join(', ')} · ${_dueText(entry, strings)}',
                            ),
                            onChanged: (checked) => setSheetState(() {
                              if (checked == true) {
                                selected.add(entry.customer.id);
                              } else {
                                selected.remove(entry.customer.id);
                              }
                            }),
                          ),
                        ),
                        if (_bulkPlan.skipped.isNotEmpty)
                          ExpansionTile(
                            title: Text(
                              '${strings.skippedCount(_bulkPlan.skipped.length)} · '
                              '${_bulkPlan.skipped.map((entry) => strings.skippedReason(entry.reason)).toSet().join(', ')}',
                            ),
                            initiallyExpanded: showSkipped,
                            onExpansionChanged: (expanded) =>
                                setSheetState(() => showSkipped = expanded),
                            children: _bulkPlan.skipped
                                .map(
                                  (entry) => ListTile(
                                    title: Text(tx(entry.customer.name)),
                                    subtitle: Text(
                                      '${entry.cycle.medicineName} · ${strings.skippedReason(entry.reason)}',
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            style: BrandButtons.main(),
                            onPressed: entries.isEmpty
                                ? null
                                : () async {
                                    final sender = GuidedBulkSender(
                                      navigator: Navigator.of(context),
                                      api: AppScope.of(context).api,
                                      settings: _reminderSettings,
                                    );
                                    Navigator.pop(sheetContext);
                                    await sender.start(entries);
                                    if (mounted) await _load();
                                  },
                            child: Text(tx(strings.startSendingLabel)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton(
                            style: BrandButtons.second(),
                            onPressed: () => Navigator.pop(sheetContext),
                            child: Text(tx(strings.cancel)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _dueText(RecipientEntry entry, AppStrings strings) {
    final today = DateTime.now();
    final daysLate = DateTime(today.year, today.month, today.day)
        .difference(
          DateTime(entry.dueDate.year, entry.dueDate.month, entry.dueDate.day),
        )
        .inDays;
    if (daysLate == 0) return strings.dueToday;
    return daysLate > 0
        ? strings.daysLate(daysLate)
        : strings.dueInDays(-daysLate);
  }

  Future<void> _sendCustomerReminder(List<Refill> refills) async {
    if (refills.isEmpty || _openingWhatsApp) return;
    final customer = _customers[refills.first.customerId];
    if (customer == null) return;
    if (!customer.whatsappConsent) {
      await _showOptedOut(customer);
      return;
    }
    if (PhoneNormalizer.normalize(customer.mobile) == null) {
      await _showInvalidPhone(customer);
      return;
    }
    final strings = AppScope.of(context).strings;
    setState(() => _openingWhatsApp = true);
    _pendingCustomerReminder = refills;
    _pendingLanguage = customer.reminderLanguage;
    final message = buildMessage(
      ReminderCustomerData(
        id: customer.id,
        name: customer.name,
        phone: customer.mobile,
        language: customer.reminderLanguage,
        optedOut: false,
        refills: const [],
      ),
      refills
          .map(
            (refill) => ReminderRefillData(
              id: refill.id,
              medicineName: refill.medicineName,
              quantity: refill.quantity,
              unit: refill.unit,
              repeatDays: refill.repeatDays,
              nextDueDate:
                  DateTime.tryParse(refill.nextDueDate) ?? DateTime.now(),
              reminderOffsetDays: refill.remindOffset,
              status: refill.status,
            ),
          )
          .toList(growable: false),
      _reminderSettings.shopName.isEmpty
          ? AppConfig.storeName
          : _reminderSettings.shopName,
    );
    try {
      final result = await openWhatsAppReminder(customer.mobile, message);
      if (!mounted) return;
      if (result != WhatsAppOpenResult.opened) {
        _pendingCustomerReminder = null;
        final messageText = result == WhatsAppOpenResult.invalidPhone
            ? strings.invalidPhone
            : strings.couldNotOpenWhatsApp;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(messageText))),
        );
      }
    } catch (_) {
      _pendingCustomerReminder = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(strings.couldNotOpenWhatsApp))),
        );
      }
    } finally {
      if (mounted) setState(() => _openingWhatsApp = false);
    }
  }

  Future<void> _confirmCustomerReminder(List<Refill> refills) async {
    if (_confirming || refills.isEmpty || !mounted) return;
    _confirming = true;
    final strings = AppScope.of(context).strings;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: BrandColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tx(strings.didYouSendIt),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      style: BrandButtons.main(),
                      onPressed: () => Navigator.pop(sheetContext, true),
                      child: Text(tx(strings.yesSent)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: BrandButtons.second(),
                      onPressed: () => Navigator.pop(sheetContext, false),
                      child: Text(tx(strings.notYet)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    _pendingCustomerReminder = null;
    _confirming = false;
    if (sent != true || !mounted) return;
    try {
      final first = refills.first;
      await AppScope.of(context).api.recordManualCustomerReminder(
        AppConfig.storeId,
        first.customerId,
        refills.map((refill) => refill.id).toList(growable: false),
        _pendingLanguage,
        'single-' +
            first.id +
            '-' +
            first.reminderSendCount.toString() +
            '-' +
            refills.length.toString(),
        _reminderSettings.reminderTime,
      );
      if (!mounted) return;
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(strings.remindersRecorded(1)))),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(strings.couldNotSaveReminder))),
        );
      }
    }
  }

  Future<void> _showOptedOut(Customer customer) async {
    final strings = AppScope.of(context).strings;
    final agrees = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: BrandColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tx(customer.name + ' ' + strings.optedOutReason)),
              const SizedBox(height: 8),
              Text(tx(strings.optedOutExplanation)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      style: BrandButtons.main(),
                      onPressed: () => Navigator.pop(sheetContext, true),
                      child: Text(tx(strings.agreesAgain)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: BrandButtons.second(),
                      onPressed: () => Navigator.pop(sheetContext, false),
                      child: Text(tx(strings.close)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (agrees != true || !mounted) return;
    await AppScope.of(context).api.updateCustomer(
      AppConfig.storeId,
      customer.id,
      {'whatsapp_consent': true},
    );
    await _load();
  }

  Future<void> _showInvalidPhone(Customer customer) async {
    final strings = AppScope.of(context).strings;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: BrandColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tx(strings.invalidPhone)),
              const SizedBox(height: 8),
              Text(tx(customer.name + ' garu. ' + strings.phoneEditHelp)),
              const SizedBox(height: 8),
              OutlinedButton(
                style: BrandButtons.second(),
                onPressed: () => Navigator.pop(sheetContext),
                child: Text(tx(strings.close)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _callCustomer(Refill refill) async {
    final customer = _customers[refill.customerId];
    if (customer == null) return;
    if (PhoneNormalizer.normalize(customer.mobile) == null) {
      await _showInvalidPhone(customer);
      return;
    }
    final opened = await openPhoneDialer(customer.mobile);
    if (opened) {
      await AppScope.of(context).api.logCall(AppConfig.storeId, refill.id);
    }
  }

  Future<void> _markCustomerGroupDelivered(List<Refill> refills) async {
    if (refills.isEmpty) return;
    setState(() => _busyRefillId = refills.first.id);
    try {
      for (final refill in refills) {
        await AppScope.of(context).api.markDelivered(
          AppConfig.storeId,
          refill.id,
        );
      }
      if (mounted) {
        await _load();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tx(AppScope.of(context).strings.delivered))),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(AppScope.of(context).strings.retry))),
        );
      }
    } finally {
      if (mounted) setState(() => _busyRefillId = null);
    }
  }

  Widget _customerRefillCard(AppStrings strings, List<Refill> refills) {
    final refill = refills.first;
    final customer = _customers[refill.customerId];
    if (customer == null) return const SizedBox.shrink();
    final count = refills
        .map((item) => item.reminderSendCount)
        .fold<int>(0, (current, value) => value > current ? value : current);
    final oldestDue = refills
        .map((item) => DateTime.tryParse(item.nextDueDate) ?? DateTime.now())
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final today = DateTime.now();
    final daysLate = DateTime(today.year, today.month, today.day)
        .difference(DateTime(oldestDue.year, oldestDue.month, oldestDue.day))
        .inDays;
    final isLate = refills.any((item) => item.dueStatus == 'late');
    final status = _bucket == 'delivered'
        ? strings.delivered
        : isLate
        ? strings.lateDays(daysLate.clamp(1, 9999))
        : refill.dueStatus == 'today'
        ? strings.dueToday
        : strings.dueInDays(
            DateTime(oldestDue.year, oldestDue.month, oldestDue.day)
                .difference(DateTime(today.year, today.month, today.day))
                .inDays
                .clamp(0, 9999),
          );
    final canSend = customer.whatsappConsent &&
        PhoneNormalizer.normalize(customer.mobile) != null;
    final noReply = isLate && count >= 3;
    // A reminder already went out today: say so plainly, and make "Send
    // again" the lighter button so Delivered reads as the next real step.
    final sentToday = refills.any((item) {
      final sent = DateTime.tryParse(item.reminderLastSentAt ?? '')?.toLocal();
      return sent != null &&
          sent.year == today.year &&
          sent.month == today.month &&
          sent.day == today.day;
    });
    final shopName = _reminderSettings.shopName.isEmpty
        ? AppConfig.storeName
        : _reminderSettings.shopName;
    final message = buildMessage(
      ReminderCustomerData(
        id: customer.id,
        name: customer.name,
        phone: customer.mobile,
        language: customer.reminderLanguage,
        optedOut: !customer.whatsappConsent,
        refills: const [],
      ),
      refills
          .map(
            (item) => ReminderRefillData(
              id: item.id,
              medicineName: item.medicineName,
              quantity: item.quantity,
              unit: item.unit,
              repeatDays: item.repeatDays,
              nextDueDate:
                  DateTime.tryParse(item.nextDueDate) ?? DateTime.now(),
              reminderOffsetDays: item.remindOffset,
              status: item.status,
            ),
          )
          .toList(growable: false),
      shopName,
    );
    final medicines = refills.map((item) {
      final quantity = item.quantity.toStringAsFixed(
        item.quantity == item.quantity.roundToDouble() ? 0 : 1,
      );
      return item.medicineName + ' (' + quantity + ' ' + item.unit + ')';
    }).join(', ');
    final busy = refills.any((item) => _busyRefillId == item.id);
    return Card(
      color: BrandColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BrandColors.outline),
      ),
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MessagesLogScreen(
              refill: refill,
              customerId: refill.customerId,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  InitialsAvatar(name: refill.customerName, radius: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx(refill.customerHonorific
                              ? refill.customerName + ' ' + strings.garu
                              : refill.customerName),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: BrandColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tx(medicines),
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: BrandColors.body,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusChip(
                    label: status,
                    color: _dueColor(
                      _bucket == 'delivered'
                          ? 'delivered'
                          : isLate
                          ? 'late'
                          : refill.dueStatus,
                    ),
                  ),
                ],
              ),
              if (_bucket != 'delivered') ...[
                const SizedBox(height: 10),
                if (sentToday && !noReply)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Row(
                      key: const Key('refill_sent_today'),
                      children: [
                        const Icon(Icons.check_circle, size: 16, color: BrandColors.success),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            tx(strings.sentToday),
                            style: const TextStyle(
                              fontSize: 13,
                              color: BrandColors.success,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  tx(count == 0
                      ? strings.notRemindedYet
                      : noReply
                      ? strings.reminderSentNoReply(count)
                      : strings.reminderSentCount(count)),
                  style: _smallText,
                ),
                if (!canSend)
                  Text(
                    tx(customer.whatsappConsent
                        ? strings.invalidPhoneReason
                        : strings.optedOutReason),
                    style: _smallText.copyWith(color: BrandColors.warningFg),
                  )
                else ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: BrandColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BrandColors.outline),
                    ),
                    child: Text(
                      tx(message),
                      style: _smallText.copyWith(color: BrandColors.body),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (busy || _openingWhatsApp)
                  const LinearProgressIndicator()
                else if (sentToday && !noReply)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: BrandButtons.second(),
                          key: const Key('refill_send_again'),
                          onPressed: () => _sendCustomerReminder(refills),
                          child: Text(tx(strings.sendAgain)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          style: BrandButtons.main(),
                          onPressed: () => _markCustomerGroupDelivered(refills),
                          child: Text(tx(strings.delivered)),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          style: BrandButtons.main(),
                          onPressed: noReply
                              ? () => _callCustomer(refill)
                              : () => _sendCustomerReminder(refills),
                          child: Text(tx(noReply
                              ? strings.call
                              : count == 0
                              ? strings.sendReminder
                              : strings.sendNow)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          style: BrandButtons.second(),
                          onPressed: () => _markCustomerGroupDelivered(refills),
                          child: Text(tx(strings.delivered)),
                        ),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static const TextStyle _smallText = TextStyle(
    fontSize: 12.5,
    height: 1.35,
    color: BrandColors.muted,
  );

  static Color _dueColor(String? status) => switch (status) {
    'late' => BrandColors.dangerFg,
    'today' => BrandColors.warningFg,
    'delivered' => BrandColors.successFg,
    _ => BrandColors.primary,
  };
}
