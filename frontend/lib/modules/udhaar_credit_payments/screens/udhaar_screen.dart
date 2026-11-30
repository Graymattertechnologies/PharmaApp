import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../api/api_client.dart';
import '../../../api/models.dart';
import '../../../app_config.dart';
import '../../../app_scope.dart';
import '../../../l10n/app_strings.dart';
import '../../../reminders/reminder_helpers.dart';
import '../../../reminders/udhaar_reminder_helpers.dart';
import '../../../widgets/language_toggle.dart';
import '../../../widgets/pharmacy_bottom_navigation.dart';
import '../../../widgets/app_back_header.dart';
import '../../../screens/customers_list_screen.dart';
import '../../../screens/customer_profile_screen.dart';
import '../../../screens/udhaar_reminder_flow_screen.dart';

String _money(num value) => '\u20B9${NumberFormat('#,##0.##', 'en_IN').format(value)}';
String _prettyDate(String? value) {
  final parsed = DateTime.tryParse(value ?? '');
  return parsed == null ? '—' : DateFormat('d MMM').format(parsed.toLocal());
}

String _prettyDateTime(String? value) {
  final parsed = DateTime.tryParse(value ?? '');
  return parsed == null
      ? '—'
      : DateFormat('d MMM yyyy · h:mm a').format(parsed.toLocal());
}

String _paymentKindLabel(String? value) => switch (value) {
      'FULL_PAYMENT' => 'Full Payment',
      'PART_PAYMENT' => 'Part Payment',
      _ => 'Payment',
    };

String _paymentModeLabel(String? value) => switch (value) {
      'cash' => 'Cash',
      'upi' => 'UPI',
      'other' => 'Other',
      _ => '—',
    };

enum _PaymentKind { part, full }

String _collectionDetails(Map<String, dynamic> row) {
  final amount = _money((row['amount'] as num?)?.toDouble() ?? 0);
  final kind = _paymentKindLabel(row['payment_kind'] as String?);
  final mode = _paymentModeLabel(row['payment_mode'] as String?);
  final timestamp = row['created_at'] as String? ?? row['date'] as String?;
  final note = (row['note'] as String?)?.trim();
  return '$amount · $kind · $mode\n${_prettyDateTime(timestamp)}'
      '${note == null || note.isEmpty ? '' : '\n$note'}';
}

class UdhaarScreen extends StatefulWidget {
  const UdhaarScreen({super.key});

  @override
  State<UdhaarScreen> createState() => _UdhaarScreenState();
}

