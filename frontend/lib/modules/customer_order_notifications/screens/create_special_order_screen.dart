import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/api/models.dart';

import '../customer_order_scope.dart';
import '../data/special_order_models.dart';
import '../widgets/order_widgets.dart';
import '../../../l10n/strings.dart';
import 'package:pharmacy_app/core/search_match.dart';

/// Form to record a customer's request for out-of-stock medicines.
/// Pops with the created [SpecialOrder].
class CreateSpecialOrderScreen extends StatefulWidget {
  const CreateSpecialOrderScreen({super.key, this.initialCustomerId});

  /// Pre-selects a customer, e.g. when opened from a customer profile.
  final String? initialCustomerId;

  @override
  State<CreateSpecialOrderScreen> createState() => _CreateSpecialOrderScreenState();
}

class _ItemRow {
  _ItemRow({String name = '', String quantity = '1', String unit = 'strip'})
    : name = TextEditingController(text: name),
      quantity = TextEditingController(text: quantity),
      unit = TextEditingController(text: unit);

  final TextEditingController name;
  final TextEditingController quantity;
  final TextEditingController unit;
  String? medicineId;

  void dispose() {
    name.dispose();
    quantity.dispose();
    unit.dispose();
  }
}

class _CreateSpecialOrderScreenState extends State<CreateSpecialOrderScreen> {
  final _formKey = GlobalKey<FormState>();
  final _poRef = TextEditingController();
  final _note = TextEditingController();
  final _customerName = TextEditingController();
  final _newMobile = TextEditingController();
  bool _newConsent = false;
  final List<_ItemRow> _items = [_ItemRow()];

  List<CustomerListItem> _customers = const [];
  List<MedicineOption> _catalogue = const [];
  String? _customerId;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _started = false;

  /// Kept for the lifetime of this form so a retried save can't create a duplicate order.
  String? _idempotencyKey;

  @override
  void initState() {
    super.initState();
    _customerId = widget.initialCustomerId;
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
    _poRef.dispose();
    _note.dispose();
    _customerName.dispose();
    _newMobile.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final scope = context.orderScope;
    final appApi = context.appApi;
    try {
      final customers = await appApi.listCustomers(scope.storeId);
      List<MedicineOption> catalogue = const [];
      try {
        catalogue = await appApi.listMedicines(scope.storeId);
      } catch (_) {
        // Suggestions only; free text always works.
      }
      if (!mounted) return;
      setState(() {
        _customers = customers.items;
        final initial = _customers.where((c) => c.id == _customerId);
        if (initial.isNotEmpty) _customerName.text = initial.first.name;
        _catalogue = catalogue;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final s = context.orderStrings;
    final scope = context.orderScope;
    final messenger = ScaffoldMessenger.of(context);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final drafts = [
      for (final item in _items)
        SpecialOrderItemDraft(
          medicineId: item.medicineId,
          medicineName: item.name.text.trim(),
          quantity: int.parse(item.quantity.text.trim()),
          unit: item.unit.text.trim().isEmpty ? 'strip' : item.unit.text.trim(),
        ),
    ];
    _idempotencyKey ??= scope.orders.newIdempotencyKey('special-order');
    setState(() => _saving = true);
    try {
      // A typed name that is not an existing customer is saved as a new customer first.
      // Its id is kept, so a retried save does not create the customer twice.
      _customerId ??= await _createTypedCustomer();
      final order = await scope.orders.createOrder(
        scope.storeId,
        customerId: _customerId!,
        items: drafts,
        poRef: _poRef.text,
        note: _note.text,
        idempotencyKey: _idempotencyKey!,
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(tx(s.orderSaved))));
      Navigator.of(context).pop(order);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(tx(error.message))));
    }
  }

  Future<String> _createTypedCustomer() async {
    final mobile = _newMobile.text.trim();
    final customer = await context.appApi.createCustomer(context.orderScope.storeId, {
      'name': _customerName.text.trim(),
      if (mobile.isNotEmpty) 'mobile': mobile,
      'whatsapp_same': true,
      'whatsapp_consent': mobile.isNotEmpty && _newConsent,
      'reminder_language': AppLanguage.current,
    });
    return customer.id;
  }

  /// Existing customer whose name matches the typed text exactly (ignoring case).
  CustomerListItem? _exactMatch(String text) {
    final needle = text.trim().toLowerCase();
    if (needle.isEmpty) return null;
    for (final c in _customers) {
      if (c.name.trim().toLowerCase() == needle) return c;
    }
    return null;
  }

