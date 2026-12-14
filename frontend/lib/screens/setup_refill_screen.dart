import 'package:flutter/material.dart';
import '../l10n/catalog.dart';
import 'package:intl/intl.dart';

import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../reminders/reminder_helpers.dart';
import '../reminders/medicine_catalogue_adapter.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import 'udhaar_screen.dart';

class SetupRefillScreen extends StatefulWidget {
  const SetupRefillScreen({
    super.key,
    required this.customerId,
    required this.customerName,
    required this.honorific,
  });

  final String customerId;
  final String customerName;
  final bool honorific;

  @override
  State<SetupRefillScreen> createState() => _SetupRefillScreenState();
}

class _SetupRefillScreenState extends State<SetupRefillScreen> {
  static const _catalogueAdapter = MedicineCatalogueAdapter();
  List<MedicineOption> _medicines = MedicineCatalogueAdapter.demoMedicines;
  List<Refill> _existingRefills = const [];
  Customer? _customer;
  String? _medicineId;
  int _quantity = 1;
  MedicineOption? get _selectedMedicine {
    for (final medicine in _medicines) {
      if (medicine.id == _medicineId) return medicine;
    }
    return null;
  }

  String get _unit => _selectedMedicine?.unit ?? 'strip';
  int _repeatDays = 15;
  DateTime _firstDue = DateTime.now();
  int _remindOffset = 0;
  bool _saving = false;
  bool _settingsLoaded = false;