class _UdhaarScreenState extends State<UdhaarScreen> {
  UdhaarListResult? _data;
  Object? _error;
  bool _loading = true;
  String _sort = 'oldest';
  bool _showHistory = false;
  List<Map<String, dynamic>> _history = const [];
  bool _historyLoading = false;
  Object? _historyError;
  final Set<String> _collectingCustomerIds = {};
  Map<String, DateTime> _reminderStatuses = const {};
  bool _reminderStatusLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_data == null && _loading && _error == null) _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final api = AppScope.of(context).api;
      final result = await api.listUdhaar(AppConfig.storeId);
      Map<String, DateTime> statuses = const {};
      var statusLoaded = false;
      try {
        statuses = await api.listUdhaarReminderStatus(AppConfig.storeId);
        statusLoaded = true;
      } catch (_) {
        // Never offer reminders while the recent-reminder status is unknown.
      }
      if (mounted) setState(() {
        _data = result;
        _reminderStatuses = statuses;
        _reminderStatusLoaded = statusLoaded;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  Future<void> _loadHistory() async {
    setState(() { _historyLoading = true; _historyError = null; });
    try {
      final rows = await AppScope.of(context).api.listCollectionHistory(AppConfig.storeId);
      if (mounted) setState(() { _history = rows; _historyLoading = false; });
    } catch (error) {
      if (mounted) setState(() { _historyError = error; _historyLoading = false; });
    }
  }

  Future<void> _collectPayment(UdhaarCustomer customer) async {
    final api = AppScope.of(context).api;
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _CollectPaymentDialog(
        customerName: customer.customerName,
        strings: AppScope.of(context).strings,
        outstandingBalance: customer.outstandingBalance,
        onSubmit: (payment) async {
          setState(() => _collectingCustomerIds.add(customer.customerId));
          try {
            await api.recordUdhaarPayment(
              AppConfig.storeId,
              customer.customerId,
              {
                'amount': payment.amount,
                'payment_mode': payment.mode,
                'date': DateFormat('yyyy-MM-dd').format(payment.date),
                'note': payment.note.isEmpty ? null : payment.note,
              },
              idempotencyKey: payment.idempotencyKey,
            );
            await _load();
            if (_showHistory) await _loadHistory();
          } finally {
            if (mounted) setState(() => _collectingCustomerIds.remove(customer.customerId));
          }
        },
      ),
    );
    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Payment collected for ${customer.customerName}')),
      );
    }
  }

  Future<void> _add() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AddUdhaarScreen()),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _open(UdhaarCustomer customer) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => UdhaarDetailsScreen(customerId: customer.customerId, initialName: customer.customerName),
    ));
    if (mounted) {
      await _load();
      if (_showHistory) await _loadHistory();
    }
  }

  List<UdhaarCustomer> _bulkEligibleCustomers() {
    final data = _data;
    if (data == null || !_reminderStatusLoaded) return const [];
    final now = DateTime.now();
    return data.items.where((customer) => udhaarReminderSkipReason(
      customer,
      now: now,
      lastReminderAt: _reminderStatuses[customer.customerId],
      requireOverdue: true,
    ) == null).toList(growable: false);
  }

  List<UdhaarReminderSkip> _bulkSkippedCustomers() {
    final data = _data;
    if (data == null || !_reminderStatusLoaded) return const [];
    final now = DateTime.now();
    return data.items.map((customer) {
      final reason = udhaarReminderSkipReason(
        customer,
        now: now,
        lastReminderAt: _reminderStatuses[customer.customerId],
        requireOverdue: true,
      );
      if (reason == null) return null;
      return UdhaarReminderSkip(
        customerId: customer.customerId,
        customerName: customer.customerName,
        reason: reason,
        daysAgo: udhaarReminderDaysAgo(_reminderStatuses[customer.customerId], now),
      );
    }).whereType<UdhaarReminderSkip>().toList(growable: false);
  }

  Future<void> _sendRemindersGuided() async {
    final eligible = _bulkEligibleCustomers();
    if (eligible.isEmpty) return;
    final recorded = await Navigator.of(context).push<int>(MaterialPageRoute(
      builder: (_) => UdhaarReminderFlowScreen(
        customers: eligible,
        skipped: _bulkSkippedCustomers(),
        lastReminders: _reminderStatuses,
      ),
    ));
    if (recorded != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppScope.of(context).strings.remindersRecorded(recorded))),
      );
      await _load();
    }
  }

  void _selectTab(int index) {
    if (index == 0) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (index == 2) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CustomersListScreen()));
    }
  }

  List<UdhaarCustomer> _sortedItems(UdhaarListResult data) {
    final rows = data.items.where((item) => item.outstandingBalance > 0).toList();
    switch (_sort) {
      case 'amount':
        rows.sort((a, b) => b.outstandingBalance.compareTo(a.outstandingBalance));
        break;
      case 'recent':
        rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        break;
      default:
        rows.sort((a, b) {
          final byAge = b.pendingDays.compareTo(a.pendingDays);
          return byAge != 0 ? byAge : b.outstandingBalance.compareTo(a.outstandingBalance);
        });
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final colors = Theme.of(context).colorScheme;
    final data = _data;
    return Scaffold(
      appBar: AppBar(title: Text(strings.udhaarBook), actions: const [LanguageToggleButton()]),
      body: _loading && data == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && data == null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${strings.offline}: $_error', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: Text(strings.retry)),
                ]))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 72),
                    children: [
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Active Udhaar')),
                          ButtonSegment(value: true, label: Text('Collection History')),
                        ],
                        selected: {_showHistory},
                        onSelectionChanged: (selection) {
                          setState(() => _showHistory = selection.first);
                          if (_showHistory) _loadHistory();
                        },
                      ),
                      const SizedBox(height: 14),
                      if (_showHistory)
                        if (_historyLoading && _history.isEmpty)
                          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                        else if (_historyError != null && _history.isEmpty)
                          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
                            Text('Could not load Collection History: $_historyError'),
                            TextButton(onPressed: _loadHistory, child: const Text('Retry')),
                          ])))
                        else if (_history.isEmpty)
                          const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No collections recorded yet')))
                        else
                          ..._history.map((row) => Card(child: ListTile(
                            leading: const Icon(Icons.payments_outlined),
                            title: Text((row['customer_name'] as String?)?.trim().isNotEmpty == true
                                ? row['customer_name'] as String
                                : (row['customer_id'] as String? ?? 'Customer')),
                            subtitle: Text(_collectionDetails(row)),
                            isThreeLine: (row['note'] as String?)?.trim().isNotEmpty == true,
                          )))
                      else ...[
                      _summaryCard(context, data!),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(child: Text(strings.t('Outstanding customers', 'Outstanding customers'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                        DropdownButton<String>(
                          value: _sort,
                          underline: const SizedBox.shrink(),
                          items: [
                            DropdownMenuItem(value: 'oldest', child: Text(strings.mostOverdue)),
                            DropdownMenuItem(value: 'amount', child: Text(strings.highestAmount)),
                            DropdownMenuItem(value: 'recent', child: Text(strings.recentlyAdded)),
                          ],
                          onChanged: (value) { if (value != null) setState(() => _sort = value); },
                        ),
                      ]),
                      const SizedBox(height: 8),
                      if (data.items.isEmpty)
                        Card(child: Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(strings.noOutstandingUdhaar))))
                      else
                        ..._sortedItems(data).map((customer) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _customerTile(context, customer, data.overdueAfterDays),
                        )),
                      if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text('Could not refresh: $_error', style: TextStyle(color: colors.error))),
                      ],
                    ],
                  ),
                ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (data != null && !_showHistory)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _bulkEligibleCustomers().isEmpty ? null : _sendRemindersGuided,
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(_bulkEligibleCustomers().isEmpty
                        ? strings.noUdhaarRemindersToSend
                        : strings.sendUdhaarReminders(_bulkEligibleCustomers().length)),
                  ),
                ),
              ),
            ),
          PharmacyBottomNavigation(strings: strings, selectedIndex: 3, onSelected: _selectTab),
        ],
      ),
    );
  }

  Widget _summaryCard(BuildContext context, UdhaarListResult data) {
    final colors = Theme.of(context).colorScheme;
    final strings = AppScope.of(context).strings;
    return Card(
      margin: EdgeInsets.zero,
      color: colors.primary,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(strings.pendingFrom(data.customerCount), style: TextStyle(color: colors.onPrimary.withValues(alpha: .9)))),
            FilledButton.tonalIcon(onPressed: _add, icon: const Icon(Icons.add, size: 18), label: Text(strings.add)),
          ]),
          const SizedBox(height: 8),
          Text(_money(data.totalOutstanding), style: TextStyle(color: colors.onPrimary, fontSize: 30, fontWeight: FontWeight.w800)),
          if (data.overdueCount > 0) ...[
            const SizedBox(height: 8),
            Text(strings.t('${data.overdueCount} overdue over ${data.overdueAfterDays} days', '${data.overdueCount} overdue over ${data.overdueAfterDays} days'), style: TextStyle(color: colors.onPrimary.withValues(alpha: .88))),
          ],
        ]),
      ),
    );
  }

  Widget _customerTile(BuildContext context, UdhaarCustomer customer, int overdueAfterDays) {
    final colors = Theme.of(context).colorScheme;
    final strings = AppScope.of(context).strings;
    final overdue = customer.pendingDays >= overdueAfterDays;
    final remindedDays = udhaarReminderDaysAgo(
      _reminderStatuses[customer.customerId],
      DateTime.now(),
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _open(customer),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(customer.customerName, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if ((customer.address ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(Icons.location_on_outlined, size: 13, color: colors.onSurfaceVariant),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            customer.address!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text('Outstanding: ${_money(customer.outstandingBalance)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('${strings.since} ${_prettyDate(customer.pendingSince)} · ${strings.daysPending(customer.pendingDays)}', style: TextStyle(color: overdue ? colors.error : colors.onSurfaceVariant, fontSize: 12)),
                  if (remindedDays != null)
                    Text(strings.remindedDaysAgo(remindedDays), style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12)),
                ]),
              ),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: customer.outstandingBalance <= 0 || _collectingCustomerIds.contains(customer.customerId)
                ? null
                : () => _collectPayment(customer),
            child: _collectingCustomerIds.contains(customer.customerId)
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Paid'),
          ),
        ]),
      ),
    );
  }
}

