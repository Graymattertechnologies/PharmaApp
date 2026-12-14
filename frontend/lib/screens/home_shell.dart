import 'package:flutter/material.dart';
import '../l10n/catalog.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../reminders/reminder_helpers.dart';
import '../reminders/notification_actions.dart';
import '../reminders/bulk_reminder_planner.dart';
import '../reminders/reminder_engine.dart';
import '../reminders/udhaar_reminder_helpers.dart';
import '../widgets/language_toggle.dart';
import '../widgets/notification_bell.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import 'customers_list_screen.dart';
import 'refills_due_screen.dart';
import 'udhaar_screen.dart';
import 'udhaar_reminder_flow_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  bool _loading = true;
  List<Refill> _due = const [];
  int _sendable = 0;
  int _udhaarReminderCount = 0;
  int _udhaarCustomerCount = 0;
  double _udhaarOutstanding = 0;
  bool _udhaarReminderStatusLoaded = false;
  List<UdhaarCustomer> _udhaarEligibleCustomers = const [];
  List<UdhaarReminderSkip> _udhaarSkippedCustomers = const [];
  Map<String, DateTime> _udhaarReminderStatuses = const {};
  bool _seedChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading) _load();
  }

  Future<void> _load() async {
    try {
      final api = AppScope.of(context).api;
      if (kDebugMode && !_seedChecked) {
        _seedChecked = true;
        final existing = await api.listCustomers(AppConfig.storeId, filter: 'all');
        if (existing.items.isEmpty) await _seedDemo(api);
      }
      final result = await api.listDueRefills(AppConfig.storeId, bucket: 'due');
      final customerDetails = <String, BulkCustomer>{};
      for (final customerId in result.map((r) => r.customerId).toSet()) {
        try {
          final customer = await api.getCustomer(AppConfig.storeId, customerId);
          customerDetails[customerId] = BulkCustomer(
            id: customer.id,
            name: customer.name,
            phone: customer.mobile,
            language: customer.reminderLanguage,
            optedOut: !customer.whatsappConsent,
          );
        } catch (_) {
          // A missing customer cannot be counted as ready to contact.
        }
      }
      final settings = await ReminderSettingsStore.instance.load();
      final cycles = result.map((refill) => BulkRefillCycle(
        id: refill.id,
        customerId: refill.customerId,
        medicineName: refill.medicineName,
        dueDate: DateTime.tryParse(refill.nextDueDate) ?? DateTime.now(),
        remindOffset: refill.remindOffset,
        status: refill.status,
        reminderCount: refill.reminderSendCount,
        lastReminderAt: DateTime.tryParse(refill.reminderLastSentAt ?? ''),
        quantity: refill.quantity,
        unit: refill.unit,
      )).toList(growable: false);
      final alerts = ReminderEngine.findDue(
        now: DateTime.now(),
        cycles: cycles,
        customers: customerDetails,
        settings: settings,
      );
      for (final alert in alerts) {
        ReminderNotificationCenter.instance.add(alert);
      }
      final sendable = BulkReminderPlanner.plan(cycles, customerDetails, settings, DateTime.now()).recipients.length;
      var udhaarCustomerCount = 0;
      var udhaarOutstanding = 0.0;
      var udhaarReminderCount = 0;
      var udhaarReminderStatusLoaded = false;
      var udhaarEligibleCustomers = const <UdhaarCustomer>[];
      var udhaarSkippedCustomers = const <UdhaarReminderSkip>[];
      var udhaarReminderStatuses = const <String, DateTime>{};
      try {
        final udhaar = await api.listUdhaar(AppConfig.storeId);
        final reminderStatuses = await api.listUdhaarReminderStatus(AppConfig.storeId);
        final now = DateTime.now();
        udhaarCustomerCount = udhaar.customerCount;
        udhaarOutstanding = udhaar.totalOutstanding;
        udhaarReminderStatuses = reminderStatuses;
        final eligible = <UdhaarCustomer>[];
        final skipped = <UdhaarReminderSkip>[];
        for (final customer in udhaar.items) {
          final lastReminderAt = reminderStatuses[customer.customerId];
          final reason = udhaarReminderSkipReason(
            customer,
            now: now,
            lastReminderAt: lastReminderAt,
          );
          if (reason == null) {
            eligible.add(customer);
          } else {
            skipped.add(UdhaarReminderSkip(
              customerId: customer.customerId,
              customerName: customer.customerName,
              reason: reason,
              daysAgo: udhaarReminderDaysAgo(lastReminderAt, now),
            ));
          }
        }
        udhaarEligibleCustomers = eligible;
        udhaarSkippedCustomers = skipped;
        udhaarReminderCount = eligible.length;
        udhaarReminderStatusLoaded = true;
      } catch (_) {
        // Keep the Today screen usable if the Udhaar service is unavailable.
      }
      if (mounted) setState(() {
        _due = result;
        _sendable = sendable;
        _udhaarCustomerCount = udhaarCustomerCount;
        _udhaarOutstanding = udhaarOutstanding;
        _udhaarReminderCount = udhaarReminderCount;
        _udhaarReminderStatusLoaded = udhaarReminderStatusLoaded;
        _udhaarEligibleCustomers = udhaarEligibleCustomers;
        _udhaarSkippedCustomers = udhaarSkippedCustomers;
        _udhaarReminderStatuses = udhaarReminderStatuses;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _seedDemo(dynamic api) async {
    try {
      final rows = (jsonDecode(await rootBundle.loadString('assets/demo_customers.json')) as List).cast<Map<String, dynamic>>();
      final today = DateTime.now();
      for (final row in rows) {
        final customer = await api.createCustomer(AppConfig.storeId, {
          'name': row['name'], 'honorific': true, 'mobile': row['mobile'],
          'whatsapp_same': true, 'reminder_language': row['language'],
          'whatsapp_consent': row['consent'],
        });
        final refillIds = <String>[];
        for (final refill in (row['refills'] as List).cast<Map<String, dynamic>>()) {
          final due = DateTime(today.year, today.month, today.day).add(Duration(days: refill['dueOffsetDays'] as int));
          final createdRefill = await api.createRefill(AppConfig.storeId, customer.id, {
            'medicine_id': refill['medicineId'], 'quantity': refill['quantity'], 'unit': 'strip',
            'repeat_days': refill['repeatDays'], 'first_due_date': due.toIso8601String().substring(0, 10),
            'remind_offset': refill['remindOffset'],
          });
          refillIds.add(createdRefill.id);
        }
        final reminderCount = row['reminderCount'] as int? ?? 0;
        for (var index = 0; index < reminderCount; index++) {
          await api.recordManualCustomerReminder(
            AppConfig.storeId,
            customer.id,
            refillIds,
            row['language'] as String,
            'demo-${customer.id}-$index',
            '10:00',
          );
        }
      }
    } catch (_) {
      // Demo data must never prevent the dashboard from opening.
    }
  }

  Future<void> _openRefills() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RefillsDueScreen()));
    if (mounted) _load();
  }

  Future<void> _openUdhaar() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()));
    if (mounted) _load();
  }

  Future<void> _startUdhaarReminders() async {
    final strings = AppScope.of(context).strings;
    if (!_udhaarReminderStatusLoaded) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(strings.reminderStatusUnavailable))),
      );
      return;
    }
    if (_udhaarEligibleCustomers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(strings.noUdhaarRemindersToSend))),
      );
      return;
    }
    final recorded = await Navigator.of(context).push<int>(MaterialPageRoute(
      builder: (_) => UdhaarReminderFlowScreen(
        customers: _udhaarEligibleCustomers,
        skipped: _udhaarSkippedCustomers,
        lastReminders: _udhaarReminderStatuses,
      ),
    ));
    if (!mounted) return;
    if (recorded != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(strings.remindersRecorded(recorded)))),
      );
    }
    await _load();
  }

  void _select(int index) {
    if (index == 2) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CustomersListScreen()));
    } else if (index == 3) {
      _openUdhaar();
    } else if (index == 1) {
      final strings = AppScope.of(context).strings;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(strings.openBookNextRelease))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final count = _due.map((r) => r.customerId).toSet().length;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tx(strings.todayTitle)), actions: [const LanguageToggleButton(), NotificationBell(strings: strings, onOpenRefill: (_) => _openRefills(), onOpenDue: (_) => _openRefills(), onOpenCustomer: (id) => ReminderNotificationActions.openCustomerProfile(context, AppScope.of(context).api, id), onFixNumber: (id) => ReminderNotificationActions.openCustomerProfile(context, AppScope.of(context).api, id, editPhone: true), onCall: (id) => ReminderNotificationActions.call(context, AppScope.of(context).api, id))]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: InkWell(onTap: _openRefills, borderRadius: BorderRadius.circular(12), child: Padding(
          padding: const EdgeInsets.all(18), child: Row(children: [
            Icon(Icons.medication_outlined, color: colors.primary), const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tx(_loading ? strings.loading : strings.dueTodayCount(count)), style: Theme.of(context).textTheme.titleMedium),
              Text(tx(strings.tapToSeeDue), style: Theme.of(context).textTheme.bodySmall),
            ])),
            const Icon(Icons.chevron_right),
          ]),
        ))),
        Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tx(strings.remindersReadyToSend(_loading ? 0 : _sendable)), style: Theme.of(context).textTheme.titleMedium),
          Text(tx(strings.validWhatsAppCustomers), style: Theme.of(context).textTheme.bodySmall),
        ]))),
        Card(
          child: InkWell(
            onTap: _startUdhaarReminders,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(children: [
                Icon(Icons.chat_bubble_outline, color: colors.primary),
                const SizedBox(width: 12),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(_loading
                          ? strings.loading
                          : !_udhaarReminderStatusLoaded
                              ? strings.reminderStatusUnavailable
                              : _udhaarReminderCount > 0
                                  ? strings.sendUdhaarReminders(_udhaarReminderCount)
                                  : strings.noUdhaarRemindersToSend),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '${strings.pendingFrom(_udhaarCustomerCount)} · ${strings.outstanding}: ₹${formatUdhaarReminderAmount(_udhaarOutstanding)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                )),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
        ),
      ]),
      bottomNavigationBar: PharmacyBottomNavigation(strings: strings, selectedIndex: 0, onSelected: _select),
    );
  }
}