  Future<void> _pickFirstDueDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final selected = await showDatePicker(
      context: context,
      initialDate: DateUtils.dateOnly(_firstDue),
      firstDate: today,
      lastDate: today.add(const Duration(days: 3650)),
    );
    if (selected != null && mounted) {
      setState(() => _firstDue = DateUtils.dateOnly(selected));
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_settingsLoaded) {
      _settingsLoaded = true;
      _loadInitial();
    }
  }

  Future<void> _loadInitial() async {
    final api = AppScope.of(context).api;
    await ReminderSettingsStore.instance.load();
    final medicines = await _catalogueAdapter.load(api, AppConfig.storeId);
    List<Refill> refills = const [];
    Customer? customer;
    try {
      refills = await api.listCustomerRefills(AppConfig.storeId, widget.customerId);
    } catch (_) {
      // The refill preview remains usable if the customer's saved cycles are offline.
    }
    try {
      customer = await api.getCustomer(AppConfig.storeId, widget.customerId);
    } catch (_) {
      // The name passed by the profile is sufficient to render a local preview.
    }
    if (mounted) {
      setState(() {
        _medicines = medicines;
        _existingRefills = refills;
        _customer = customer;
      });
    }
  }

  Future<void> _save() async {
    if (_medicineId == null || _saving) return;
    final strings = AppScope.of(context).strings;
    setState(() => _saving = true);
    try {
      await AppScope.of(context).api.createRefill(AppConfig.storeId, widget.customerId, {
        'medicine_id': _medicineId,
        'quantity': _quantity,
        'unit': _unit,
        'repeat_days': _repeatDays,
        'first_due_date': DateFormat('yyyy-MM-dd').format(_firstDue),
        'remind_offset': _remindOffset,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(strings.saveRefill))));
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final message = strings.couldNotSaveRefill;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tx(message)),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final selectedMedicine = _selectedMedicine;
    final existingData = _existingRefills.map((refill) => ReminderRefillData(
      id: refill.id,
      medicineName: refill.medicineName,
      quantity: refill.quantity,
      unit: refill.unit,
      repeatDays: refill.repeatDays,
      nextDueDate: DateTime.tryParse(refill.nextDueDate) ?? DateTime.now(),
      reminderOffsetDays: refill.remindOffset,
      status: refill.status,
    )).toList();
    final previewData = ReminderCustomerData(
      id: widget.customerId,
      name: widget.customerName,
      phone: _customer?.mobile,
      language: _customer?.reminderLanguage ?? strings.language,
      optedOut: false,
      refills: [
        ...existingData,
        if (selectedMedicine != null)
          ReminderRefillData(
            id: 'preview',
            medicineName: selectedMedicine.name,
            quantity: _quantity,
            unit: selectedMedicine.unit,
            repeatDays: _repeatDays,
            nextDueDate: _firstDue,
            reminderOffsetDays: _remindOffset,
          ),
      ],
    );
    final preview = buildMessage(
      previewData,
      dueRefills(previewData, DateTime.now()),
      ReminderSettingsStore.instance.current.shopName.isEmpty
          ? AppConfig.storeName
          : ReminderSettingsStore.instance.current.shopName,
    );
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        leadingWidth: 104,
        leading: TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.only(left: 4),
            alignment: Alignment.centerLeft,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.chevron_left, size: 20),
              Flexible(child: Text(tx(strings.addRefill), maxLines: 1)),
            ],
          ),
        ),
        title: Text(
          tx(widget.honorific
              ? '${widget.customerName} ${strings.garu}'
              : widget.customerName),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          _label(strings.customer),
          Text(tx(widget.honorific ? '${widget.customerName} ${strings.garu}' : widget.customerName)),
          const SizedBox(height: 16),
          _label(strings.medicine),
          DropdownButtonFormField<String>(
            key: const Key('medicine-dropdown'),
            hint: Text(tx(strings.selectMedicine)),
            initialValue: _medicineId,
            items: _medicines
                .map((e) => DropdownMenuItem(value: e.id, child: Text(tx(e.name))))
                .toList(),
            onChanged: (value) => setState(() => _medicineId = value),
          ),
          const SizedBox(height: 16),
          _label(strings.quantityEachTime),
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
                icon: const Icon(Icons.remove),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('$_quantity $_unit', style: const TextStyle(fontSize: 16)),
              ),
              IconButton.filledTonal(
                onPressed: () => setState(() => _quantity++),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _label(strings.repeatEvery),
          Wrap(
            spacing: 8,
            children: [15, 30, 60].map((days) {
              return ChoiceChip(
                label: Text('$days ${strings.days}'),
                selected: _repeatDays == days,
                onSelected: (_) {
                  setState(() {
                    _repeatDays = days;
                  });
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          _label(strings.firstRefillDue),
          Wrap(
            spacing: 8,
            children: [
              (0, strings.today),
              (3, strings.inThreeDays),
              (30, strings.inThirtyDays),
            ].map((option) => ChoiceChip(
                      label: Text(tx(option.$2)),
                      selected: DateUtils.isSameDay(
                        _firstDue,
                        DateTime.now().add(Duration(days: option.$1)),
                      ),
                      onSelected: (_) => setState(
                        () => _firstDue = DateTime.now().add(Duration(days: option.$1)),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('custom-first-refill-date'),
              onPressed: _pickFirstDueDate,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(
                '${strings.date}: ${DateFormat('d MMM yyyy').format(_firstDue)}',
              ),
            ),
          ),
          const SizedBox(height: 16),
          _label(strings.startReminding),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(tx(strings.onDueDay)),
                selected: _remindOffset == 0,
                onSelected: (_) => setState(() => _remindOffset = 0),
              ),
              ChoiceChip(
                label: Text(tx(strings.threeDaysBefore)),
                selected: _remindOffset == 3,
                onSelected: (_) => setState(() => _remindOffset = 3),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _label(strings.whatsappPreview),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              tx(preview),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: SizedBox(
                height: 48,
                child: FilledButton(
                  key: const Key('save-refill'),
                  onPressed: _saving || _medicineId == null ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tx(strings.saveRefill)),
                ),
              ),
            ),
          ),
          PharmacyBottomNavigation(
            strings: strings,
            selectedIndex: 2,
            onSelected: (index) {
              if (index == 0) {
                Navigator.of(context).popUntil((route) => route.isFirst);
              } else if (index == 2) {
                Navigator.of(context).pop();
              } else if (index == 3) {
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()));
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tx(strings.openBookNextRelease))),
                );
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(tx(text), style: const TextStyle(fontWeight: FontWeight.w600)),
      );
}
