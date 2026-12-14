import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../models/medicine_model.dart';
import '../services/catalogue_service.dart';
import '../../../l10n/catalog.dart';

/// Modal dialog for adding a new medicine or editing an existing catalogue record.
class AddEditMedicineDialog extends StatefulWidget {
  final Medicine? medicine; // If null, creating new medicine
  final CatalogueService service;

  const AddEditMedicineDialog({
    super.key,
    this.medicine,
    required this.service,
  });

  @override
  State<AddEditMedicineDialog> createState() => _AddEditMedicineDialogState();
}

class _AddEditMedicineDialogState extends State<AddEditMedicineDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameController;
  late TextEditingController _genericController;
  late TextEditingController _strengthController;
  late TextEditingController _manufacturerController;
  late TextEditingController _packUnitController;
  late TextEditingController _saleUnitController;
  late TextEditingController _factorController;
  late TextEditingController _stockController;
  late TextEditingController _thresholdController;

  late String _selectedForm;
  late String _selectedCategory;

  bool _isSaving = false;
  String? _errorMessage;
  String? _duplicateWarning;

  @override
  void initState() {
    super.initState();
    final m = widget.medicine;
    _nameController = TextEditingController(text: m?.name ?? '');
    _genericController = TextEditingController(text: m?.genericName ?? '');
    _strengthController = TextEditingController(text: m?.strength ?? '');
    _manufacturerController = TextEditingController(text: m?.manufacturer ?? '');
    _packUnitController = TextEditingController(text: m?.packUnit ?? 'strip');
    _saleUnitController = TextEditingController(text: m?.saleUnit ?? 'tablet');
    _factorController = TextEditingController(text: (m?.unitsPerPack ?? 10).toString());
    _stockController = TextEditingController(text: (m?.currentStock ?? 0).toString());
    _thresholdController = TextEditingController(text: (m?.lowStockThreshold ?? 20).toString());

    _selectedForm = m != null ? MedicineForms.normalize(m.form, unit: m.saleUnit) : MedicineForms.tablet;
    // A unit outside the known list (e.g. a typo like "tablt") falls back to
    // the form's own unit.
    if (!MedicineForms.saleUnits.contains(_saleUnitController.text.trim().toLowerCase())) {
      _saleUnitController.text = MedicineForms.unitsFor(_selectedForm).saleUnit;
    } else {
      _saleUnitController.text = _saleUnitController.text.trim().toLowerCase();
    }
    _selectedCategory = m != null && MedicineCategories.all.contains(m.category)
        ? m.category
        : MedicineCategories.medicine;

    _nameController.addListener(_checkDuplicate);
    _strengthController.addListener(_checkDuplicate);
  }

  void _checkDuplicate() {
    final name = _nameController.text.trim();
    final strength = _strengthController.text.trim();
    if (name.isNotEmpty && strength.isNotEmpty) {
      final isDup = widget.service.hasDuplicateActive(
        name: name,
        strength: strength,
        form: _selectedForm,
        excludeProductId: widget.medicine?.productId,
      );
      setState(() {
        _duplicateWarning = isDup
            ? 'Warning: An active medicine with this exact Name, Strength, and Form already exists!'
            : null;
      });
    } else {
      if (_duplicateWarning != null) {
        setState(() => _duplicateWarning = null);
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _genericController.dispose();
    _strengthController.dispose();
    _manufacturerController.dispose();
    _packUnitController.dispose();
    _saleUnitController.dispose();
    _factorController.dispose();
    _stockController.dispose();
    _thresholdController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final factor = int.tryParse(_factorController.text.trim()) ?? 1;
    if (factor < 1) {
      setState(() => _errorMessage = 'Conversion factor must be an integer >= 1.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      if (widget.medicine == null) {
        // Create
        await widget.service.addMedicine(
          name: _nameController.text.trim(),
          genericName: _genericController.text.trim(),
          strength: _strengthController.text.trim(),
          form: _selectedForm,
          category: _selectedCategory,
          manufacturer: _manufacturerController.text.trim(),
          packUnit: _packUnitController.text.trim(),
          saleUnit: _saleUnitController.text.trim(),
          unitsPerPack: factor,
          initialStock: int.tryParse(_stockController.text.trim()) ?? 0,
          lowStockThreshold: int.tryParse(_thresholdController.text.trim()) ?? 20,
        );
      } else {
        // Update
        final updated = widget.medicine!.copyWith(
          name: _nameController.text.trim(),
          genericName: _genericController.text.trim(),
          strength: _strengthController.text.trim(),
          form: _selectedForm,
          category: _selectedCategory,
          manufacturer: _manufacturerController.text.trim(),
          packUnit: _packUnitController.text.trim(),
          saleUnit: _saleUnitController.text.trim(),
          unitsPerPack: factor,
          currentStock: int.tryParse(_stockController.text.trim()) ?? widget.medicine!.currentStock,
          lowStockThreshold: int.tryParse(_thresholdController.text.trim()) ?? widget.medicine!.lowStockThreshold,
        );
        await widget.service.updateMedicine(updated);
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      setState(() {
        _isSaving = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.medicine != null;

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: AppTheme.backgroundLight,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              // Drag handle
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.slateBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Title bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.tealTint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        isEdit ? Icons.edit_note_rounded : Icons.add_circle_outline_rounded,
                        color: AppTheme.primaryTeal,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tx(isEdit ? 'Edit Medicine Catalogue Item' : 'New Medicine Catalogue Record'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.slateDark,
                            ),
                          ),
                          Text(
                            tx(isEdit
                                ? tx('Product ID: ${widget.medicine!.productId} (Immutable)')
                                : 'Assigns stable authoritative MED-XXXXXX ID'),
                            style: const TextStyle(fontSize: 11, color: AppTheme.slateMuted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: AppTheme.slateMuted),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(color: AppTheme.slateBorder, height: 1),

              // Form content
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (_duplicateWarning != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.amberLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.amberWarning),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded, color: AppTheme.amberWarning, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tx(_duplicateWarning!),
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.slateDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    if (_errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.roseLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.roseDanger),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline_rounded, color: AppTheme.roseDanger, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tx(_errorMessage!),
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.roseDanger),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Brand Name
                          Text(tx('Brand / Trade Name *'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _nameController,
                            decoration: InputDecoration(hintText: tx('e.g. Dolo 650, Azithral 500')),
                            validator: (v) => v == null || v.trim().isEmpty ? 'Brand name is required' : null,
                          ),
                          const SizedBox(height: 16),

                          // Generic Name
                          Text(tx('Generic Name / Active Composition'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _genericController,
                            decoration: InputDecoration(hintText: tx('e.g. Paracetamol, Azithromycin')),
                          ),
                          const SizedBox(height: 16),

                          // Strength & Manufacturer
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tx('Strength *'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                    const SizedBox(height: 6),
                                    TextFormField(
                                      controller: _strengthController,
                                      decoration: InputDecoration(hintText: tx('e.g. 650 mg, 500 mg, 5%')),
                                      validator: (v) => v == null || v.trim().isEmpty ? 'Strength is required' : null,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tx('Manufacturer'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                    const SizedBox(height: 6),
                                    TextFormField(
                                      controller: _manufacturerController,
                                      decoration: InputDecoration(hintText: tx('e.g. Micro Labs, GSK')),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Form & Category Dropdowns
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tx('Dosage Form *'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                    const SizedBox(height: 6),
                                    DropdownButtonFormField<String>(
                                      initialValue: _selectedForm,
                                      items: MedicineForms.all.map((f) => DropdownMenuItem(value: f, child: Text(tx(f), style: const TextStyle(fontSize: 13)))).toList(),
                                      onChanged: (v) {
                                        if (v != null) {
                                          // Pick the unit stock is counted in for this form:
                                          // syrup -> bottle, gel -> tube, powder -> sachet.
                                          final units = MedicineForms.unitsFor(v);
                                          setState(() {
                                            _selectedForm = v;
                                            _saleUnitController.text = units.saleUnit;
                                            _packUnitController.text = units.packUnit;
                                            _factorController.text = '${units.unitsPerPack}';
                                          });
                                          _checkDuplicate();
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tx('Category *'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                    const SizedBox(height: 6),
                                    DropdownButtonFormField<String>(
                                      initialValue: _selectedCategory,
                                      items: MedicineCategories.all.map((c) => DropdownMenuItem(value: c, child: Text(tx(c), style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis))).toList(),
                                      onChanged: (v) {
                                        if (v != null) setState(() => _selectedCategory = v);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),

                          // Conversion Rule Section
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceCard,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppTheme.slateBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.swap_horiz_rounded, size: 18, color: AppTheme.primaryTeal),
                                    SizedBox(width: 8),
                                    Text(tx('Pack & Base Unit Conversion Rule'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  tx('Defines how bulk packs convert into loose dispensing units.'),
                                  style: TextStyle(fontSize: 11, color: AppTheme.slateMuted),
                                ),
                                const SizedBox(height: 14),

                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(tx('Pack Unit'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.slateDark)),
                                          const SizedBox(height: 4),
                                          TextFormField(
                                            controller: _packUnitController,
                                            decoration: InputDecoration(hintText: tx('e.g. strip, box')),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(tx('Units / Pack (Factor) *'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.slateDark)),
                                          const SizedBox(height: 4),
                                          TextFormField(
                                            controller: _factorController,
                                            keyboardType: TextInputType.number,
                                            decoration: InputDecoration(hintText: tx('e.g. 10, 15')),
                                            validator: (v) {
                                              final n = int.tryParse(v ?? '');
                                              return n == null || n < 1 ? '>= 1' : null;
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(tx('Base / Sale Unit'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.slateDark)),
                                          const SizedBox(height: 4),
                                          DropdownButtonFormField<String>(
                                            key: ValueKey('sale_unit_${_saleUnitController.text}'),
                                            initialValue: _saleUnitController.text,
                                            isExpanded: true,
                                            items: MedicineForms.saleUnits
                                                .map((u) => DropdownMenuItem(value: u, child: Text(tx(u), style: const TextStyle(fontSize: 13))))
                                                .toList(),
                                            onChanged: (v) {
                                              if (v != null) setState(() => _saleUnitController.text = v);
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 16),

                          // Initial Stock & Threshold
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tx('Current Stock (Base Units)'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                    const SizedBox(height: 6),
                                    TextFormField(
                                      key: const Key('medicine_stock_field'),
                                      controller: _stockController,
                                      keyboardType: TextInputType.number,
                                      // In a shop, stock only changes through bills, supplier
                                      // bills, Add Batch and stock counts, so the stock list stays right.
                                      readOnly: CatalogueService.isShopMode,
                                      enabled: !CatalogueService.isShopMode,
                                      decoration: InputDecoration(
                                        hintText: '0',
                                        helperText: CatalogueService.isShopMode
                                            ? (isEdit ? 'Change stock in Stock & batches' : 'Add stock with Add Batch or a supplier bill')
                                            : null,
                                        helperMaxLines: 2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tx('Low Stock Alert Threshold'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.slateDark)),
                                    const SizedBox(height: 6),
                                    TextFormField(
                                      controller: _thresholdController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(hintText: '20'),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 28),

                          // Submit Button
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton(
                              onPressed: _isSaving ? null : _submit,
                              child: _isSaving
                                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : Text(
                                      tx(isEdit ? 'Save Changes' : 'Create Catalogue Item'),
                                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

