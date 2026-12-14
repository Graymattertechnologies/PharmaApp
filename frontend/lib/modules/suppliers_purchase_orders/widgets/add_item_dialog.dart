import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/purchase_order.dart';
import '../../../l10n/catalog.dart';

class AddItemDialog extends StatefulWidget {
  final POLineItem? initialItem;
  final Function(POLineItem) onSave;

  const AddItemDialog({super.key, this.initialItem, required this.onSave});

  static Future<void> show(
    BuildContext context, {
    POLineItem? initialItem,
    required Function(POLineItem) onSave,
  }) {
    return showDialog(
      context: context,
      builder: (ctx) => AddItemDialog(
        initialItem: initialItem,
        onSave: onSave,
      ),
    );
  }

  @override
  State<AddItemDialog> createState() => _AddItemDialogState();
}

class _AddItemDialogState extends State<AddItemDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameCtrl;
  late TextEditingController _idCtrl;
  late TextEditingController _qtyCtrl;
  late TextEditingController _rateCtrl;
  String _unit = 'strip';

  final List<String> _units = ['strip', 'box', 'bottle', 'vial', 'tablet', 'pack'];

  // Quick catalogue templates for seamless entry
  final List<Map<String, dynamic>> _quickMedicines = [
    {'id': 'MED-000101', 'name': 'Dolo 650mg', 'rate': 32.50, 'unit': 'strip'},
    {'id': 'MED-000102', 'name': 'Augmentin 625 Duo', 'rate': 175.00, 'unit': 'strip'},
    {'id': 'MED-000103', 'name': 'Pan 40', 'rate': 50.00, 'unit': 'strip'},
    {'id': 'MED-000104', 'name': 'Azithral 500', 'rate': 118.00, 'unit': 'strip'},
    {'id': 'MED-000105', 'name': 'Montek LC', 'rate': 160.00, 'unit': 'strip'},
    {'id': 'MED-000106', 'name': 'Telma 40', 'rate': 80.00, 'unit': 'strip'},
  ];

  @override
  void initState() {
    super.initState();
    final it = widget.initialItem;
    _nameCtrl = TextEditingController(text: it?.productName ?? '');
    _idCtrl = TextEditingController(text: it?.productId ?? '');
    _qtyCtrl = TextEditingController(text: it != null ? it.orderedQuantity.toString() : '10');
    _rateCtrl = TextEditingController(text: it != null ? it.unitRateRupees.toStringAsFixed(2) : '30.00');
    _unit = it?.unit ?? 'strip';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _idCtrl.dispose();
    _qtyCtrl.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  double get _calculatedTotal {
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final rate = double.tryParse(_rateCtrl.text.trim()) ?? 0.0;
    return qty * rate;
  }

  void _selectQuickMedicine(Map<String, dynamic> med) {
    setState(() {
      _nameCtrl.text = med['name'];
      _idCtrl.text = med['id'];
      _rateCtrl.text = (med['rate'] as double).toStringAsFixed(2);
      _unit = med['unit'];
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    final qty = int.parse(_qtyCtrl.text.trim());
    final rate = double.parse(_rateCtrl.text.trim());
    final ratePaise = (rate * 100).round();

    final item = POLineItem(
      productId: _idCtrl.text.trim().isEmpty
          ? 'MED-${DateTime.now().millisecondsSinceEpoch % 1000000}'
          : _idCtrl.text.trim(),
      productName: _nameCtrl.text.trim(),
      orderedQuantity: qty,
      unit: _unit,
      unitRatePaise: ratePaise,
      batchId: widget.initialItem?.batchId,
      receivedQuantity: widget.initialItem?.receivedQuantity ?? 0,
    );

    widget.onSave(item);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.initialItem != null;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(tx(isEditing ? 'Edit Line Item' : 'Add Medicine Item'), style: AppTypography.screenTitle.copyWith(fontSize: 18)),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isEditing) ...[
                  Text(tx('Quick Select:'), style: AppTypography.caption.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _quickMedicines.map((m) {
                      final isSelected = _idCtrl.text == m['id'];
                      return ChoiceChip(
                        label: Text(tx(m['name']), style: TextStyle(fontSize: 12, color: isSelected ? Colors.white : AppColors.ink)),
                        selected: isSelected,
                        selectedColor: AppColors.matchaDeep,
                        backgroundColor: AppColors.canvas,
                        onSelected: (_) => _selectQuickMedicine(m),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                ],
                TextFormField(
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    labelText: tx('Medicine Name *'),
                    hintText: tx('e.g. Dolo 650mg'),
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter medicine name' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _idCtrl,
                  decoration: InputDecoration(
                    labelText: tx('Product ID *'),
                    hintText: tx('e.g. MED-000101'),
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Product ID is required' : null,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tx('Quantity *'),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                        validator: (v) {
                          final val = int.tryParse(v?.trim() ?? '');
                          if (val == null || val <= 0) return 'Must be > 0';
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: _unit,
                        decoration: InputDecoration(
                          labelText: tx('Unit'),
                          border: OutlineInputBorder(),
                        ),
                        items: _units.map((u) => DropdownMenuItem(value: u, child: Text(tx(u)))).toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _unit = val);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _rateCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: tx('Expected Rate (₹) *'),
                    hintText: '32.50',
                    prefixText: '₹ ',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                  validator: (v) {
                    final val = double.tryParse(v?.trim() ?? '');
                    if (val == null || val < 0) return 'Invalid rate';
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.vanilla.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.outline),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(tx('Estimated Line Total:'), style: AppTypography.bodyStrong),
                      Text(
                        '₹${_calculatedTotal.toStringAsFixed(2)}',
                        style: AppTypography.bodyStrong.copyWith(color: AppColors.matchaDeep, fontSize: 16),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tx('Cancel'), style: TextStyle(color: AppColors.inkSoft)),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.matchaDeep,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: Text(tx(isEditing ? 'Save Changes' : 'Add Item')),
        ),
      ],
    );
  }
}