class AddUdhaarScreen extends StatefulWidget {
  const AddUdhaarScreen({super.key});

  @override
  State<AddUdhaarScreen> createState() => _AddUdhaarScreenState();
}

class _CustomerDraft {
  const _CustomerDraft(
    this.name,
    this.mobile, {
    this.houseNo = '',
    this.streetArea = '',
    this.villageTown = '',
    this.city = '',
    this.pinCode = '',
  });

  final String name;
  final String mobile;
  final String houseNo;
  final String streetArea;
  final String villageTown;
  final String city;
  final String pinCode;

  String? get formattedAddress {
    final parts = [houseNo, streetArea, villageTown, city]
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    var joined = parts.join(', ');
    final pin = pinCode.trim();
    if (pin.isNotEmpty) {
      joined = joined.isEmpty ? pin : '$joined - $pin';
    }
    return joined.isEmpty ? null : joined;
  }
}

class _AddCustomerDialog extends StatefulWidget {
  const _AddCustomerDialog({
    required this.strings,
    this.isEditAddress = false,
    this.initialName = '',
    this.initialMobile = '',
    this.initialHouseNo = '',
    this.initialStreetArea = '',
    this.initialVillageTown = '',
    this.initialCity = '',
    this.initialPinCode = '',
    this.initialAddress = '',
  });

  final AppStrings strings;
  final bool isEditAddress;
  final String initialName;
  final String initialMobile;
  final String initialHouseNo;
  final String initialStreetArea;
  final String initialVillageTown;
  final String initialCity;
  final String initialPinCode;
  final String initialAddress;

  @override
  State<_AddCustomerDialog> createState() => _AddCustomerDialogState();
}

