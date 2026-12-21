import 'package:flutter/material.dart';

import '../../../api_session.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/goods_receipt.dart';
import '../models/purchase_order.dart';
import '../providers/supplier_po_provider.dart';
import '../../../l10n/catalog.dart';

class GoodsReceiptFlowScreen extends StatefulWidget {
  final PurchaseOrder po;

  const GoodsReceiptFlowScreen({super.key, required this.po});

  @override
  State<GoodsReceiptFlowScreen> createState() => _GoodsReceiptFlowScreenState();
}

class _LineReceiptState {
  final POLineItem poItem;
  final TextEditingController receivedCtrl;
  final TextEditingController damagedCtrl;
  final TextEditingController batchCtrl;
  final TextEditingController expiryCtrl;
  final TextEditingController reasonCtrl;

  _LineReceiptState({
    required this.poItem,
    required this.receivedCtrl,
    required this.damagedCtrl,
    required this.batchCtrl,
    required this.expiryCtrl,
    required this.reasonCtrl,
  });

  int get receivedNow => int.tryParse(receivedCtrl.text.trim()) ?? 0;
  int get damaged => int.tryParse(damagedCtrl.text.trim()) ?? 0;
  int get accepted => (receivedNow - damaged).clamp(0, receivedNow);
}

class _GoodsReceiptFlowScreenState extends State<GoodsReceiptFlowScreen> {
  final _formKey = GlobalKey<FormState>();
  final SupplierPOProvider _provider = SupplierPOProvider();

  final TextEditingController _invoiceNumCtrl = TextEditingController();
  final TextEditingController _verifiedByCtrl = TextEditingController(text: ApiSession.signedInName);
  final TextEditingController _notesCtrl = TextEditingController();

  final List<_LineReceiptState> _lineStates = [];
  bool _isPosting = false;

  @override
  void initState() {
    super.initState();
    for (final it in widget.po.items) {
      final remaining = it.remainingQuantity;
      _lineStates.add(
        _LineReceiptState(
          poItem: it,
          receivedCtrl: TextEditingController(text: remaining.toString()),
          damagedCtrl: TextEditingController(text: '0'),
          // Empty on purpose: read them off the pack or the bill.
          batchCtrl: TextEditingController(),
          expiryCtrl: TextEditingController(),
          reasonCtrl: TextEditingController(),
        ),
      );
    }
  }

  @override
  void dispose() {
    _invoiceNumCtrl.dispose();
    _verifiedByCtrl.dispose();
    _notesCtrl.dispose();
    for (final l in _lineStates) {
      l.receivedCtrl.dispose();
      l.damagedCtrl.dispose();
      l.batchCtrl.dispose();
      l.expiryCtrl.dispose();
      l.reasonCtrl.dispose();
    }
    super.dispose();
  }

  int get _totalAccepted => _lineStates.fold<int>(0, (sum, l) => sum + l.accepted);
  int get _totalReceivedNow => _lineStates.fold<int>(0, (sum, l) => sum + l.receivedNow);

  bool _isDateExpired(String expiry) {
    try {
      final parts = expiry.split('-');
      if (parts.length >= 2) {
        final year = int.parse(parts[0]);
        final month = int.parse(parts[1]);
        final now = DateTime.now();
        if (year < now.year) return true;
        if (year == now.year && month < now.month) return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _submitReceipt() async {
    if (!_formKey.currentState!.validate()) return;

    if (_verifiedByCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Pharmacist physical verification name is mandatory'))),
      );
      return;
    }

    final itemsToPost = <ReceiptLineItem>[];

    for (final line in _lineStates) {
      if (line.receivedNow <= 0) continue;

      if (line.damaged > line.receivedNow) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Damaged units cannot exceed received units for ${line.poItem.productName}'))),
        );
        return;
      }

      final batch = line.batchCtrl.text.trim();
      if (batch.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Physical batch number is required for ${line.poItem.productName}'))),
        );
        return;
      }

      final expiry = line.expiryCtrl.text.trim();
      if (expiry.isEmpty || _isDateExpired(expiry)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Valid non-expired expiry date is required for ${line.poItem.productName}'))),
        );
        return;
      }

