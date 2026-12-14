import 'package:flutter/material.dart';

import '../../../core/services/po_pdf_service.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/utils/po_whatsapp_launcher.dart';
import '../models/purchase_order.dart';
import '../models/supplier.dart';
import '../providers/supplier_po_provider.dart';
import '../widgets/add_item_dialog.dart';
import '../widgets/po_line_item_card.dart';
import '../widgets/supplier_picker_sheet.dart';
import '../../../l10n/catalog.dart';

class CreatePOScreen extends StatefulWidget {
  final PurchaseOrder? editPO;

  const CreatePOScreen({super.key, this.editPO});

  @override
  State<CreatePOScreen> createState() => _CreatePOScreenState();
}

class _CreatePOScreenState extends State<CreatePOScreen> {
  final SupplierPOProvider _provider = SupplierPOProvider();
  final TextEditingController _notesCtrl = TextEditingController();

  Supplier? _selectedSupplier;
  final List<POLineItem> _items = [];
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.editPO != null) {
      final po = widget.editPO!;
      _notesCtrl.text = po.notes ?? '';
      _items.addAll(po.items);
      // Find matching supplier
      _selectedSupplier = _provider.suppliers.firstWhere(
        (s) => s.id == po.supplierId,
        orElse: () => Supplier(
          id: po.supplierId,
          code: 'SUP-000000',
          name: po.supplierName,
          phone: '',
        ),
      );
    } else {
      // Pick first active supplier by default if available
      if (_provider.suppliers.isNotEmpty) {
        _selectedSupplier = _provider.suppliers.firstWhere(
          (s) => s.active && !s.isDeleted,
          orElse: () => _provider.suppliers.first,
        );
      }
    }
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  int get _totalUnits => _items.fold<int>(0, (sum, i) => sum + i.orderedQuantity);
  int get _totalPaise => _items.fold<int>(0, (sum, i) => sum + i.lineTotalPaise);
  double get _totalRupees => _totalPaise / 100.0;

  void _openSupplierPicker() async {
    final chosen = await SupplierPickerSheet.show(context);
    if (chosen != null) {
      setState(() => _selectedSupplier = chosen);
    }
  }

  void _openAddItemDialog({POLineItem? itemToEdit, int? editIndex}) {
    AddItemDialog.show(
      context,
      initialItem: itemToEdit,
      onSave: (savedItem) {
        setState(() {
          if (editIndex != null) {
            _items[editIndex] = savedItem;
          } else {
            _items.add(savedItem);
          }
        });
      },
    );
  }

  Future<void> _submitPO({bool sendImmediately = false}) async {
    if (_selectedSupplier == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Please select a supplier for the purchase order'))),
      );
      return;
    }

    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Please add at least one medicine item to order'))),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final po = PurchaseOrder(
        id: widget.editPO?.id ?? '',
        poNumber: widget.editPO?.poNumber ?? '',
        supplierId: _selectedSupplier!.id,
        supplierName: _selectedSupplier!.name,
        status: sendImmediately ? POStatus.sent : POStatus.draft,
        items: _items,
        totalOrderedUnits: _totalUnits,
        totalReceivedUnits: widget.editPO?.totalReceivedUnits ?? 0,
        estimatedTotalPaise: _totalPaise,
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        sentAt: sendImmediately ? DateTime.now() : null,
      );

      PurchaseOrder? result;
      if (widget.editPO != null) {
        result = await _provider.updatePurchaseOrder(po);
      } else {
        result = await _provider.createPurchaseOrder(po);
        if (result != null && sendImmediately) {
          await _provider.sendPurchaseOrder(result.id);
        }
      }

      if (mounted) {
        if (result != null) {
          if (sendImmediately) {
            try {
              final pharmacy =
                  await PurchaseOrderPdfService().resolvePharmacyProfile();
              await PurchaseOrderPdfService().generateAndStore(
                PoPdfDocumentData(
                  poId: result.id,
                  poNumber: result.poNumber,
                  statusLabel: 'Sent',
                  orderDate: result.createdAt ?? DateTime.now(),
                  sentAt: result.sentAt ?? DateTime.now(),
                  pharmacy: pharmacy,
                  supplierName: _selectedSupplier!.name,
                  supplierCode: _selectedSupplier!.code,
                  supplierContactPerson: _selectedSupplier!.contactPerson,
                  supplierPhone: _selectedSupplier!.phone,
                  supplierEmail: _selectedSupplier!.email,
                  supplierAddress: [
                    if (_selectedSupplier!.address != null &&
                        _selectedSupplier!.address!.trim().isNotEmpty)
                      _selectedSupplier!.address!.trim(),
                    if (_selectedSupplier!.city != null &&
                        _selectedSupplier!.city!.trim().isNotEmpty)
                      _selectedSupplier!.city!.trim(),
                  ].isEmpty
                      ? null
                      : [
                          if (_selectedSupplier!.address != null &&
                              _selectedSupplier!.address!.trim().isNotEmpty)
                            _selectedSupplier!.address!.trim(),
                          if (_selectedSupplier!.city != null &&
                              _selectedSupplier!.city!.trim().isNotEmpty)
                            _selectedSupplier!.city!.trim(),
                        ].join(', '),
                  supplierGstNumber: _selectedSupplier!.gstNumber,
                  paymentTerms: _selectedSupplier!.paymentTerms,
                  items: [
                    for (var i = 0; i < result.items.length; i++)
                      PoPdfLineItemData(
                        serialNumber: i + 1,
                        productName: result.items[i].productName,
                        productCode: result.items[i].productId,
                        orderedQuantity: result.items[i].orderedQuantity,
                        unit: result.items[i].unit,
                        unitRateRupees: result.items[i].unitRateRupees,
                        lineTotalRupees: result.items[i].lineTotalRupees,
                      ),
                  ],
                  subtotalRupees: result.estimatedTotalRupees,
                  grandTotalRupees: result.estimatedTotalRupees,
                  notes: result.notes,
                ),
              );
            } catch (_) {
              // PDF failure must never block PO creation/sending.
            }
            await SupplierPoWhatsApp.sendOrderViaWhatsApp(
              supplierPhone: _selectedSupplier!.phone,
              poNumber: result.poNumber,
              supplierName: _selectedSupplier!.name,
              contactPerson: _selectedSupplier!.contactPerson,
              orderDate: result.createdAt,
              items: _items
                  .map(
                    (i) => PoWhatsAppItem(
                      productName: i.productName,
                      orderedQuantity: i.orderedQuantity,
                      unit: i.unit,
                      unitRateRupees: i.unitRateRupees,
                    ),
                  )
                  .toList(growable: false),
              totalAmountRupees: result.estimatedTotalRupees,
              notes: result.notes,
            );
          }
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tx(sendImmediately
                    ? tx('Purchase Order ${result.poNumber} Sent & opened in WhatsApp!')
                    : tx('Purchase Order ${result.poNumber} saved as Draft!')),
              ),
              backgroundColor: AppColors.matchaDeep,
            ),
          );
          Navigator.of(context).pop(true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tx(_provider.errorMessage ?? 'Failed to save purchase order')),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.editPO != null;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(tx(isEditing ? 'Edit Purchase Order' : 'Create Purchase Order')),
        elevation: 0,
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Section 1: Supplier Selector
            Text(tx('Supplier Information'), style: AppTypography.section),
            const SizedBox(height: 8),
            Material(
              color: AppColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppColors.outline),
              ),
              child: ListTile(
                leading: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.matcha.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.storefront_rounded, color: AppColors.matchaDeep),
                ),
                title: Text(
                  tx(_selectedSupplier?.name ?? 'Select Supplier'),
                  style: AppTypography.bodyStrong,
                ),
                subtitle: Text(
                  tx(_selectedSupplier != null
                      ? tx('${_selectedSupplier!.code} • Terms: ${_selectedSupplier!.paymentTerms}')
                      : 'Tap to choose medicine distributor'),
                  style: AppTypography.caption.copyWith(color: AppColors.inkSoft),
                ),
                trailing: const Icon(Icons.keyboard_arrow_right_rounded, color: AppColors.inkSoft),
                onTap: _openSupplierPicker,
              ),
            ),
            const SizedBox(height: 20),

            // Section 2: Items Header & Add Button
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tx('Order Items (${_items.length})'), style: AppTypography.section),
                    Text(tx('Total: $_totalUnits units • ₹${_totalRupees.toStringAsFixed(2)}'),
                        style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                  ],
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(tx('Add Item')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.matchaDeep,
                    side: const BorderSide(color: AppColors.matchaDeep),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _openAddItemDialog(),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Line items list
            if (_items.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.outline, style: BorderStyle.solid),
                ),
                child: Column(
                  children: [
                    Icon(Icons.medication_outlined, size: 40, color: AppColors.inkSoft),
                    SizedBox(height: 10),
                    Text(tx('No items added yet'), style: TextStyle(fontWeight: FontWeight.w600)),
                    SizedBox(height: 4),
                    Text(
                      tx('Tap "+ Add Item" above to add medicines with quantities and expected rates.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                  ],
                ),
              )
            else
              ..._items.asMap().entries.map((entry) {
                final idx = entry.key;
                final it = entry.value;
                return POLineItemCard(
                  item: it,
                  isEditable: true,
                  onEdit: () => _openAddItemDialog(itemToEdit: it, editIndex: idx),
                  onDelete: () {
                    setState(() => _items.removeAt(idx));
                  },
                );
              }),

            const SizedBox(height: 20),

            // Section 3: Notes
            Text(tx('Order Notes / Refill Instructions'), style: AppTypography.section),
            const SizedBox(height: 8),
            TextField(
              controller: _notesCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                hintText: tx('e.g. Urgent seasonal refill, delivery expected by tomorrow evening...'),
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppColors.outline),
                ),
              ),
            ),
            const SizedBox(height: 24),

            // Summary Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.matcha.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.matcha.withValues(alpha: 0.4)),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(tx('Total Ordered Units:'), style: TextStyle(fontWeight: FontWeight.w600)),
                      Text('$_totalUnits units', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Divider(color: AppColors.outline),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(tx('Estimated Order Value:'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      Text(
                        '₹${_totalRupees.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: AppColors.matchaDeep,
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Action Buttons
            if (_isSaving)
              const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep))
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        side: const BorderSide(color: AppColors.outline),
                      ),
                      onPressed: () => _submitPO(sendImmediately: false),
                      child: Text(tx('Save as Draft'), style: TextStyle(color: AppColors.ink)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        backgroundColor: AppColors.matchaDeep,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => _submitPO(sendImmediately: true),
                      child: Text(tx('Send Order'), style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }
}