class _AddCustomerDialogState extends State<_AddCustomerDialog> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _houseNo;
  late final TextEditingController _streetArea;
  late final TextEditingController _villageTown;
  late final TextEditingController _city;
  late final TextEditingController _pinCode;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initialName);
    _phone = TextEditingController(text: widget.initialMobile);
    _houseNo = TextEditingController(text: widget.initialHouseNo);
    _streetArea = TextEditingController(
      text: widget.initialStreetArea.isNotEmpty
          ? widget.initialStreetArea
          : (widget.initialHouseNo.isEmpty &&
                  widget.initialVillageTown.isEmpty &&
                  widget.initialCity.isEmpty
              ? widget.initialAddress
              : ''),
    );
    _villageTown = TextEditingController(text: widget.initialVillageTown);
    _city = TextEditingController(text: widget.initialCity);
    _pinCode = TextEditingController(text: widget.initialPinCode);
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _houseNo.dispose();
    _streetArea.dispose();
    _villageTown.dispose();
    _city.dispose();
    _pinCode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AlertDialog(
      title: Text(widget.isEditAddress ? 'Edit customer address' : strings.addNewCustomer),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.isEditAddress) ...[
              TextField(
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(labelText: strings.name),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: strings.phoneNumber, hintText: '9876543210'),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              'Address details',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _houseNo,
              decoration: const InputDecoration(
                labelText: 'House / Door Number',
                hintText: 'e.g. 12-4-56',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _streetArea,
              decoration: const InputDecoration(
                labelText: 'Street / Area',
                hintText: 'e.g. MG Road, Gandhi Nagar',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _villageTown,
              decoration: const InputDecoration(
                labelText: 'Village / Town',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _city,
                    decoration: const InputDecoration(labelText: 'City'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _pinCode,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'PIN Code',
                      counterText: '',
                    ),
                  ),
                ),
              ],
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(strings.cancel)),
        FilledButton(
          onPressed: () {
            final customerName = _name.text.trim();
            final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
            final pin = _pinCode.text.replaceAll(RegExp(r'\D'), '');
            if (!widget.isEditAddress && customerName.isEmpty) {
              setState(() => _validationError = 'Customer name is required.');
              return;
            }
            if (!widget.isEditAddress &&
                digits.isNotEmpty &&
                !RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
              setState(() => _validationError = 'Enter a valid 10-digit mobile number.');
              return;
            }
            if (pin.isNotEmpty && pin.length != 6) {
              setState(() => _validationError = 'PIN code must be 6 digits.');
              return;
            }
            Navigator.pop(
              context,
              _CustomerDraft(
                customerName,
                digits,
                houseNo: _houseNo.text.trim(),
                streetArea: _streetArea.text.trim(),
                villageTown: _villageTown.text.trim(),
                city: _city.text.trim(),
                pinCode: pin,
              ),
            );
          },
          child: Text(strings.save),
        ),
      ],
    );
  }
}

