import 'package:flutter/material.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/api/models.dart';

import '../customer_order_scope.dart';
import '../data/special_order_models.dart';
import '../widgets/order_widgets.dart';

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
    if (_customerId == null) {
      messenger.showSnackBar(SnackBar(content: Text(s.chooseCustomer)));
      return;
    }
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
      final order = await scope.orders.createOrder(
        scope.storeId,
        customerId: _customerId!,
        items: drafts,
        poRef: _poRef.text,
        note: _note.text,
        idempotencyKey: _idempotencyKey!,
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(s.orderSaved)));
      Navigator.of(context).pop(order);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _changed() {
    // Editing the form after a failed save is a new request: use a new key.
    _idempotencyKey = null;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    return Scaffold(
      appBar: AppBar(title: Text(s.newOrder)),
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
                    label: Text(s.addMedicine),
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
                        : Text(s.saveOrder),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _customerField(BuildContext context) {
    final s = context.orderStrings;
    return DropdownButtonFormField<String>(
      key: const Key('special_order_customer'),
      initialValue: _customers.any((c) => c.id == _customerId) ? _customerId : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: s.chooseCustomer),
      validator: (value) => value == null ? s.requiredField : null,
      items: [
        for (final customer in _customers)
          DropdownMenuItem(
            value: customer.id,
            child: Text(
              [
                customer.name,
                if (customer.mobileMasked != null) customer.mobileMasked!,
                if (!customer.whatsappConsent) s.noWhatsappConsent,
              ].join(' · '),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) => setState(() {
        _customerId = value;
        _changed();
      }),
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
                final needle = value.text.trim().toLowerCase();
                if (needle.isEmpty) return const Iterable<MedicineOption>.empty();
                return _catalogue.where((m) => m.name.toLowerCase().contains(needle)).take(8);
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
                  label: Text(s.removeMedicine),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
