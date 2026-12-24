import 'package:flutter/material.dart';

import '../../../core/offline/offline_sync.dart';
import '../ledger_colors.dart';
import '../models/supplier_ledger_models.dart';
import '../services/supplier_ledger_api.dart';
import '../services/supplier_statement_pdf_service.dart';
import '../../../l10n/catalog.dart';

/// Complete Supplier Ledger tab embedded in Supplier Profile (Access Point A).
class SupplierLedgerTab extends StatefulWidget {
  final String supplierId;
  final String supplierName;
  final SupplierLedgerApi? api;

  const SupplierLedgerTab({
    super.key,
    required this.supplierId,
    required this.supplierName,
    this.api,
  });

  @override
  State<SupplierLedgerTab> createState() => _SupplierLedgerTabState();
}

class _SupplierLedgerTabState extends State<SupplierLedgerTab> {
  late final SupplierLedgerApi _api;
  SupplierStatementModel? _statement;
  bool _loading = true;
  String? _error;
  String? _fromDate;
  String? _toDate;
  int _sectionIndex = 0; // 0: History, 1: Invoices, 2: Payments

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? SupplierLedgerApi();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final stmt = await _api.fetchSupplierStatement(
        widget.supplierId,
        fromDate: _fromDate,
        toDate: _toDate,
      );
      if (!mounted) return;
      setState(() {
        _statement = stmt;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _fmt(double v) => '₹${v.toStringAsFixed(2)}';

  String _todayIso() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
    );
    if (picked == null) return;
    setState(() {
      _fromDate = picked.start.toIso8601String().substring(0, 10);
      _toDate = picked.end.toIso8601String().substring(0, 10);
    });
    await _load();
  }

