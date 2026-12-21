import 'dart:math';
import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/models/supplier.dart';
import '../../../core/theme/app_theme.dart';
import '../../../features/suppliers/widgets/supplier_picker_sheet.dart';
import '../models/batch_model.dart';
import '../services/inventory_service.dart';
import '../../../l10n/catalog.dart';

class ReturnToSupplierDialog extends StatefulWidget {
  final InventoryService service;
  final BatchItem batch;

  /// Set to return stock waiting in quarantine: how much of it there is.
  final double? quarantinedQuantity;

  const ReturnToSupplierDialog({
    super.key,
    required this.service,
    required this.batch,
    this.quarantinedQuantity,
  });

  @override
  State<ReturnToSupplierDialog> createState() => _ReturnToSupplierDialogState();
}

class _ReturnToSupplierDialogState extends State<ReturnToSupplierDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _supplierIdController;
  late TextEditingController _quantityController;
  late TextEditingController _invoiceRefController;
  late TextEditingController _creditNoteController;
  late TextEditingController _actorIdController;
  late TextEditingController _notesController;

  // Sent with the return so a retry never records it twice.
  late final String _idempotencyKey = _generateIdempotencyKey();

  String _selectedReason = 'Near Expiry (Vendor Return Window)';
  bool _isSubmitting = false;
  String? _errorMessage;

  // Set when a saved supplier was picked; typing over the name clears it.
  Supplier? _pickedSupplier;
  bool _isLoadingSuppliers = false;

  final List<String> _returnReasons = [
    'Near Expiry (Vendor Return Window)',
    'Expired Stock Return',
    'Damaged / Defective Packaging',
    'Manufacturer Batch Recall',
    'Excess Overstock / Slow Moving',
    'Contractual Return Agreement',
  ];

  bool get _fromQuarantine => widget.quarantinedQuantity != null;
  double get _available => widget.quarantinedQuantity ?? widget.batch.currentQuantity;

  @override
  void initState() {
    super.initState();
    final defaultQty = _available > 0
        ? (_available > 10 && !_fromQuarantine ? 10.0 : _available)
        : 1.0;
    if (_fromQuarantine) _selectedReason = 'Expired Stock Return';

    // Supplier and document numbers start empty: they are saved as typed.
    _supplierIdController = TextEditingController();
    _quantityController = TextEditingController(text: defaultQty.toStringAsFixed(0));
    _invoiceRefController = TextEditingController();
    _creditNoteController = TextEditingController();
    _actorIdController = TextEditingController(text: 'PHARMACIST-RETURN');
    _notesController = TextEditingController();
  }

  @override
  void dispose() {
    _supplierIdController.dispose();
    _quantityController.dispose();
    _invoiceRefController.dispose();
    _creditNoteController.dispose();
    _actorIdController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  String _generateIdempotencyKey() {
    return 'IDEM-RET-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
  }

  double get _returnQuantity => double.tryParse(_quantityController.text.trim()) ?? 0.0;
  double get _returnValue => _returnQuantity * widget.batch.purchaseRate;

  Future<void> _pickSupplier() async {
    setState(() {
      _isLoadingSuppliers = true;
      _errorMessage = null;
    });
    // Asked from the server each time: only this shop's own suppliers.
    final rows = await ApiClient().getSuppliers(storeId: widget.service.currentStoreId);
    if (!mounted) return;
    final suppliers =
        rows.map(Supplier.fromJson).where((s) => s.isActive && s.name.trim().isNotEmpty).toList();
    setState(() {
      _isLoadingSuppliers = false;
      if (suppliers.isEmpty) _errorMessage = 'No saved suppliers found. Type the supplier name instead.';
    });
    if (suppliers.isEmpty) return;

    final chosen = await SupplierPickerSheet.show(context, suppliers: suppliers);
    if (chosen == null || !mounted) return;
    setState(() {
      _pickedSupplier = chosen;
      _supplierIdController.text = chosen.name;
    });
  }

  Future<void> _submitReturn() async {
    if (!_formKey.currentState!.validate()) return;

    final qty = _returnQuantity;
    if (qty <= 0) {
      setState(() => _errorMessage = 'Return quantity must be strictly greater than 0');
      return;
    }
    if (qty > _available) {
      setState(() => _errorMessage = tx('Cannot return more than active stock (${_available.toStringAsFixed(0)})'));
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final err = await widget.service.returnToSupplierAsync(
        batchId: widget.batch.id,
        supplierId: _pickedSupplier?.id ?? _supplierIdController.text.trim(),
        supplierName: _pickedSupplier?.name,
        quantity: qty,
        returnReason: _selectedReason,
        idempotencyKey: _idempotencyKey,
        supplierInvoiceRef: _invoiceRefController.text.trim(),
        creditNoteNumber: _creditNoteController.text.trim(),
        actorId: _actorIdController.text.trim(),
        notes: _notesController.text.trim(),
        fromQuarantine: _fromQuarantine,
      );

      if (!mounted) return;

      if (err != null) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = err;
        });
      } else {
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_outline, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tx('Successfully returned ${qty.toStringAsFixed(0)} ${widget.batch.baseUnit} of batch ${widget.batch.batchNumber} to supplier.'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            backgroundColor: AppTheme.primaryTealDark,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = tx('Failed to process return: $e');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(
        top: 20,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
              // Header Row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(Icons.reply_outlined, color: AppTheme.primaryTealDark, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx('Return Stock to Supplier'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.slateDark,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18, color: AppTheme.slateMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Batch Summary Card
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.slateBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            tx(widget.batch.productName),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.slateDark,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.tealTint,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: AppTheme.primaryTeal.withOpacity(0.3)),
                          ),
                          child: Text(
                            tx('Lot: ${widget.batch.batchNumber}'),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryTealDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(
                          tx(_fromQuarantine
                              ? 'In quarantine: ${_available.toStringAsFixed(0)} ${widget.batch.baseUnit}'
                              : 'Available Stock: ${_available.toStringAsFixed(0)} ${widget.batch.baseUnit}'),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.slateBody,
                          ),
                        ),
                        Text(
                          tx('Purchase Cost: ₹${widget.batch.purchaseRate.toStringAsFixed(2)}'),
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.slateMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // Error banner if any
              if (_errorMessage != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.roseLight,
                    border: Border.all(color: AppTheme.roseDanger.withOpacity(0.4)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, size: 16, color: AppTheme.roseDanger),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tx(_errorMessage!),
                          style: const TextStyle(fontSize: 11, color: AppTheme.roseDanger, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),

              // Supplier: picked from the saved ones, or typed
              Row(
                children: [
                  Expanded(
                    child: Text(tx('Supplier'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark)),
                  ),
                  TextButton.icon(
                    key: const Key('choose_supplier'),
                    onPressed: _isLoadingSuppliers || _isSubmitting ? null : _pickSupplier,
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.primaryTeal,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: _isLoadingSuppliers
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.storefront_outlined, size: 16),
                    label: Text(tx('Choose saved supplier'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              TextFormField(
                key: const Key('return_supplier'),
                controller: _supplierIdController,
                style: _fieldStyle,
                decoration: _inputDecoration(tx('Choose a saved supplier or type a name')),
                onChanged: (_) => _pickedSupplier = null,
                validator: (val) =>
                    val == null || val.trim().isEmpty ? tx('Choose a saved supplier or type a name') : null,
              ),

              const SizedBox(height: 12),

              // Return quantity and value. The labels have their own row, so
              // the boxes stay level even when a label wraps to two lines.
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(
                      tx('Return Quantity (${widget.batch.baseUnit})'),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Text(
                      tx('Return Value'),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _quantityController,
                      style: _fieldStyle,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: _inputDecoration(tx('Max: ${_available.toStringAsFixed(0)}')),
                      onChanged: (_) => setState(() {}),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) return 'Required';
                        final parsed = double.tryParse(val.trim());
                        if (parsed == null || parsed <= 0) return 'Must be > 0';
                        if (parsed > _available) return 'Exceeds stock';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: InputDecorator(
                      key: const Key('return_value'),
                      decoration: _inputDecoration('').copyWith(fillColor: AppTheme.amberLight),
                      child: Text(
                        '₹${_returnValue.toStringAsFixed(2)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _fieldStyle.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // Return Reason Dropdown
              Text(tx('Return Reason'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark)),
              const SizedBox(height: 4),
              InputDecorator(
                decoration: _inputDecoration(''),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedReason,
                    isExpanded: true,
                    isDense: true,
                    iconSize: 20,
                    style: _fieldStyle,
                    items: _returnReasons.map((r) {
                      return DropdownMenuItem<String>(
                        value: r,
                        child: Text(tx(r)),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _selectedReason = val);
                    },
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Supplier Invoice Ref & Credit Note row
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx('Supplier Invoice Ref'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark)),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _invoiceRefController,
                          style: _fieldStyle,
                          decoration: _inputDecoration('e.g. INV-9921'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx('Credit Note No.'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark)),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _creditNoteController,
                          style: _fieldStyle,
                          decoration: _inputDecoration('e.g. CN-4401'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // Notes
              Text(tx('Audit Notes (Optional)'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.slateDark)),
              const SizedBox(height: 4),
              TextFormField(
                controller: _notesController,
                style: _fieldStyle,
                maxLines: 2,
                decoration: _inputDecoration('Additional context for supplier return...'),
              ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            // Submit & Cancel buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      side: const BorderSide(color: AppTheme.slateBorder),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(tx('Cancel'), style: TextStyle(fontSize: 12, color: AppTheme.slateDark, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    key: const Key('confirm_return'),
                    onPressed: _isSubmitting ? null : _submitReturn,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTealDark,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      elevation: 0,
                    ),
                    child: _isSubmitting
                        ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(tx('Confirm Return'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // One text size in every box, so boxes side by side are the same height.
  static const _fieldStyle = TextStyle(fontSize: 14, color: AppTheme.slateDark);

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 13, color: AppTheme.slateMuted),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      filled: true,
      fillColor: AppTheme.surfaceCard,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.slateBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.slateBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppTheme.primaryTeal, width: 1.5),
      ),
    );
  }
}
