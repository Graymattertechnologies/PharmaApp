import 'package:flutter/material.dart';

import '../../../api_session.dart';
import '../ledger_colors.dart';
import '../models/supplier_ledger_models.dart';
import '../services/supplier_ledger_api.dart';
import '../widgets/supplier_ledger_tab.dart';
import '../../../l10n/catalog.dart';

/// Supplier Ledger: every supplier's balance, plus outstanding, overdue and
/// payment reports. Opened from the Suppliers screen.
class CentralSupplierLedgerScreen extends StatefulWidget {
  final SupplierLedgerApi? api;

  const CentralSupplierLedgerScreen({super.key, this.api});

  @override
  State<CentralSupplierLedgerScreen> createState() =>
      _CentralSupplierLedgerScreenState();
}

class _CentralSupplierLedgerScreenState
    extends State<CentralSupplierLedgerScreen> {
  late final SupplierLedgerApi _api;
  String _filter = 'all';
  String _search = '';
  bool _loading = true;
  String? _error;
  CentralSupplierLedgerModel? _ledger;

  // Reports tab state
  // 0: Outstanding invoices, 1: Overdue, 2: Payment history, 3: Advances
  int _reportType = 0;
  List<SupplierPayableInvoiceModel> _invoiceReport = const [];
  List<SupplierPaymentModel> _paymentReport = const [];
  CentralSupplierLedgerModel? _advanceReport;
  bool _loadingReport = false;
  String? _reportError;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? SupplierLedgerApi();
    // An admin's shop comes from the picker on the Suppliers screen; without
    // one the API would answer 400 SHOP_REQUIRED.
    if (_waitingForShop) {
      _loading = false;
      return;
    }
    _loadCentral();
    _loadReport();
  }

  /// A super admin has no shop of their own; owners always do.
  bool get _waitingForShop =>
      widget.api == null &&
      ApiSession.user['role']?.toString() == 'SUPER_ADMIN' &&
      (ApiSession.user['storeId'] ?? '').toString().isEmpty;

  /// Overdue first, then the biggest dues, then the rest by name.
  List<SupplierLedgerSummaryModel> get _sortedSuppliers {
    final list = [...?_ledger?.suppliers];
    list.sort((a, b) {
      final overdue = b.overdueAmount.compareTo(a.overdueAmount);
      if (overdue != 0) return overdue;
      final due = b.netSupplierPosition.compareTo(a.netSupplierPosition);
      if (due != 0) return due;
      return a.supplierName.toLowerCase().compareTo(b.supplierName.toLowerCase());
    });
    return list;
  }

  Future<void> _loadCentral() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.fetchCentralLedger(
        filter: _filter,
        search: _search,
      );
      if (!mounted) return;
      setState(() {
        _ledger = data;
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

  Future<void> _loadReport() async {
    setState(() {
      _loadingReport = true;
      _reportError = null;
    });
    try {
      if (_reportType == 3) {
        final advances = await _api.fetchAdvancesReport();
        if (!mounted) return;
        setState(() {
          _advanceReport = advances;
          _loadingReport = false;
        });
      } else if (_reportType == 1) {
        final overdue = await _api.fetchOverdueInvoicesReport();
        if (!mounted) return;
        setState(() {
          _invoiceReport = overdue;
          _loadingReport = false;
        });
      } else if (_reportType == 2) {
        final pays = await _api.fetchPaymentHistoryReport();
        if (!mounted) return;
        setState(() {
          _paymentReport = pays;
          _loadingReport = false;
        });
      } else {
        final invs = await _api.fetchOutstandingInvoicesReport();
        if (!mounted) return;
        setState(() {
          _invoiceReport = invs;
          _loadingReport = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingReport = false;
        _reportError = e.toString();
      });
    }
  }

  String _fmt(double v) => '₹${v.toStringAsFixed(2)}';

  void _openSupplierLedger(SupplierLedgerSummaryModel supplier) {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => SupplierLedgerScreen(
              supplierId: supplier.supplierId,
              supplierName: supplier.supplierName,
              api: _api,
            ),
          ),
        )
        .then((_) => _loadCentral());
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: LedgerColors.background,
        appBar: AppBar(title: Text(tx('Supplier Ledger'))),
        body: _waitingForShop
            ? Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    tx('Choose a shop on the Suppliers screen first.'),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : Column(
          children: [
            Material(
              color: LedgerColors.surface,
              child: TabBar(
                tabs: [
                  Tab(text: tx('Supplier Balances')),
                  Tab(text: tx('Reports & Statements')),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildCentralTab(),
                  _buildReportsTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCentralTab() {
    final filters = const [
      ('all', 'All'),
      ('outstanding', 'Outstanding'),
      ('advance', 'Advance'),
      ('overdue', 'Overdue'),
      ('zero', 'Zero Balance'),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            decoration: InputDecoration(
              hintText: tx('Search supplier name or phone...'),
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (q) {
              _search = q;
              _loadCentral();
            },
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: filters.map((f) {
              final selected = _filter == f.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(tx(f.$2)),
                  selected: selected,
                  onSelected: (_) {
                    setState(() => _filter = f.$1);
                    _loadCentral();
                  },
                ),
              );
            }).toList(),
          ),
        ),
        if (_ledger != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _summaryPill('Purchases', _fmt(_ledger!.totalPurchases)),
                  _summaryPill('Paid', _fmt(_ledger!.totalPayments)),
                  _summaryPill(
                    'Outstanding',
                    _fmt(_ledger!.totalGrossOutstanding),
                    highlight: Colors.deepOrange.shade700,
                  ),
                  _summaryPill(
                    'Advance',
                    _fmt(_ledger!.totalAvailableAdvance),
                    highlight: Colors.indigo.shade700,
                  ),
                  _summaryPill(
                    'Overdue',
                    _fmt(_ledger!.totalOverdue),
                    highlight: Colors.red.shade700,
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tx(_error!)),
                          const SizedBox(height: 8),
                          ElevatedButton(
                            onPressed: _loadCentral,
                            child: Text(tx('Retry')),
                          ),
                        ],
                      ),
                    )
                  : _ledger == null || _ledger!.suppliers.isEmpty
                      ? Center(
                          child: Text(tx('No suppliers match the selected filter.')),
                        )
                      : RefreshIndicator(
                          onRefresh: _loadCentral,
                          child: ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: _sortedSuppliers.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final sup = _sortedSuppliers[idx];
                              return Card(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => _openSupplierLedger(sup),
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                tx(sup.supplierName),
                                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: LedgerColors.textPrimary)
                                                    .copyWith(fontSize: 15),
                                              ),
                                            ),
                                            if (sup.overdueAmount > 0)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: Colors.red.shade100,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  tx('Overdue ${_fmt(sup.overdueAmount)}'),
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                    color: Colors.red.shade900,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        if (sup.phone != null &&
                                            sup.phone!.isNotEmpty)
                                          Text(
                                            tx(sup.phone!),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: LedgerColors.textSecondary,
                                            ),
                                          ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 14,
                                          runSpacing: 4,
                                          children: [
                                            Text(
                                              tx('Purchases: ${_fmt(sup.totalPurchases)}'),
                                              style:
                                                  const TextStyle(fontSize: 12),
                                            ),
                                            Text(
                                              tx('Paid: ${_fmt(sup.totalPayments)}'),
                                              style:
                                                  const TextStyle(fontSize: 12),
                                            ),
                                            Text(
                                              tx('Outstanding: ${_fmt(sup.grossOutstandingPayable)}'),
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: sup.grossOutstandingPayable >
                                                        0
                                                    ? Colors.deepOrange.shade800
                                                    : Colors.green.shade700,
                                              ),
                                            ),
                                            if (sup.availableAdvance > 0)
                                              Text(
                                                tx('Advance: ${_fmt(sup.availableAdvance)}'),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.indigo.shade700,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _summaryPill(String label, String value, {Color? highlight}) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: LedgerColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: LedgerColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tx(label),
            style: const TextStyle(fontSize: 10, color: LedgerColors.textSecondary),
          ),
          Text(
            tx(value),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: highlight ?? LedgerColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReportsTab() {
    return Column(
      children: [
        // Chips wrap onto a second line on small phones.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (value, label) in const [
                (0, 'Outstanding'),
                (1, 'Overdue'),
                (2, 'Payments'),
                (3, 'Advances'),
              ])
                ChoiceChip(
                  key: Key('ledger_report_$value'),
                  label: Text(tx(label)),
                  selected: _reportType == value,
                  onSelected: (_) {
                    if (_reportType == value) return;
                    setState(() => _reportType = value);
                    _loadReport();
                  },
                ),
            ],
          ),
        ),
        Expanded(
          child: _loadingReport
              ? const Center(child: CircularProgressIndicator())
              : _reportError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(tx('Could not load this report.'), textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            OutlinedButton(onPressed: _loadReport, child: Text(tx('Try again'))),
                          ],
                        ),
                      ),
                    )
              : _reportType == 3
                  ? _buildAdvancesReport()
              : _reportType == 2
                  ? _paymentReport.isEmpty
                      ? Center(child: Text(tx('No supplier payments yet.')))
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: _paymentReport.length,
                          itemBuilder: (_, i) {
                            final p = _paymentReport[i];
                            return Card(
                              child: ListTile(
                                title: Text(
                                  '${p.supplierName} • ${_fmt(p.amount)}',
                                ),
                                subtitle: Text(
                                  '${p.paymentDate} • ${p.paymentMode} • ${p.paymentType}',
                                ),
                                trailing: Text(tx(p.status)),
                              ),
                            );
                          },
                        )
                  : _invoiceReport.isEmpty
                      ? Center(
                          child: Text(tx(_reportType == 1
                              ? 'No supplier bills are past their due date.'
                              : 'No matching outstanding invoices.')),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: _invoiceReport.length,
                          itemBuilder: (_, i) {
                            final inv = _invoiceReport[i];
                            return Card(
                              child: ListTile(
                                title: Text(
                                  '${inv.supplierName} — ${inv.invoiceNumber}',
                                ),
                                subtitle: Text(
                                  inv.isOverdue && inv.daysOverdue > 0
                                      ? tx('Due ${inv.dueDate ?? '-'} • ${inv.daysOverdue} days overdue')
                                      : tx('Date: ${inv.invoiceDate} • Due: ${inv.dueDate ?? '-'}'),
                                ),
                                trailing: Text(
                                  tx(_fmt(inv.outstandingAmount)),
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: inv.isOverdue
                                        ? Colors.red.shade700
                                        : Colors.deepOrange.shade700,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }

  /// Suppliers you paid ahead of their bills: the advance waits to be used
  /// against their next bill.
  Widget _buildAdvancesReport() {
    final report = _advanceReport;
    final suppliers = [...?report?.suppliers]
      ..sort((a, b) => b.availableAdvance.compareTo(a.availableAdvance));
    if (report == null || suppliers.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            tx('No supplier holds an advance. Money paid ahead of a bill shows here.'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            tx('${suppliers.length} suppliers hold ${_fmt(report.totalAvailableAdvance)} in advance'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        for (final sup in suppliers)
          Card(
            child: ListTile(
              title: Text(tx(sup.supplierName)),
              subtitle: Text(
                sup.grossOutstandingPayable > 0
                    ? tx('Still owed on bills: ${_fmt(sup.grossOutstandingPayable)}')
                    : tx('No unpaid bills'),
              ),
              trailing: Text(
                _fmt(sup.availableAdvance),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.indigo.shade700,
                ),
              ),
              onTap: () => _openSupplierLedger(sup),
            ),
          ),
      ],
    );
  }
}

/// One supplier's ledger on its own page: balance, bills, payments, statement.
class SupplierLedgerScreen extends StatelessWidget {
  const SupplierLedgerScreen({
    super.key,
    required this.supplierId,
    required this.supplierName,
    this.api,
  });

  final String supplierId;
  final String supplierName;
  final SupplierLedgerApi? api;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LedgerColors.background,
      appBar: AppBar(title: Text(tx('$supplierName — Ledger'))),
      body: SupplierLedgerTab(
        supplierId: supplierId,
        supplierName: supplierName,
        api: api,
      ),
    );
  }
}
