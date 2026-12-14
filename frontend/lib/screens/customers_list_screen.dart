import 'dart:async';
import '../l10n/catalog.dart';

import 'package:flutter/material.dart';

import '../core/theme/brand_colors.dart';

import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../reminders/reminder_helpers.dart';
import '../reminders/notification_actions.dart';
import '../widgets/notification_bell.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import 'customer_profile_screen.dart';
import 'udhaar_screen.dart';
import 'refills_due_screen.dart';
import 'add_customer_screen.dart';

class CustomersListScreen extends StatefulWidget {
  const CustomersListScreen({super.key});
  @override
  State<CustomersListScreen> createState() => _CustomersListScreenState();
}

class _CustomersListScreenState extends State<CustomersListScreen>
    with WidgetsBindingObserver {
  String _tab = 'all';
  bool _loading = true;
  String _query = '';
  Timer? _searchDebounce;
  List<CustomerListItem> _all = [];
  List<Refill> _due = [];
  final Map<String, Customer> _customers = {};
  Refill? _pending;
  String _pendingLanguage = 'en';
  ReminderSettings _settings = const ReminderSettings();

  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _pending != null)
      _confirmSingle(_pending!);
  }

  Future<void> _load() async {
    final search = _query.trim();
    setState(() => _loading = true);
    try {
      final api = AppScope.of(context).api;
      final all = await api.listCustomers(
        AppConfig.storeId,
        search: search,
        filter: 'all',
      );
      final due = await api.listDueRefills(AppConfig.storeId, bucket: 'due');
      _settings = await ReminderSettingsStore.instance.load();
      _customers.clear();
      for (final id in due.map((e) => e.customerId).toSet()) {
        _customers[id] = await api.getCustomer(AppConfig.storeId, id);
      }
      if (mounted && search == _query.trim())
        setState(() {
          _all = all.items;
          _due = due;
          _loading = false;
        });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _dueCustomerCount => _due.map((refill) => refill.customerId).toSet().length;
  String _message(Customer c, Refill r) => ReminderMessageBuilder.build(
    c.reminderLanguage,
    c.name,
    [r.medicineName],
    _settings.shopName.isEmpty ? AppConfig.storeName : _settings.shopName,
  );

  Future<void> _send(Refill refill) async {
    final customer = _customers[refill.customerId];
    if (customer == null) return;
    if (!customer.whatsappConsent) {
      await _optedOut(customer);
      return;
    }
    final dueDate = DateTime.tryParse(refill.nextDueDate);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isOverdue = dueDate != null && today.isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day));
    if (isOverdue && refill.reminderSendCount >= 3) {
      await openPhoneDialer(customer.mobile);
      await AppScope.of(context).api.logCall(AppConfig.storeId, refill.id);
      return;
    }
    _pending = refill;
    _pendingLanguage = customer.reminderLanguage;
    final result = await openWhatsAppReminder(
      customer.mobile,
      _message(customer, refill),
    );
    if (!mounted) return;
    if (result != WhatsAppOpenResult.opened) {
      _pending = null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(AppScope.of(context).strings.couldNotOpenWhatsApp))),
      );
    }
  }

  Future<void> _confirmSingle(Refill refill) async {
    if (!mounted || _pending != refill) return;
    _pending = null;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tx(AppScope.of(context).strings.didYouSendIt),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tx(AppScope.of(context).strings.yesSent)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(tx(AppScope.of(context).strings.notYet)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (sent == true && mounted) {
      await AppScope.of(context).api.recordManualReminder(
        AppConfig.storeId,
        refill.id,
        _pendingLanguage,
        '${refill.id}-${refill.reminderSendCount + 1}',
        _settings.reminderTime,
      );
      await _load();
    }
  }

  Future<void> _optedOut(Customer customer) async {
    final agree = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tx(AppScope.of(context).strings.customerOptedOut(customer.name)),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(tx(AppScope.of(context).strings.optedOutExplanation)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tx(AppScope.of(context).strings.agreesAgain)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(tx(AppScope.of(context).strings.close)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (agree == true) {
      await AppScope.of(context).api.updateCustomer(
        AppConfig.storeId,
        customer.id,
        {'whatsapp_consent': true},
      );
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final strings = AppScope.of(context).strings;
    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(
        centerTitle: false,
        backgroundColor: BrandColors.header,
        foregroundColor: Colors.white,
        title: Text(
          '${strings.customers} · ${strings.teluguLabel}',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        actions: [NotificationBell(strings: strings, onOpenRefill: (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RefillsDueScreen())), onOpenDue: (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RefillsDueScreen())), onOpenCustomer: (id) => ReminderNotificationActions.openCustomerProfile(context, AppScope.of(context).api, id), onFixNumber: (id) => ReminderNotificationActions.openCustomerProfile(context, AppScope.of(context).api, id, editPhone: true), onCall: (id) => ReminderNotificationActions.call(context, AppScope.of(context).api, id))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: TextField(
              key: const Key('customer-search'),
              textInputAction: TextInputAction.search,
              onChanged: (value) {
                _query = value;
                _searchDebounce?.cancel();
                _searchDebounce = Timer(
                  const Duration(milliseconds: 250),
                  () {
                    if (mounted) _load();
                  },
                );
              },
              decoration: InputDecoration(
                hintText: strings.searchHint,
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Row(
              children: [
              _chip('all', '${AppScope.of(context).strings.all} ${_all.length}'),
                const SizedBox(width: 6),
              _chip('due', '${AppScope.of(context).strings.refillDue} $_dueCustomerCount'),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _tab == 'all'
                ? _all.isEmpty
                    ? Center(
                        child: Text(
                          tx(_query.trim().isEmpty
                              ? AppScope.of(context).strings.emptyCustomers
                              : AppScope.of(context).strings.noCustomersMatchSearch),
                        ),
                      )
                    : _allList(colors)
                : _dueList(colors),
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _add,
                  child: Text(
                    '+ ${AppScope.of(context).strings.addCustomer}',
                  ),
                ),
              ),
            ),
          ),
          PharmacyBottomNavigation(
            strings: AppScope.of(context).strings,
            selectedIndex: 2,
            onSelected: (index) {
              if (index == 0) Navigator.of(context).popUntil((route) => route.isFirst);
              if (index == 3) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()));
            },
          ),
        ],
      ),
    );
  }

  Widget _chip(String value, String text) {
    final selected = _tab == value;
    final c = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(tx(text)),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.onSurface,
      labelStyle: TextStyle(
        fontSize: 12,
        color: selected ? c.surface : c.onSurface,
      ),
      onSelected: (_) {
        if (value == 'due') {
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RefillsDueScreen()));
        } else {
          setState(() => _tab = value);
        }
      },
    );
  }

  Widget _allList(ColorScheme colors) => ListView.separated(
    padding: const EdgeInsets.all(10),
    itemCount: _all.length,
    separatorBuilder: (_, _) => const SizedBox(height: 8),
    itemBuilder: (_, i) {
      final customer = _all[i];
      final nextDue = DateTime.tryParse(customer.nextDueDate ?? '');
      final now = DateTime.now();
      final daysUntil = nextDue == null
          ? 0
          : DateTime(
              nextDue.year,
              nextDue.month,
              nextDue.day,
            ).difference(DateTime(now.year, now.month, now.day)).inDays;
      final daysLate = daysUntil < 0 ? -daysUntil : 0;
      final status = switch (customer.refillStatus) {
        'today' => AppScope.of(context).strings.dueToday,
        'late' => AppScope.of(context).strings.lateDays(daysLate),
        'this_week' ||
        'upcoming' => AppScope.of(context).strings.dueInDays(daysUntil),
        'none' => AppScope.of(context).strings.newCustomer,
        'delivered' => AppScope.of(context).strings.delivered,
        _ => AppScope.of(context).strings.dueToday,
      };
      return _card(
        colors,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tx(customer.honorific
                        ? '${customer.name} ${AppScope.of(context).strings.garu}'
                        : customer.name),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                _pill(status, colors),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tx([
                customer.medicines.isEmpty
                    ? AppScope.of(context).strings.noRefillsYet
                    : customer.medicines.join(' · '),
                if (customer.mobileMasked != null) customer.mobileMasked!,
              ].join(' · ')),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CustomerProfileScreen(customerId: customer.id, initialName: customer.name))),
      );
    },
  );
  Widget _dueList(ColorScheme colors) => _due.isEmpty
      ? Center(child: Text(tx(AppScope.of(context).strings.noRefillsDue)))
      : ListView.separated(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
          itemCount: _due.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final r = _due[i];
            final c = _customers[r.customerId];
            if (c == null) return const SizedBox.shrink();
            final count = r.reminderSendCount;
            final dueDate = DateTime.tryParse(r.nextDueDate);
            final today = DateTime.now();
            final daysLate = dueDate == null
                ? 0
                : DateTime(today.year, today.month, today.day)
                      .difference(
                        DateTime(dueDate.year, dueDate.month, dueDate.day),
                      )
                      .inDays;
            final late = daysLate > 0;
            final strings = AppScope.of(context).strings;
            final label = count == 0
                ? strings.sendReminder
                : (late && count >= 3 ? strings.call : strings.sendNow);
            final status = count == 0
                ? strings.notRemindedYet
                : (late && count >= 3
                      ? strings.reminderSentNoReply(count)
                      : strings.reminderSentNext(count));
            return _card(
              colors,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tx(c.honorific ? '${c.name} ${strings.garu}' : c.name),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      _pill(
                        late ? strings.lateDays(daysLate) : strings.dueToday,
                        colors,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${r.medicineName} \u00B7 ${r.quantity == r.quantity.roundToDouble() ? r.quantity.toInt() : r.quantity} ${r.unit}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(tx(status), style: Theme.of(context).textTheme.bodySmall),
                  if (!c.whatsappConsent)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TextButton(
                        onPressed: () => _optedOut(c),
                        child: Text(tx(AppScope.of(context).strings.optedOutReason + ' · ' + AppScope.of(context).strings.agreesAgain)),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: FilledButton(
                            onPressed: () => _send(r),
                            child: Text(tx(label)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton(
                            onPressed: () async {
                              await AppScope.of(context).api
                                  .markDelivered(AppConfig.storeId, r.id);
                              await _load();
                            },
                            child: Text(tx(AppScope.of(context).strings.delivered)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
  Widget _card(ColorScheme colors, Widget child, {VoidCallback? onTap}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: colors.outlineVariant),
    ),
    child: onTap == null ? child : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12), child: child),
  );
  Widget _pill(String text, ColorScheme colors) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(tx(text), style: const TextStyle(fontSize: 11)),
  );
  Future<void> _add() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const AddCustomerScreen()));
    await _load();
  }
}