  Future<void> _exportPdf() async {
    final stmt = _statement;
    if (stmt == null) return;
    try {
      await SupplierStatementPdfService.exportStatementPdf(statement: stmt);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Supplier statement PDF exported.'))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('PDF export failed: $e'))),
      );
    }
  }

  Future<void> _openRecordPaymentSheet() async {
    final stmt = _statement;
    if (stmt == null) return;
    final openInvoices = stmt.outstandingInvoices
        .where((i) => i.outstandingAmount > 0 && i.status != 'REVERSED')
        .toList();

    final posted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: LedgerColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _RecordPaymentSheet(
        api: _api,
        supplierId: widget.supplierId,
        supplierName: widget.supplierName,
        openInvoices: openInvoices,
        defaultDate: _todayIso(),
      ),
    );
    if (posted == true) {
      await _load();
    }
  }

  Future<void> _openOpeningBalanceDialog() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _OpeningBalanceDialog(
        api: _api,
        supplierId: widget.supplierId,
        supplierName: widget.supplierName,
        defaultDate: _todayIso(),
      ),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _allocateAdvancePayment(SupplierPaymentModel payment) async {
    final stmt = _statement;
    if (stmt == null) return;
    final openInvoices = stmt.outstandingInvoices
        .where((i) => i.outstandingAmount > 0 && i.status != 'REVERSED')
        .toList();
    if (openInvoices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('No unpaid invoices available to allocate.'))),
      );
      return;
    }

    final controllers = <String, TextEditingController>{};
    double rem = payment.unallocatedAmount;
    for (final inv in openInvoices) {
      final take = rem > 0
          ? (rem < inv.outstandingAmount ? rem : inv.outstandingAmount)
          : 0.0;
      rem = (rem - take).clamp(0.0, double.infinity);
      controllers[inv.id] = TextEditingController(
        text: take > 0 ? take.toStringAsFixed(2) : '',
      );
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Allocate Advance / Unallocated Payment')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx('Available to allocate: ${_fmt(payment.unallocatedAmount)}'),
                  style: const TextStyle(fontSize: 14, color: LedgerColors.textPrimary).copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                ...openInvoices.map((inv) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(tx(inv.invoiceNumber),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              Text(
                                tx('Due: ${_fmt(inv.outstandingAmount)} • ${inv.invoiceDate}'),
                                style: const TextStyle(
                                    fontSize: 12, color: LedgerColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: controllers[inv.id],
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: tx('Amount'),
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tx('Cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tx('Confirm Allocation')),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final allocs = <Map<String, dynamic>>[];
    for (final inv in openInvoices) {
      final val = double.tryParse(controllers[inv.id]?.text.trim() ?? '') ?? 0;
      if (val > 0) {
        allocs.add({
          'payable_invoice_id': inv.id,
          'allocated_amount': val.toStringAsFixed(2),
        });
      }
    }
    if (allocs.isEmpty) return;

    try {
      await _api.allocateExistingPayment(
        supplierId: widget.supplierId,
        paymentId: payment.id,
        allocationDate: _todayIso(),
        allocations: allocs,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Advance allocated successfully.'))),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Allocation failed: $e'))),
      );
    }
  }

  Future<void> _reversePayment(SupplierPaymentModel payment) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('Reverse Supplier Payment')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reversing ${_fmt(payment.amount)} (${payment.paymentMode}) will '
              'restore allocated invoice balances and append an auditable reversal entry.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              decoration: InputDecoration(
                labelText: tx('Reversal Reason (required)'),
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tx('Cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(foregroundColor: Colors.white, backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tx('Confirm Reversal')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (reasonCtrl.text.trim().length < 3) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Please enter a reversal reason.'))),
      );
      return;
    }

    try {
      await _api.reversePayment(
        supplierId: widget.supplierId,
        paymentId: payment.id,
        reason: reasonCtrl.text.trim(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Payment reversed and balances restored.'))),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Reversal failed: $e'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 40, color: Colors.red),
              const SizedBox(height: 8),
              Text(tx(_error!), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _load, child: Text(tx('Retry'))),
            ],
          ),
        ),
      );
    }

    final stmt = _statement!;
    final s = stmt.summary;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. KPI Summary Grid
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _kpiTile('Opening Payable', _fmt(s.openingPayable), LedgerColors.textPrimary),
              _kpiTile('Total Purchases', _fmt(s.totalPurchases), LedgerColors.textPrimary),
              _kpiTile('Total Payments', _fmt(s.totalPayments), Colors.teal.shade800),
              _kpiTile(
                'Gross Outstanding',
                _fmt(s.grossOutstandingPayable),
                s.grossOutstandingPayable > 0
                    ? Colors.deepOrange.shade700
                    : Colors.green.shade700,
              ),
              _kpiTile(
                'Available Advance',
                _fmt(s.availableAdvance),
                Colors.indigo.shade700,
              ),
              _kpiTile(
                'Overdue',
                _fmt(s.overdueAmount),
                s.overdueAmount > 0 ? Colors.red.shade700 : LedgerColors.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 2. Action Buttons Row
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: Text(tx('Record Payment')),
                onPressed: _openRecordPaymentSheet,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                label: Text(tx('Opening Balance')),
                onPressed: _openOpeningBalanceDialog,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.date_range_outlined, size: 18),
                label: Text(
                  tx(_fromDate != null ? '$_fromDate → $_toDate' : 'Date Range'),
                ),
                onPressed: _pickDateRange,
              ),
              if (_fromDate != null)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _fromDate = null;
                      _toDate = null;
                    });
                    _load();
                  },
                  child: Text(tx('Clear Dates')),
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: Text(tx('Export PDF')),
                onPressed: _exportPdf,
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 3. Section Selector (History / Invoices / Payments)
          SegmentedButton<int>(
            segments: [
              ButtonSegment(
                value: 0,
                label: Text(tx('Ledger (${stmt.entries.length})')),
              ),
              ButtonSegment(
                value: 1,
                label: Text(tx('Invoices (${stmt.outstandingInvoices.length})')),
              ),
              ButtonSegment(
                value: 2,
                label: Text(tx('Payments (${stmt.payments.length})')),
              ),
            ],
            selected: {_sectionIndex},
            onSelectionChanged: (sel) =>
                setState(() => _sectionIndex = sel.first),
          ),
          const SizedBox(height: 12),

          if (_sectionIndex == 0) _buildHistoryList(stmt),
          if (_sectionIndex == 1) _buildInvoicesList(stmt),
          if (_sectionIndex == 2) _buildPaymentsList(stmt),
        ],
      ),
    );
  }

  Widget _kpiTile(String label, String value, Color valueColor) {
    return Container(
      width: 158,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: LedgerColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: LedgerColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tx(label),
            style: const TextStyle(fontSize: 11, color: LedgerColors.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            tx(value),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryList(SupplierStatementModel stmt) {
    if (stmt.entries.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(tx('No ledger transactions recorded for this supplier yet.')),
        ),
      );
    }
    return Column(
      children: stmt.entries.map((e) {
        final isCredit = e.creditAmount > 0;
        final isDebit = e.debitAmount > 0;
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      tx(e.entryDate),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    // The type tag gives way on small phones so the date and
                    // balance always fit.
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: LedgerColors.primarySoft,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          tx(e.transactionType),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Spacer(),
                    Text(
                      tx('Bal: ${_fmt(e.runningBalance)}'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(tx(e.description), style: const TextStyle(fontSize: 14, color: LedgerColors.textPrimary)),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Ref: ${e.referenceNumber ?? '-'}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: LedgerColors.textSecondary,
                      ),
                    ),
                    Row(
                      children: [
                        if (isDebit)
                          Text(
                            'Dr ${_fmt(e.debitAmount)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.teal.shade800,
                            ),
                          ),
                        if (isCredit)
                          Text(
                            'Cr ${_fmt(e.creditAmount)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.deepOrange.shade800,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildInvoicesList(SupplierStatementModel stmt) {
    if (stmt.outstandingInvoices.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text(tx('No supplier purchase invoices recorded yet.'))),
      );
    }
    return Column(
      children: stmt.outstandingInvoices.map((inv) {
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Row(
              children: [
                Text(
                  tx(inv.invoiceNumber),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 8),
                if (inv.isOverdue)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red.shade100,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'OVERDUE ${inv.daysOverdue}d',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.red.shade900,
                      ),
                    ),
                  ),
              ],
            ),
            subtitle: Text(
              'Date: ${inv.invoiceDate} • Total: ${_fmt(inv.payableAmount)} • '
              'Paid: ${_fmt(inv.allocatedAmount)}',
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  tx(_fmt(inv.outstandingAmount)),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: inv.outstandingAmount > 0
                        ? Colors.deepOrange.shade800
                        : Colors.green.shade700,
                  ),
                ),
                Text(
                  tx(inv.status),
                  style: const TextStyle(fontSize: 11, color: LedgerColors.textSecondary),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildPaymentsList(SupplierStatementModel stmt) {
    if (stmt.payments.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text(tx('No supplier payments recorded yet.'))),
      );
    }
    return Column(
      children: stmt.payments.map((p) {
        final isPosted = p.status == 'POSTED';
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${_fmt(p.amount)} • ${p.paymentMode}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    Text(
                      tx(p.status),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: isPosted ? Colors.green.shade700 : Colors.red.shade700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${p.paymentDate} • ${p.paymentType} • Ref: ${p.referenceNumber ?? '-'}',
                  style: const TextStyle(fontSize: 12, color: LedgerColors.textSecondary),
                ),
                if (isPosted)
                  Text(
                    tx('Allocated: ${_fmt(p.allocatedAmount)} • Unallocated/Advance: ${_fmt(p.unallocatedAmount)}'),
                    style: const TextStyle(fontSize: 12),
                  ),
                if (p.reversalReason != null)
                  Text(
                    tx('Reversed: ${p.reversalReason}'),
                    style: TextStyle(fontSize: 12, color: Colors.red.shade700),
                  ),
                if (isPosted)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (p.unallocatedAmount > 0)
                        TextButton.icon(
                          icon: const Icon(Icons.call_split, size: 16),
                          label: Text(tx('Allocate Advance')),
                          onPressed: () => _allocateAdvancePayment(p),
                        ),
                      TextButton.icon(
                        icon: const Icon(Icons.undo, size: 16, color: Colors.red),
                        label: Text(
                          tx('Reverse'),
                          style: TextStyle(color: Colors.red),
                        ),
                        onPressed: () => _reversePayment(p),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _RecordPaymentSheet extends StatefulWidget {
  final SupplierLedgerApi api;
  final String supplierId;
  final String supplierName;
  final List<SupplierPayableInvoiceModel> openInvoices;
  final String defaultDate;

  const _RecordPaymentSheet({
    required this.api,
    required this.supplierId,
    required this.supplierName,
    required this.openInvoices,
    required this.defaultDate,
  });

  @override
  State<_RecordPaymentSheet> createState() => _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends State<_RecordPaymentSheet> {
  String _paymentType = 'INVOICE_PAYMENT';
  String _paymentMode = 'UPI';
  final _amountCtrl = TextEditingController();
  late final TextEditingController _dateCtrl;
  final _refCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final Map<String, TextEditingController> _allocCtrls = {};
  bool _retainExcessAsAdvance = true;
  bool _confirmAsAdvance = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _dateCtrl = TextEditingController(text: widget.defaultDate);
    for (final inv in widget.openInvoices) {
      _allocCtrls[inv.id] = TextEditingController();
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _dateCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    for (final c in _allocCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  double get _enteredAmount =>
      double.tryParse(_amountCtrl.text.trim()) ?? 0.0;

  double get _totalAllocated {
    double sum = 0.0;
    for (final c in _allocCtrls.values) {
      sum += double.tryParse(c.text.trim()) ?? 0.0;
    }
    return sum;
  }

  Future<void> _suggestOldestFirst() async {
    final amt = _enteredAmount;
    if (amt <= 0) {
      setState(() => _error = 'Enter a payment amount first.');
      return;
    }
    setState(() => _error = null);
    try {
      final resp = await widget.api.suggestAllocation(widget.supplierId, amt);
      for (final c in _allocCtrls.values) {
        c.text = '';
      }
      for (final item in resp.suggestions) {
        final ctrl = _allocCtrls[item.payableInvoiceId];
        if (ctrl != null && item.suggestedAllocation > 0) {
          ctrl.text = item.suggestedAllocation.toStringAsFixed(2);
        }
      }
      setState(() {});
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _submit() async {
    final amt = _enteredAmount;
    if (amt <= 0) {
      setState(() => _error = 'Payment amount must be greater than 0.');
      return;
    }
    final allocations = <Map<String, dynamic>>[];
    if (_paymentType == 'INVOICE_PAYMENT') {
      for (final inv in widget.openInvoices) {
        final val = double.tryParse(_allocCtrls[inv.id]?.text.trim() ?? '') ?? 0;
        if (val > 0) {
          allocations.add({
            'payable_invoice_id': inv.id,
            'allocated_amount': val.toStringAsFixed(2),
          });
        }
      }
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final idemKey =
          'pay-${widget.supplierId}-${DateTime.now().millisecondsSinceEpoch}';
      final waitingBefore = OfflineSync.instance.pendingCount;
      await widget.api.recordPayment(
        supplierId: widget.supplierId,
        supplierName: widget.supplierName,
        paymentType: _paymentType,
        paymentDate: _dateCtrl.text.trim(),
        amount: amt,
        paymentMode: _paymentMode,
        referenceNumber: _refCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
        allocations: allocations,
        retainExcessAsAdvance: _retainExcessAsAdvance,
        confirmAsAdvance:
            _paymentType == 'ADVANCE_PAYMENT' ? _confirmAsAdvance : false,
        idempotencyKey: idemKey,
      );
      if (!mounted) return;
      if (OfflineSync.instance.pendingCount > waitingBefore) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tx('Offline: supplier payment saved. It shows in the ledger once it syncs.')),
        ));
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final excess = (_enteredAmount - _totalAllocated).clamp(0.0, double.infinity);

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx('Record Payment — ${widget.supplierName}'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: LedgerColors.textPrimary).copyWith(fontSize: 18),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'INVOICE_PAYMENT', label: Text(tx('Invoice'))),
                ButtonSegment(value: 'GENERAL_PAYMENT', label: Text(tx('General'))),
                ButtonSegment(value: 'ADVANCE_PAYMENT', label: Text(tx('Advance'))),
              ],
              selected: {_paymentType},
              onSelectionChanged: (sel) =>
                  setState(() => _paymentType = sel.first),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _amountCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: tx('Amount (₹)'),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _paymentMode,
                    decoration: InputDecoration(
                      labelText: tx('Mode'),
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      DropdownMenuItem(value: 'UPI', child: Text('UPI')),
                      DropdownMenuItem(value: 'BANK_TRANSFER', child: Text(tx('Bank'))),
                      DropdownMenuItem(value: 'CASH', child: Text(tx('Cash'))),
                      DropdownMenuItem(value: 'CHEQUE', child: Text(tx('Cheque'))),
                      DropdownMenuItem(value: 'CARD', child: Text(tx('Card'))),
                      DropdownMenuItem(value: 'OTHER', child: Text(tx('Other'))),
                    ],
                    onChanged: (v) =>
                        setState(() => _paymentMode = v ?? 'UPI'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _dateCtrl,
                    decoration: InputDecoration(
                      labelText: tx('Payment Date (YYYY-MM-DD)'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _refCtrl,
                    decoration: InputDecoration(
                      labelText: tx('UTR / Cheque / Ref #'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesCtrl,
              decoration: InputDecoration(
                labelText: tx('Notes (optional)'),
                border: OutlineInputBorder(),
              ),
            ),
            if (_paymentType == 'INVOICE_PAYMENT' &&
                widget.openInvoices.isNotEmpty) ...[
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    tx('Invoice Allocation (Editable)'),
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.auto_fix_high, size: 16),
                    label: Text(tx('Suggest Oldest First')),
                    onPressed: _suggestOldestFirst,
                  ),
                ],
              ),
              ...widget.openInvoices.map((inv) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tx(inv.invoiceNumber),
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              tx('${inv.invoiceDate} • Due ₹${inv.outstandingAmount.toStringAsFixed(2)}'),
                              style: const TextStyle(
                                fontSize: 12,
                                color: LedgerColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: _allocCtrls[inv.id],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: tx('Allocate'),
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              if (excess > 0)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _retainExcessAsAdvance,
                  onChanged: (v) =>
                      setState(() => _retainExcessAsAdvance = v ?? true),
                  title: Text(
                    tx('Retain excess ₹${excess.toStringAsFixed(2)} as Supplier Advance'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
            if (_paymentType == 'ADVANCE_PAYMENT')
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _confirmAsAdvance,
                onChanged: (v) =>
                    setState(() => _confirmAsAdvance = v ?? true),
                title: Text(
                  tx('Confirm payment as Supplier Advance (kept separate from invoice payables)'),
                  style: TextStyle(fontSize: 13),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(tx(_error!), style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _submitting ? null : _submit,
                child: Text(
                  tx(_submitting ? 'Posting Payment...' : 'Confirm & Post Payment'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OpeningBalanceDialog extends StatefulWidget {
  final SupplierLedgerApi api;
  final String supplierId;
  final String supplierName;
  final String defaultDate;

  const _OpeningBalanceDialog({
    required this.api,
    required this.supplierId,
    required this.supplierName,
    required this.defaultDate,
  });

  @override
  State<_OpeningBalanceDialog> createState() => _OpeningBalanceDialogState();
}

class _OpeningBalanceDialogState extends State<_OpeningBalanceDialog> {
  String _balanceType = 'OPENING_PAYABLE';
  final _amountCtrl = TextEditingController();
  late final TextEditingController _dateCtrl;
  final _refCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _dateCtrl = TextEditingController(text: widget.defaultDate);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _dateCtrl.dispose();
    _refCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amt = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    if (amt <= 0) {
      setState(() => _error = 'Enter a valid amount greater than 0.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final waitingBefore = OfflineSync.instance.pendingCount;
      await widget.api.createOpeningBalance(
        supplierId: widget.supplierId,
        supplierName: widget.supplierName,
        balanceType: _balanceType,
        amount: amt,
        effectiveDate: _dateCtrl.text.trim(),
        referenceNumber: _refCtrl.text.trim(),
        description: _descCtrl.text.trim(),
      );
      if (!mounted) return;
      if (OfflineSync.instance.pendingCount > waitingBefore) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tx('Offline: opening balance saved. It shows in the ledger once it syncs.')),
        ));
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tx('Set Opening Balance')),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(
                    value: 'OPENING_PAYABLE',
                    label: Text(tx('Payable')),
                  ),
                  ButtonSegment(
                    value: 'OPENING_ADVANCE',
                    label: Text(tx('Advance')),
                  ),
                ],
                selected: {_balanceType},
                onSelectionChanged: (sel) =>
                    setState(() => _balanceType = sel.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amountCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: tx('Opening Amount (₹)'),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _dateCtrl,
                decoration: InputDecoration(
                  labelText: tx('Effective Date (YYYY-MM-DD)'),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _refCtrl,
                decoration: InputDecoration(
                  labelText: tx('Reference (optional)'),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                decoration: InputDecoration(
                  labelText: tx('Description / Notes'),
                  border: OutlineInputBorder(),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(tx(_error!), style: const TextStyle(color: Colors.red)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tx('Cancel')),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(tx(_saving ? 'Saving...' : 'Save Opening Balance')),
        ),
      ],
    );
  }
}
