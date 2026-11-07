import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/supplier.dart';
import '../providers/supplier_po_provider.dart';

class SupplierFormScreen extends StatefulWidget {
  final Supplier? editSupplier;

  const SupplierFormScreen({super.key, this.editSupplier});

  @override
  State<SupplierFormScreen> createState() => _SupplierFormScreenState();
}

class _SupplierFormScreenState extends State<SupplierFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final SupplierPOProvider _provider = SupplierPOProvider();

  late TextEditingController _nameCtrl;
  late TextEditingController _contactCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _emailCtrl;
  late TextEditingController _addressCtrl;
  late TextEditingController _cityCtrl;
  late TextEditingController _gstCtrl;
  late TextEditingController _notesCtrl;
  String _paymentTerms = 'Credit 30 Days';
  bool _active = true;
  bool _isSaving = false;

  final List<String> _termsList = [
    'Immediate',
    'Credit 7 Days',
    'Credit 15 Days',
    'Credit 30 Days',
    'Net 15',
    'Net 30',
    'Net 45',
  ];

  @override
  void initState() {
    super.initState();
    final sup = widget.editSupplier;
    _nameCtrl = TextEditingController(text: sup?.name ?? '');
    _contactCtrl = TextEditingController(text: sup?.contactPerson ?? '');
    _phoneCtrl = TextEditingController(text: sup?.phone ?? '');
    _emailCtrl = TextEditingController(text: sup?.email ?? '');
    _addressCtrl = TextEditingController(text: sup?.address ?? '');
    _cityCtrl = TextEditingController(text: sup?.city ?? 'Vijayawada');
    _gstCtrl = TextEditingController(text: sup?.gstNumber ?? '');
    _notesCtrl = TextEditingController(text: sup?.notes ?? '');
    _paymentTerms = sup?.paymentTerms ?? 'Credit 30 Days';
    _active = sup?.active ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _contactCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _cityCtrl.dispose();
    _gstCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSupplier() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    try {
      final supplier = Supplier(
        id: widget.editSupplier?.id ?? '',
        code: widget.editSupplier?.code ?? '',
        name: _nameCtrl.text.trim(),
        contactPerson: _contactCtrl.text.trim().isEmpty ? null : _contactCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        email: _emailCtrl.text.trim().isEmpty ? null : _emailCtrl.text.trim(),
        address: _addressCtrl.text.trim().isEmpty ? null : _addressCtrl.text.trim(),
        city: _cityCtrl.text.trim().isEmpty ? null : _cityCtrl.text.trim(),
        gstNumber: _gstCtrl.text.trim().isEmpty ? null : _gstCtrl.text.trim(),
        paymentTerms: _paymentTerms,
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        active: _active,
      );

      bool success;
      if (widget.editSupplier != null) {
        success = await _provider.updateSupplier(supplier);
      } else {
        success = await _provider.createSupplier(supplier);
      }

      if (mounted) {
        if (success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(widget.editSupplier != null ? 'Supplier updated!' : 'Supplier created!'),
              backgroundColor: AppColors.matchaDeep,
            ),
          );
          Navigator.of(context).pop(true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_provider.errorMessage ?? 'Failed to save supplier'),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _handleDelete() async {
    final sup = widget.editSupplier;
    if (sup == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Supplier?'),
        content: Text(
          'Are you sure you want to delete "${sup.name}"? This action will remove the supplier from active records.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.crimson,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isSaving = true);
      final success = await _provider.deleteSupplier(sup.id);
      if (mounted) {
        setState(() => _isSaving = false);
        if (success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Supplier "${sup.name}" deleted successfully'),
              backgroundColor: AppColors.inkSoft,
            ),
          );
          Navigator.of(context).pop(true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_provider.errorMessage ?? 'Failed to delete supplier'),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.editSupplier != null;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Supplier' : 'Register Supplier'),
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (isEditing)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: 'Delete Supplier',
              onPressed: _isSaving ? null : _handleDelete,
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Distributor Information', style: AppTypography.section),
              const SizedBox(height: 10),
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Supplier / Business Name *',
                  hintText: 'e.g. Sri Venkateswara Pharma Distributors',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter supplier name' : null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _contactCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Contact Person',
                        hintText: 'e.g. K. Ramesh',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone Number *',
                        hintText: '9848012345',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().length < 10) return 'Valid phone number required';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email Address',
                  hintText: 'orders@distributor.com',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _addressCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Address',
                        hintText: 'e.g. Governorpet',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _cityCtrl,
                      decoration: const InputDecoration(
                        labelText: 'City',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _gstCtrl,
                      decoration: const InputDecoration(
                        labelText: 'GST Number',
                        hintText: '37AAAAA0000A1Z5',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _termsList.contains(_paymentTerms) ? _paymentTerms : _termsList.first,
                      decoration: const InputDecoration(
                        labelText: 'Payment Terms',
                        border: OutlineInputBorder(),
                      ),
                      items: _termsList.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _paymentTerms = val);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notesCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Notes',
                  hintText: 'e.g. Primary agency for acute antibiotics',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active Supplier', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Active suppliers can be selected for new purchase orders'),
                value: _active,
                activeThumbColor: AppColors.matchaDeep,
                onChanged: (val) => setState(() => _active = val),
              ),
              const SizedBox(height: 24),
              if (_isSaving)
                const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep))
              else
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    backgroundColor: AppColors.matchaDeep,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _saveSupplier,
                  child: Text(isEditing ? 'Update Supplier' : 'Register Supplier',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