  void _changed() {
    // Editing the form after a failed save is a new request: use a new key.
    _idempotencyKey = null;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    return Scaffold(
      appBar: AppBar(title: Text(tx(s.newOrder))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? StateMessage(
              icon: Icons.cloud_off_rounded,
              title: s.loadError,
              body: _error!,
              actionLabel: s.retry,
              onAction: () {
                setState(() {
                  _loading = true;
                  _error = null;
                });
                _load();
              },
            )
          : Form(
              key: _formKey,
              onChanged: _changed,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SectionTitle(s.customer),
                  _customerField(context),
                  const SizedBox(height: 16),
                  SectionTitle(s.medicines),
                  for (final (index, item) in _items.indexed) ...[
                    _itemCard(context, index, item),
                    const SizedBox(height: 12),
                  ],
                  OutlinedButton.icon(
                    key: const Key('special_order_add_item'),
                    onPressed: _items.length >= 50
                        ? null
                        : () => setState(() {
                            _items.add(_ItemRow());
                            _changed();
                          }),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(tx(s.addMedicine)),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const Key('special_order_po_ref'),
                    controller: _poRef,
                    maxLength: 64,
                    decoration: InputDecoration(labelText: s.poRef),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('special_order_note'),
                    controller: _note,
                    maxLength: 500,
                    maxLines: 3,
                    minLines: 1,
                    decoration: InputDecoration(labelText: s.note),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('special_order_save'),
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(tx(s.saveOrder)),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _customerField(BuildContext context) {
    final s = context.orderStrings;
    final isNew = _customerId == null && _customerName.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Autocomplete<CustomerListItem>(
          key: const Key('special_order_customer'),
          initialValue: TextEditingValue(text: _customerName.text),
          displayStringForOption: (c) => c.name,
          optionsBuilder: (value) {
            final needle = value.text.trim();
            final digits = needle.replaceAll(RegExp(r'\D'), '');
            if (needle.isEmpty) return const Iterable<CustomerListItem>.empty();
            return _customers
                .where(
                  (c) =>
                      matchesSearch(needle, [c.name, c.mobileMasked]) ||
                      (digits.length >= 2 && (c.mobileMasked ?? '').replaceAll(RegExp(r'\D'), '').contains(digits)),
                )
                .take(8);
          },
          optionsViewBuilder: (context, onSelected, options) => Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
                child: ListView(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  children: [
                    for (final c in options)
                      ListTile(
                        leading: const Icon(Icons.person_outline_rounded),
                        title: Text(tx(c.name)),
                        subtitle: Text(
                          tx([
                            if (c.mobileMasked != null) c.mobileMasked!,
                            if (!c.whatsappConsent) s.noWhatsappConsent,
                          ].join(' · ')),
                        ),
                        onTap: () => onSelected(c),
                      ),
                  ],
                ),
              ),
            ),
          ),
          onSelected: (c) => setState(() {
            _customerName.text = c.name;
            _customerId = c.id;
            _changed();
          }),
          fieldViewBuilder: (context, controller, focusNode, onSubmit) => TextFormField(
            key: const Key('special_order_customer_name'),
            controller: controller,
            focusNode: focusNode,
            maxLength: 80,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: s.customerName,
              hintText: s.searchCustomer,
              prefixIcon: const Icon(Icons.person_search_rounded),
              helperText: _customerId != null ? s.existingCustomer : (isNew ? s.newCustomerHint : null),
            ),
            validator: (value) => (value == null || value.trim().isEmpty) ? s.requiredField : null,
            onChanged: (text) => setState(() {
              _customerName.text = text;
              // Typing picks an existing customer only on an exact name match.
              _customerId = _exactMatch(text)?.id;
            }),
          ),
        ),
        if (isNew) ...[
          const SizedBox(height: 8),
          TextFormField(
            key: const Key('special_order_new_mobile'),
            controller: _newMobile,
            keyboardType: TextInputType.phone,
            maxLength: 15,
            decoration: InputDecoration(labelText: s.mobileOptional, prefixIcon: const Icon(Icons.phone_outlined)),
            validator: (value) {
              final digits = (value ?? '').replaceAll(RegExp(r'\D'), '');
              if (digits.isEmpty) return null;
              return RegExp(r'^(91)?[6-9]\d{9}$').hasMatch(digits) ? null : s.invalidMobile;
            },
            onChanged: (_) => setState(() {}),
          ),
          if (_newMobile.text.trim().isNotEmpty)
            CheckboxListTile(
              key: const Key('special_order_new_consent'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _newConsent,
              title: Text(tx(s.whatsappConsentLabel)),
              onChanged: (v) => setState(() {
                _newConsent = v ?? false;
                _changed();
              }),
            ),
        ],
      ],
    );
  }

  Widget _itemCard(BuildContext context, int index, _ItemRow item) {
    final s = context.orderStrings;
    return Card(
      // Keyed by the row object so a removed row's text never moves to the next row.
      key: ObjectKey(item),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          children: [
            Autocomplete<MedicineOption>(
              key: Key('special_order_item_name_$index'),
              initialValue: TextEditingValue(text: item.name.text),
              displayStringForOption: (option) => option.name,
              optionsBuilder: (value) {
                final needle = value.text.trim();
                if (needle.isEmpty) return const Iterable<MedicineOption>.empty();
                return _catalogue.where((m) => matchesSearch(needle, [m.name])).take(8);
              },
              onSelected: (option) => setState(() {
                item.name.text = option.name;
                item.unit.text = option.unit;
                item.medicineId = option.id; // shows the "From catalogue" hint
                _changed();
              }),
              fieldViewBuilder: (context, controller, focusNode, onSubmit) {
                return TextFormField(
                  controller: controller,
                  focusNode: focusNode,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: s.medicineName,
                    helperText: item.medicineId != null ? s.fromCatalogue : null,
                  ),
                  onChanged: (text) {
                    item.name.text = text;
                    // Typing over a catalogue pick turns it back into free text.
                    if (item.medicineId != null) setState(() => item.medicineId = null);
                  },
                  validator: (value) => (value == null || value.trim().isEmpty) ? s.requiredField : null,
                );
              },
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: Key('special_order_item_qty_$index'),
                    controller: item.quantity,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: s.quantity),
                    validator: (value) {
                      final n = int.tryParse((value ?? '').trim());
                      return (n == null || n < 1 || n > 10000) ? s.invalidQuantity : null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: Key('special_order_item_unit_$index'),
                    controller: item.unit,
                    maxLength: 24,
                    decoration: InputDecoration(labelText: s.unit),
                  ),
                ),
              ],
            ),
            if (_items.length > 1)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _items.removeAt(index).dispose();
                    _changed();
                  }),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: Text(tx(s.removeMedicine)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