class _AddUdhaarScreenState extends State<AddUdhaarScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  List<CustomerListItem> _customers = const [];
  String? _customerId;
  DateTime _date = DateTime.now();
  bool _loading = true;
  bool _saving = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) { _started = true; _loadCustomers(); }
  }
  @override
  void dispose() { _amount.dispose(); _note.dispose(); super.dispose(); }

  Future<void> _loadCustomers({String? selectId}) async {
    try {
      final result = await AppScope.of(context).api.listCustomers(AppConfig.storeId, filter: 'all');
      if (mounted) {
        setState(() {
          _customers = result.items;
          if (selectId != null) _customerId = selectId;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) { setState(() => _loading = false); _toast(error.toString()); }
    }
  }

  Future<void> _addCustomer() async {
    final strings = AppScope.of(context).strings;
    final draft = await showDialog<_CustomerDraft>(
      context: context,
      builder: (_) => _AddCustomerDialog(strings: strings),
    );
    if (draft == null || !mounted) return;
    final customerName = draft.name;
    final digits = draft.mobile.replaceAll(RegExp(r'\D'), '');
    CustomerListItem? existing;
    for (final savedCustomer in _customers) {
      if (savedCustomer.name.trim().toLowerCase() == customerName.toLowerCase()) {
        existing = savedCustomer;
        break;
      }
    }
    if (existing != null) {
      setState(() => _customerId = existing!.id);
      _toast(strings.t('Customer already exists; selected the saved record.', 'Customer already exists; selected the saved record.'));
      return;
    }
    try {
      final customer = await AppScope.of(context).api.createCustomer(AppConfig.storeId, {
        'name': customerName,
        'honorific': true,
        'mobile': digits.isEmpty ? null : digits,
        'whatsapp_same': digits.isNotEmpty,
        'reminder_language': strings.isTelugu ? 'te' : 'en',
        'whatsapp_consent': digits.isNotEmpty,
        if (draft.formattedAddress != null) 'address': draft.formattedAddress,
        if (draft.houseNo.isNotEmpty) 'house_no': draft.houseNo,
        if (draft.streetArea.isNotEmpty) 'street_area': draft.streetArea,
        if (draft.villageTown.isNotEmpty) 'village_town': draft.villageTown,
        if (draft.city.isNotEmpty) 'city': draft.city,
        if (draft.pinCode.isNotEmpty) 'pin_code': draft.pinCode,
      });
      if (mounted) await _loadCustomers(selectId: customer.id);
    } catch (error) {
      if (mounted) _toast(error.toString());
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    final customerId = _customerId;
    final amount = double.tryParse(_amount.text.trim());
    if (customerId == null || amount == null || amount <= 0 || _saving) return;
    setState(() => _saving = true);
    try {
      await AppScope.of(context).api.createUdhaar(AppConfig.storeId, customerId, {
        'amount': amount,
        'date': DateFormat('yyyy-MM-dd').format(_date),
        'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) _toast(error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    return Scaffold(
      appBar: AppBackHeader(title: Text(strings.addUdhaar), actions: const [LanguageToggleButton()]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              Row(children: [
                Expanded(child: DropdownButtonFormField<String>(
                  initialValue: _customerId,
                  decoration: InputDecoration(labelText: strings.selectCustomer, border: const OutlineInputBorder()),
                  items: _customers.map((customer) => DropdownMenuItem(value: customer.id, child: Text(customer.name, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (value) => setState(() => _customerId = value),
                )),
                IconButton(onPressed: _addCustomer, tooltip: strings.addNewCustomer, icon: const Icon(Icons.person_add_alt_1)),
              ]),
              if (_customerId != null)
                Builder(builder: (context) {
                  CustomerListItem? selected;
                  for (final c in _customers) {
                    if (c.id == _customerId) {
                      selected = c;
                      break;
                    }
                  }
                  final addr = selected?.address?.trim() ?? '';
                  if (addr.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        Icon(Icons.location_on_outlined, size: 15, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            addr,
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 18),
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: '${strings.amount} (\u20B9)', prefixText: '\u20B9 ', border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(onPressed: _pickDate, icon: const Icon(Icons.calendar_today_outlined), label: Text('${strings.date}: ${DateFormat('d MMM yyyy').format(_date)}')),
              const SizedBox(height: 14),
              TextField(controller: _note, maxLength: 500, decoration: InputDecoration(labelText: strings.noteOptional, hintText: strings.creditNoteHint, border: const OutlineInputBorder())),
            ]),
      bottomNavigationBar: SafeArea(child: Padding(
        padding: const EdgeInsets.all(14),
        child: SizedBox(height: 48, child: FilledButton(
          onPressed: !_loading && _customerId != null && _amount.text.trim().isNotEmpty && !_saving ? _save : null,
          child: Text(_saving ? strings.saving : strings.addUdhaar),
        )),
      )),
    );
  }
}

class _PaymentDraft {
  const _PaymentDraft(this.amount, this.date, this.note, this.mode, this.kind, this.idempotencyKey);

  final double amount;
  final DateTime date;
  final String note;
  final String mode;
  final _PaymentKind kind;
  final String idempotencyKey;
}

class _CollectPaymentDialog extends StatefulWidget {
  const _CollectPaymentDialog({
    required this.customerName,
    required this.strings,
    required this.outstandingBalance,
    required this.onSubmit,
  });

  final String customerName;
  final AppStrings strings;
  final double outstandingBalance;
  final Future<void> Function(_PaymentDraft payment) onSubmit;

  @override
  State<_CollectPaymentDialog> createState() => _CollectPaymentDialogState();
}

class _CollectPaymentDialogState extends State<_CollectPaymentDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  String _mode = 'cash';
  _PaymentKind _kind = _PaymentKind.part;
  bool _saving = false;
  bool _submitted = false;
  String? _apiError;
  final String _idempotencyKey = 'udhaar-pay-${DateTime.now().microsecondsSinceEpoch}';

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  String? get _amountError {
    if (!_submitted || _kind == _PaymentKind.full) return null;
    final amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) return 'Enter an amount greater than zero.';
    if (amount >= widget.outstandingBalance) {
      return 'Part payment must be less than the outstanding balance. Choose Full Payment to settle it.';
    }
    return null;
  }

  Future<void> _submit() async {
    setState(() { _submitted = true; _apiError = null; });
    final amount = _kind == _PaymentKind.full
        ? widget.outstandingBalance
        : double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0 || amount > widget.outstandingBalance ||
        (_kind == _PaymentKind.part && amount >= widget.outstandingBalance)) {
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.onSubmit(_PaymentDraft(
        amount,
        _date,
        _note.text.trim(),
        _mode,
        _kind,
        _idempotencyKey,
      ));
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _apiError = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final amount = _kind == _PaymentKind.full
        ? widget.outstandingBalance
        : double.tryParse(_amount.text.trim()) ?? 0;
    return AlertDialog(
      title: const Text('Collect Payment'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Customer: ${widget.customerName}', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('Outstanding: ${_money(widget.outstandingBalance)}'),
        const SizedBox(height: 12),
        SegmentedButton<_PaymentKind>(
          segments: const [
            ButtonSegment(value: _PaymentKind.part, label: Text('Part Payment')),
            ButtonSegment(value: _PaymentKind.full, label: Text('Full Payment')),
          ],
          selected: {_kind},
          onSelectionChanged: _saving ? null : (value) => setState(() { _kind = value.first; _submitted = false; }),
        ),
        if (_kind == _PaymentKind.part) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
            decoration: InputDecoration(labelText: 'Amount Paid', prefixText: '\u20B9 ', errorText: _amountError),
          ),
        ] else ...[
          const SizedBox(height: 12),
          Text('Full Payment: ${_money(widget.outstandingBalance)}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _mode,
          decoration: const InputDecoration(labelText: 'Payment Mode'),
          items: const [
            DropdownMenuItem(value: 'cash', child: Text('Cash')),
            DropdownMenuItem(value: 'upi', child: Text('UPI')),
            DropdownMenuItem(value: 'other', child: Text('Other')),
          ],
          onChanged: _saving ? null : (value) { if (value != null) setState(() => _mode = value); },
        ),
        TextButton.icon(
          onPressed: _pickDate,
          icon: const Icon(Icons.calendar_today_outlined),
          label: Text('${strings.date}: ${DateFormat('d MMM yyyy').format(_date)}'),
        ),
        TextField(controller: _note, enabled: !_saving, decoration: InputDecoration(labelText: strings.noteOptional)),
        if (_apiError != null) ...[
          const SizedBox(height: 8),
          Text(_apiError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text(strings.cancel)),
        FilledButton.icon(
          onPressed: _saving ? null : _submit,
          icon: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.payments_outlined),
          label: Text(_saving ? strings.saving : 'Collect ${_money(amount)}'),
        ),
      ],
    );
  }
}

class UdhaarDetailsScreen extends StatefulWidget {
  const UdhaarDetailsScreen({super.key, required this.customerId, required this.initialName});

  final String customerId;
  final String initialName;

  @override
  State<UdhaarDetailsScreen> createState() => _UdhaarDetailsScreenState();
}

class _UdhaarDetailsScreenState extends State<UdhaarDetailsScreen> {
  UdhaarLedger? _ledger;
  DateTime? _lastReminderAt;
  bool _reminderStatusLoaded = false;
  bool _sendingReminder = false;
  bool _loading = true;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) { _started = true; _load(); }
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final api = AppScope.of(context).api;
      final result = await api.getUdhaarLedger(AppConfig.storeId, widget.customerId);
      DateTime? lastReminderAt;
      var statusLoaded = false;
      try {
        lastReminderAt = (await api.listUdhaarReminderStatus(AppConfig.storeId))[widget.customerId];
        statusLoaded = true;
      } catch (_) {
        // Leave reminder actions disabled until the latest reminder status is known.
      }
      await ReminderSettingsStore.instance.load();
      if (mounted) setState(() {
        _ledger = result;
        _lastReminderAt = lastReminderAt;
        _reminderStatusLoaded = statusLoaded;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  Future<void> _recordPayment() async {
    final ledger = _ledger;
    if (ledger == null || ledger.outstandingBalance <= 0) return;
    final strings = AppScope.of(context).strings;
    final customerName = ledger.customer?.customerName ?? widget.initialName;
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _CollectPaymentDialog(
        customerName: customerName,
        strings: strings,
        outstandingBalance: ledger.outstandingBalance,
        onSubmit: (payment) async {
          await AppScope.of(context).api.recordUdhaarPayment(
            AppConfig.storeId,
            widget.customerId,
            {
              'amount': payment.amount,
              'payment_mode': payment.mode,
              'date': DateFormat('yyyy-MM-dd').format(payment.date),
              'note': payment.note.isEmpty ? null : payment.note,
            },
            idempotencyKey: payment.idempotencyKey,
          );
          await _load();
        },
      ),
    );
    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Payment collected for $customerName')),
      );
    }
  }

  Future<void> _showOptedOutReminderSheet(UdhaarCustomer customer) async {
    final strings = AppScope.of(context).strings;
    final agreedAgain = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(strings.optedOutReminder),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: FilledButton(
              onPressed: () => Navigator.pop(sheet, true),
              child: Text(strings.agreesAgain),
            )),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(
              onPressed: () => Navigator.pop(sheet, false),
              child: Text(strings.close),
            )),
          ]),
        ]),
      )),
    );
    if (agreedAgain != true || !mounted) return;
    try {
      await AppScope.of(context).api.updateCustomer(
        AppConfig.storeId,
        customer.customerId,
        {'whatsapp_consent': true},
      );
      await _load();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.retry)),
      );
    }
  }

  Future<void> _showInvalidPhoneReminderSheet(UdhaarCustomer customer) async {
    final strings = AppScope.of(context).strings;
    final edit = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(strings.invalidPhoneReason),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: FilledButton(
            onPressed: () => Navigator.pop(sheet, true),
            child: Text(strings.editCustomer),
          )),
          TextButton(onPressed: () => Navigator.pop(sheet, false), child: Text(strings.close)),
        ]),
      )),
    );
    if (edit != true || !mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => CustomerProfileScreen(
        customerId: customer.customerId,
        initialName: customer.customerName,
        startPhoneEdit: true,
      ),
    ));
    if (mounted) await _load();
  }

  Future<bool> _confirmSendAgain(int daysAgo) async {
    final strings = AppScope.of(context).strings;
    return await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(strings.alreadyRemindedSendAgain(daysAgo)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: FilledButton(
              onPressed: () => Navigator.pop(sheet, true),
              child: Text(strings.sendAgain),
            )),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(
              onPressed: () => Navigator.pop(sheet, false),
              child: Text(strings.cancel),
            )),
          ]),
        ]),
      )),
    ) ?? false;
  }

  Future<bool> _askDidSend() async {
    final strings = AppScope.of(context).strings;
    return await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(strings.didYouSendIt),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: FilledButton(
              onPressed: () => Navigator.pop(sheet, true),
              child: Text(strings.yesSent),
            )),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(
              onPressed: () => Navigator.pop(sheet, false),
              child: Text(strings.notYet),
            )),
          ]),
        ]),
      )),
    ) ?? false;
  }

  Future<void> _sendUdhaarReminder() async {
    final ledger = _ledger;
    final customer = ledger?.customer;
    final strings = AppScope.of(context).strings;
    if (ledger == null || customer == null || _sendingReminder) return;
    if (ledger.outstandingBalance <= 0) return;
    if (!_reminderStatusLoaded) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.reminderStatusUnavailable)),
      );
      return;
    }
    if (!customer.whatsappConsent) {
      await _showOptedOutReminderSheet(customer);
      return;
    }
    if (PhoneNormalizer.normalizeUdhaar(customer.mobile) == null) {
      await _showInvalidPhoneReminderSheet(customer);
      return;
    }
    final daysAgo = udhaarReminderDaysAgo(_lastReminderAt, DateTime.now());
    if (daysAgo != null && daysAgo < UDHAAR_REMINDER_GAP_DAYS &&
        !await _confirmSendAgain(daysAgo)) return;

    final message = buildUdhaarPaymentReminderMessage(
      language: customer.reminderLanguage,
      customerName: customer.customerName,
      amount: ledger.outstandingBalance,
      pendingSince: customer.pendingSince,
      shopName: _shopName,
    );
    setState(() => _sendingReminder = true);
    // This opens from the tap gesture before any await, as required on web.
    final launch = openUdhaarWhatsAppReminder(customer.mobile, message);
    try {
      final result = await launch;
      if (!mounted) return;
      if (result != WhatsAppOpenResult.opened) {
        if (result == WhatsAppOpenResult.invalidPhone) {
          await _showInvalidPhoneReminderSheet(customer);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(strings.couldNotOpenWhatsAppPopup)),
          );
        }
        return;
      }
      if (!await _askDidSend() || !mounted) return;
      try {
        await AppScope.of(context).api.recordUdhaarReminder(
          AppConfig.storeId,
          customer.customerId,
          idempotencyKey: 'udhaar-single-${customer.customerId}-${DateTime.now().microsecondsSinceEpoch}',
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.remindersRecorded(1))),
        );
        await _load();
      } on ApiException catch (error) {
        if (!mounted) return;
        if (error.code == 'UDHAAR_ALREADY_COLLECTED') {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(strings.alreadyCollected)),
          );
          await _load();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(strings.retry)));
        }
      }
    } finally {
      if (mounted) setState(() => _sendingReminder = false);
    }
  }

  Widget _reminderMessageCard(AppStrings strings, UdhaarLedger ledger) {
    final customer = ledger.customer;
    final colors = Theme.of(context).colorScheme;
    String detail;
    Widget? editButton;
    if (ledger.outstandingBalance <= 0) {
      detail = strings.udhaarCollectedNothingPending;
    } else if (customer == null) {
      detail = strings.retry;
    } else if (!customer.whatsappConsent) {
      detail = strings.optedOutReminder;
    } else if (PhoneNormalizer.normalizeUdhaar(customer.mobile) == null) {
      detail = strings.invalidPhoneReason;
      editButton = Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _showInvalidPhoneReminderSheet(customer),
          icon: const Icon(Icons.edit_outlined),
          label: Text(strings.editCustomer),
        ),
      );
    } else if (!_reminderStatusLoaded) {
      detail = strings.reminderStatusUnavailable;
    } else {
      detail = buildUdhaarPaymentReminderMessage(
        language: customer.reminderLanguage,
        customerName: customer.customerName,
        amount: ledger.outstandingBalance,
        pendingSince: customer.pendingSince,
        shopName: _shopName,
      );
    }
    final daysAgo = udhaarReminderDaysAgo(_lastReminderAt, DateTime.now());
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            ledger.outstandingBalance > 0 && customer?.whatsappConsent == true &&
                    PhoneNormalizer.normalizeUdhaar(customer?.mobile) != null &&
                    _reminderStatusLoaded
                ? strings.messageReadyToSend
                : strings.remindOnWhatsApp,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            style: TextStyle(
              color: ledger.outstandingBalance <= 0 || customer?.whatsappConsent != true ||
                      PhoneNormalizer.normalizeUdhaar(customer?.mobile) == null
                  ? colors.onSurfaceVariant
                  : null,
            ),
          ),
          if (editButton != null) editButton,
          if (daysAgo != null) ...[
            const SizedBox(height: 6),
            Text(strings.lastUdhaarReminder(daysAgo), style: TextStyle(color: colors.onSurfaceVariant)),
          ],
        ]),
      ),
    );
  }

  Future<void> _editAddress(UdhaarCustomer customer) async {
    final strings = AppScope.of(context).strings;
    final draft = await showDialog<_CustomerDraft>(
      context: context,
      builder: (_) => _AddCustomerDialog(
        strings: strings,
        isEditAddress: true,
        initialName: customer.customerName,
        initialMobile: customer.mobile ?? '',
        initialHouseNo: customer.houseNo ?? '',
        initialStreetArea: customer.streetArea ?? '',
        initialVillageTown: customer.villageTown ?? '',
        initialCity: customer.city ?? '',
        initialPinCode: customer.pinCode ?? '',
        initialAddress: customer.address ?? '',
      ),
    );
    if (draft == null || !mounted) return;
    try {
      await AppScope.of(context).api.updateCustomer(AppConfig.storeId, customer.customerId, {
        'address': draft.formattedAddress,
        'house_no': draft.houseNo.isEmpty ? null : draft.houseNo,
        'street_area': draft.streetArea.isEmpty ? null : draft.streetArea,
        'village_town': draft.villageTown.isEmpty ? null : draft.villageTown,
        'city': draft.city.isEmpty ? null : draft.city,
        'pin_code': draft.pinCode.isEmpty ? null : draft.pinCode,
      });
      if (mounted) {
        await _load();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Customer address updated')),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  String get _shopName {
    final configured = ReminderSettingsStore.instance.current.shopName.trim();
    return configured.isEmpty ? AppConfig.storeName : configured;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final ledger = _ledger;
    final name = ledger?.customer?.customerName ?? widget.initialName;
    return Scaffold(
      appBar: AppBackHeader(title: Text(name), actions: const [LanguageToggleButton()]),
      body: _loading && ledger == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && ledger == null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text('$_error'), FilledButton(onPressed: _load, child: Text(strings.retry))]))
              : ListView(padding: const EdgeInsets.all(16), children: [
                  Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(strings.outstanding, style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(_money(ledger?.outstandingBalance ?? 0), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                    if (ledger != null) ...[
                      const SizedBox(height: 10),
                      const Divider(height: 1),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Original Udhaar', style: Theme.of(context).textTheme.bodySmall),
                          Text(_money(ledger.originalUdhaarTotal), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ])),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Total Paid', style: Theme.of(context).textTheme.bodySmall),
                          Text(_money(ledger.totalPaid), style: TextStyle(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
                        ])),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Remaining', style: Theme.of(context).textTheme.bodySmall),
                          Text(_money(ledger.remainingBalance), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ])),
                      ]),
                      if (ledger.customer != null) ...[
                        const SizedBox(height: 10),
                        const Divider(height: 1),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(Icons.location_on_outlined, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                (ledger.customer!.address ?? '').trim().isNotEmpty
                                    ? ledger.customer!.address!
                                    : 'No address added',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: (ledger.customer!.address ?? '').trim().isNotEmpty
                                      ? null
                                      : Theme.of(context).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _editAddress(ledger.customer!),
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              label: Text((ledger.customer!.address ?? '').trim().isNotEmpty ? 'Edit' : 'Add'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ]))),
                  const SizedBox(height: 18),
                  if (ledger != null) ...[
                    _reminderMessageCard(strings, ledger),
                    const SizedBox(height: 18),
                  ],
                  Text(strings.t('Credit history', 'Credit history'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  if (ledger?.transactions.isEmpty ?? true)
                    Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(strings.t('No transactions yet', 'No transactions yet'))))
                  else
                    ...ledger!.transactions.map((transaction) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(transaction.isPayment ? Icons.payments_outlined : Icons.receipt_long_outlined, color: transaction.isPayment ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant),
                        title: Text(transaction.isPayment ? strings.paymentReceived : (transaction.note?.isNotEmpty == true ? transaction.note! : strings.t('Medicines purchased', 'Medicines purchased'))),
                        subtitle: Text(_prettyDate(transaction.date)),
                        trailing: Text('${transaction.isPayment ? '−' : '+'}${_money(transaction.amount)}', style: TextStyle(fontWeight: FontWeight.w700, color: transaction.isPayment ? Theme.of(context).colorScheme.primary : null)),
                      ),
                    )),
                  const SizedBox(height: 10),
                  Card(color: Theme.of(context).colorScheme.secondaryContainer, child: ListTile(title: Text(strings.remainingBalance), trailing: Text(_money(ledger?.outstandingBalance ?? 0), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)))),
                ]),
      bottomNavigationBar: ledger == null || ledger.customer == null
          ? null
          : SafeArea(child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                height: 48,
                child: ledger.outstandingBalance > 0
                    ? Row(children: [
                        Expanded(child: FilledButton.icon(
                          onPressed: _recordPayment,
                          icon: const Icon(Icons.payments_outlined),
                          label: Text(strings.recordPayment),
                        )),
                        const SizedBox(width: 8),
                        Expanded(child: OutlinedButton.icon(
                          onPressed: _sendingReminder || !_reminderStatusLoaded
                              ? null
                              : _sendUdhaarReminder,
                          icon: const Icon(Icons.chat_bubble_outline),
                          label: Text(_sendingReminder ? strings.saving : strings.remindOnWhatsApp),
                        )),
                      ])
                    : OutlinedButton(
                        onPressed: null,
                        child: Text(strings.udhaarCollectedNothingPending),
                      ),
              ),
            )),
    );
  }
}