      itemsToPost.add(
        ReceiptLineItem(
          productId: line.poItem.productId,
          productName: line.poItem.productName,
          receivedNow: line.receivedNow,
          damagedOrShort: line.damaged,
          batchNumber: batch,
          expiryDate: expiry,
          unit: line.poItem.unit,
          damageReason: line.reasonCtrl.text.trim().isEmpty ? null : line.reasonCtrl.text.trim(),
        ),
      );
    }

    if (itemsToPost.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Please enter at least one line with quantity received > 0'))),
      );
      return;
    }

    setState(() => _isPosting = true);

    try {
      final key = 'grn_idemp_${widget.po.id}_${DateTime.now().millisecondsSinceEpoch}';
      final receipt = await _provider.recordGoodsReceipt(
        widget.po.id,
        invoiceNumber: _invoiceNumCtrl.text.trim().isEmpty ? null : _invoiceNumCtrl.text.trim(),
        invoiceDate: DateTime.now().toIso8601String().substring(0, 10),
        verifiedBy: _verifiedByCtrl.text.trim(),
        items: itemsToPost,
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        idempotencyKey: key,
      );

      if (mounted) {
        if (receipt != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tx('Goods Receipt Note ${receipt.receiptNumber} posted! Inventory incremented.')),
              backgroundColor: AppColors.matchaDeep,
            ),
          );
          Navigator.of(context).pop(true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tx(_provider.errorMessage ?? 'Failed to record receipt')),
              backgroundColor: AppColors.crimson,
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isPosting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(tx('Record Goods Receipt (GRN)')),
        backgroundColor: AppColors.matchaDeep,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.outline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tx('Order: ${widget.po.poNumber}'), style: AppTypography.bodyStrong.copyWith(fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(tx('Supplier: ${widget.po.supplierName}'), style: AppTypography.caption.copyWith(color: AppColors.inkSoft)),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Verification & Invoice Details
              Text(tx('Shipment & Pharmacist Verification'), style: AppTypography.section),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.outline),
                ),
                child: Column(
                  children: [
                    TextFormField(
                      controller: _verifiedByCtrl,
                      decoration: InputDecoration(
                        labelText: tx('Verified by (Pharmacist Name) *'),
                        prefixIcon: Icon(Icons.person_outline, size: 20),
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Pharmacist verification is mandatory' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _invoiceNumCtrl,
                      decoration: InputDecoration(
                        labelText: tx('Supplier Tax Invoice # (Optional)'),
                        hintText: tx('e.g. INV-2026-9912'),
                        prefixIcon: Icon(Icons.receipt_outlined, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Physical Verification Lines
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(tx('Line Items Physical Count'), style: AppTypography.section),
                  Text(
                    tx('Accepted: $_totalAccepted units'),
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.matchaDeep),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              ..._lineStates.map((line) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.outline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              tx(line.poItem.productName),
                              style: AppTypography.bodyStrong.copyWith(fontSize: 15),
                            ),
                          ),
                          Text(
                            tx('Remaining: ${line.poItem.remainingQuantity} ${line.poItem.unit}'),
                            style: AppTypography.caption.copyWith(color: AppColors.inkSoft, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: line.receivedCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tx('Received Now *'),
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) => setState(() {}),
                              validator: (v) {
                                final val = int.tryParse(v?.trim() ?? '');
                                if (val == null || val < 0) return 'Must be >= 0';
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: line.damagedCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: tx('Damaged/Short'),
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) => setState(() {}),
                              validator: (v) {
                                final val = int.tryParse(v?.trim() ?? '');
                                if (val == null || val < 0) return '>= 0';
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: line.batchCtrl,
                              decoration: InputDecoration(
                                labelText: tx('Batch # *'),
                                hintText: 'BAT-2026-X',
                                border: OutlineInputBorder(),
                              ),
                              validator: (v) => (v == null || v.trim().isEmpty) ? 'Batch required' : null,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: line.expiryCtrl,
                              decoration: InputDecoration(
                                labelText: tx('Expiry (YYYY-MM) *'),
                                hintText: '2028-12',
                                border: OutlineInputBorder(),
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return 'Expiry required';
                                if (_isDateExpired(v.trim())) return 'Already expired!';
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      if (line.damaged > 0) ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: line.reasonCtrl,
                          decoration: InputDecoration(
                            labelText: tx('Damage / Shortage Reason *'),
                            hintText: tx('e.g. crushed in transit'),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.matcha.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(tx('Accepted Stock Addition:'), style: TextStyle(fontSize: 12)),
                            Text(
                              '${line.accepted} ${line.poItem.unit}',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.matchaDeep),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }),

              const SizedBox(height: 16),

              // Summary Box
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.matchaDeep),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(tx('Total Physical Received:'), style: TextStyle(fontWeight: FontWeight.w600)),
                        Text('$_totalReceivedNow units', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(tx('Net Accepted into Stock Ledger:'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(
                          '$_totalAccepted units',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: AppColors.matchaDeep),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              if (_isPosting)
                const Center(child: CircularProgressIndicator(color: AppColors.matchaDeep))
              else
                ElevatedButton.icon(
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  label: Text(tx('Confirm Physical Count & Post Stock'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    backgroundColor: AppColors.matchaDeep,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _submitReceipt,
                ),
              const SizedBox(height: 30),
            ],
          ),
        ),
      ),
    );
  }
}

