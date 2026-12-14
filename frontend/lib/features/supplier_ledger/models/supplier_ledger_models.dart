/// Data models for the Complete Supplier Ledger Module.

class SupplierLedgerSummaryModel {
  final String supplierId;
  final String supplierName;
  final String? phone;
  final String? supplierCode;
  final double openingPayable;
  final double openingAdvance;
  final double totalPurchases;
  final double totalPayments;
  final double grossOutstandingPayable;
  final double availableAdvance;
  final double netSupplierPosition;
  final double overdueAmount;
  final int unpaidInvoiceCount;
  final int overdueInvoiceCount;

  const SupplierLedgerSummaryModel({
    required this.supplierId,
    required this.supplierName,
    this.phone,
    this.supplierCode,
    this.openingPayable = 0.0,
    this.openingAdvance = 0.0,
    this.totalPurchases = 0.0,
    this.totalPayments = 0.0,
    this.grossOutstandingPayable = 0.0,
    this.availableAdvance = 0.0,
    this.netSupplierPosition = 0.0,
    this.overdueAmount = 0.0,
    this.unpaidInvoiceCount = 0,
    this.overdueInvoiceCount = 0,
  });

  static double _num(dynamic v) {
    if (v == null) return 0.0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0.0;
  }

  factory SupplierLedgerSummaryModel.fromJson(Map<String, dynamic> json) {
    return SupplierLedgerSummaryModel(
      supplierId: (json['supplier_id'] ?? '').toString(),
      supplierName: (json['supplier_name'] ?? '').toString(),
      phone: json['phone']?.toString(),
      supplierCode: json['supplier_code']?.toString(),
      openingPayable: _num(json['opening_payable']),
      openingAdvance: _num(json['opening_advance']),
      totalPurchases: _num(json['total_purchases']),
      totalPayments: _num(json['total_payments']),
      grossOutstandingPayable: _num(json['gross_outstanding_payable']),
      availableAdvance: _num(json['available_advance']),
      netSupplierPosition: _num(json['net_supplier_position']),
      overdueAmount: _num(json['overdue_amount']),
      unpaidInvoiceCount: (json['unpaid_invoice_count'] as num?)?.toInt() ?? 0,
      overdueInvoiceCount:
          (json['overdue_invoice_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class CentralSupplierLedgerModel {
  final String storeId;
  final String filter;
  final String? search;
  final int supplierCount;
  final double totalPurchases;
  final double totalPayments;
  final double totalGrossOutstanding;
  final double totalAvailableAdvance;
  final double totalNetPayable;
  final double totalOverdue;
  final List<SupplierLedgerSummaryModel> suppliers;

  const CentralSupplierLedgerModel({
    required this.storeId,
    required this.filter,
    this.search,
    required this.supplierCount,
    required this.totalPurchases,
    required this.totalPayments,
    required this.totalGrossOutstanding,
    required this.totalAvailableAdvance,
    required this.totalNetPayable,
    required this.totalOverdue,
    required this.suppliers,
  });

  factory CentralSupplierLedgerModel.fromJson(Map<String, dynamic> json) {
    final rawList = (json['suppliers'] as List<dynamic>? ?? const []);
    return CentralSupplierLedgerModel(
      storeId: (json['store_id'] ?? '').toString(),
      filter: (json['filter'] ?? 'all').toString(),
      search: json['search']?.toString(),
      supplierCount: (json['supplier_count'] as num?)?.toInt() ?? rawList.length,
      totalPurchases: SupplierLedgerSummaryModel._num(json['total_purchases']),
      totalPayments: SupplierLedgerSummaryModel._num(json['total_payments']),
      totalGrossOutstanding:
          SupplierLedgerSummaryModel._num(json['total_gross_outstanding']),
      totalAvailableAdvance:
          SupplierLedgerSummaryModel._num(json['total_available_advance']),
      totalNetPayable:
          SupplierLedgerSummaryModel._num(json['total_net_payable']),
      totalOverdue: SupplierLedgerSummaryModel._num(json['total_overdue']),
      suppliers: rawList
          .whereType<Map<String, dynamic>>()
          .map(SupplierLedgerSummaryModel.fromJson)
          .toList(),
    );
  }
}

class SupplierPayableInvoiceModel {
  final String id;
  final String storeId;
  final String supplierId;
  final String supplierName;
  final String invoiceId;
  final String? inwardTransactionId;
  final String invoiceNumber;
  final String invoiceDate;
  final String? dueDate;
  final double payableAmount;
  final double allocatedAmount;
  final double outstandingAmount;
  final String status;
  final bool isOverdue;
  final int daysOverdue;

  const SupplierPayableInvoiceModel({
    required this.id,
    required this.storeId,
    required this.supplierId,
    required this.supplierName,
    required this.invoiceId,
    this.inwardTransactionId,
    required this.invoiceNumber,
    required this.invoiceDate,
    this.dueDate,
    required this.payableAmount,
    required this.allocatedAmount,
    required this.outstandingAmount,
    required this.status,
    this.isOverdue = false,
    this.daysOverdue = 0,
  });

  factory SupplierPayableInvoiceModel.fromJson(Map<String, dynamic> json) {
    return SupplierPayableInvoiceModel(
      id: (json['id'] ?? '').toString(),
      storeId: (json['store_id'] ?? '').toString(),
      supplierId: (json['supplier_id'] ?? '').toString(),
      supplierName: (json['supplier_name'] ?? '').toString(),
      invoiceId: (json['invoice_id'] ?? '').toString(),
      inwardTransactionId: json['inward_transaction_id']?.toString(),
      invoiceNumber: (json['invoice_number'] ?? '').toString(),
      invoiceDate: (json['invoice_date'] ?? '').toString(),
      dueDate: json['due_date']?.toString(),
      payableAmount: SupplierLedgerSummaryModel._num(json['payable_amount']),
      allocatedAmount:
          SupplierLedgerSummaryModel._num(json['allocated_amount']),
      outstandingAmount:
          SupplierLedgerSummaryModel._num(json['outstanding_amount']),
      status: (json['status'] ?? 'UNPAID').toString(),
      isOverdue: json['is_overdue'] == true,
      daysOverdue: (json['days_overdue'] as num?)?.toInt() ?? 0,
    );
  }
}

class AllocationSuggestionItemModel {
  final String payableInvoiceId;
  final String invoiceId;
  final String invoiceNumber;
  final String invoiceDate;
  final String? dueDate;
  final double payableAmount;
  final double alreadyAllocated;
  final double outstandingAmount;
  final double suggestedAllocation;
  final bool isOverdue;

  const AllocationSuggestionItemModel({
    required this.payableInvoiceId,
    required this.invoiceId,
    required this.invoiceNumber,
    required this.invoiceDate,
    this.dueDate,
    required this.payableAmount,
    required this.alreadyAllocated,
    required this.outstandingAmount,
    required this.suggestedAllocation,
    this.isOverdue = false,
  });

  factory AllocationSuggestionItemModel.fromJson(Map<String, dynamic> json) {
    return AllocationSuggestionItemModel(
      payableInvoiceId: (json['payable_invoice_id'] ?? '').toString(),
      invoiceId: (json['invoice_id'] ?? '').toString(),
      invoiceNumber: (json['invoice_number'] ?? '').toString(),
      invoiceDate: (json['invoice_date'] ?? '').toString(),
      dueDate: json['due_date']?.toString(),
      payableAmount: SupplierLedgerSummaryModel._num(json['payable_amount']),
      alreadyAllocated:
          SupplierLedgerSummaryModel._num(json['already_allocated']),
      outstandingAmount:
          SupplierLedgerSummaryModel._num(json['outstanding_amount']),
      suggestedAllocation:
          SupplierLedgerSummaryModel._num(json['suggested_allocation']),
      isOverdue: json['is_overdue'] == true,
    );
  }
}

class AllocationSuggestionResponseModel {
  final String supplierId;
  final double paymentAmount;
  final double totalSuggestedAllocation;
  final double remainingUnallocated;
  final List<AllocationSuggestionItemModel> suggestions;

  const AllocationSuggestionResponseModel({
    required this.supplierId,
    required this.paymentAmount,
    required this.totalSuggestedAllocation,
    required this.remainingUnallocated,
    required this.suggestions,
  });

  factory AllocationSuggestionResponseModel.fromJson(
    Map<String, dynamic> json,
  ) {
    final raw = (json['suggestions'] as List<dynamic>? ?? const []);
    return AllocationSuggestionResponseModel(
      supplierId: (json['supplier_id'] ?? '').toString(),
      paymentAmount: SupplierLedgerSummaryModel._num(json['payment_amount']),
      totalSuggestedAllocation:
          SupplierLedgerSummaryModel._num(json['total_suggested_allocation']),
      remainingUnallocated:
          SupplierLedgerSummaryModel._num(json['remaining_unallocated']),
      suggestions: raw
          .whereType<Map<String, dynamic>>()
          .map(AllocationSuggestionItemModel.fromJson)
          .toList(),
    );
  }
}

class PaymentAllocationModel {
  final String id;
  final String? paymentId;
  final String payableInvoiceId;
  final String? invoiceNumber;
  final double allocatedAmount;
  final String allocationDate;
  final String status;

  const PaymentAllocationModel({
    required this.id,
    this.paymentId,
    required this.payableInvoiceId,
    this.invoiceNumber,
    required this.allocatedAmount,
    required this.allocationDate,
    required this.status,
  });

  factory PaymentAllocationModel.fromJson(Map<String, dynamic> json) {
    return PaymentAllocationModel(
      id: (json['id'] ?? '').toString(),
      paymentId: json['payment_id']?.toString(),
      payableInvoiceId: (json['payable_invoice_id'] ?? '').toString(),
      invoiceNumber: json['invoice_number']?.toString(),
      allocatedAmount:
          SupplierLedgerSummaryModel._num(json['allocated_amount']),
      allocationDate: (json['allocation_date'] ?? '').toString(),
      status: (json['status'] ?? 'ACTIVE').toString(),
    );
  }
}

class SupplierPaymentModel {
  final String id;
  final String storeId;
  final String supplierId;
  final String supplierName;
  final String paymentType;
  final String paymentDate;
  final double amount;
  final double allocatedAmount;
  final double unallocatedAmount;
  final double advanceRetainedAmount;
  final String paymentMode;
  final String? referenceNumber;
  final String? notes;
  final String status;
  final String? reversalReason;
  final List<PaymentAllocationModel> allocations;

  const SupplierPaymentModel({
    required this.id,
    required this.storeId,
    required this.supplierId,
    required this.supplierName,
    required this.paymentType,
    required this.paymentDate,
    required this.amount,
    required this.allocatedAmount,
    required this.unallocatedAmount,
    required this.advanceRetainedAmount,
    required this.paymentMode,
    this.referenceNumber,
    this.notes,
    required this.status,
    this.reversalReason,
    this.allocations = const [],
  });

  factory SupplierPaymentModel.fromJson(Map<String, dynamic> json) {
    final rawAllocs = (json['allocations'] as List<dynamic>? ?? const []);
    return SupplierPaymentModel(
      id: (json['id'] ?? '').toString(),
      storeId: (json['store_id'] ?? '').toString(),
      supplierId: (json['supplier_id'] ?? '').toString(),
      supplierName: (json['supplier_name'] ?? '').toString(),
      paymentType: (json['payment_type'] ?? 'INVOICE_PAYMENT').toString(),
      paymentDate: (json['payment_date'] ?? '').toString(),
      amount: SupplierLedgerSummaryModel._num(json['amount']),
      allocatedAmount:
          SupplierLedgerSummaryModel._num(json['allocated_amount']),
      unallocatedAmount:
          SupplierLedgerSummaryModel._num(json['unallocated_amount']),
      advanceRetainedAmount:
          SupplierLedgerSummaryModel._num(json['advance_retained_amount']),
      paymentMode: (json['payment_mode'] ?? 'BANK_TRANSFER').toString(),
      referenceNumber: json['reference_number']?.toString(),
      notes: json['notes']?.toString(),
      status: (json['status'] ?? 'POSTED').toString(),
      reversalReason: json['reversal_reason']?.toString(),
      allocations: rawAllocs
          .whereType<Map<String, dynamic>>()
          .map(PaymentAllocationModel.fromJson)
          .toList(),
    );
  }
}

class OpeningBalanceModel {
  final String id;
  final String balanceType;
  final double amount;
  final double remainingAmount;
  final String effectiveDate;
  final String? referenceNumber;
  final String? description;
  final String status;
  final String? reversalReason;

  const OpeningBalanceModel({
    required this.id,
    required this.balanceType,
    required this.amount,
    required this.remainingAmount,
    required this.effectiveDate,
    this.referenceNumber,
    this.description,
    required this.status,
    this.reversalReason,
  });

  factory OpeningBalanceModel.fromJson(Map<String, dynamic> json) {
    return OpeningBalanceModel(
      id: (json['id'] ?? '').toString(),
      balanceType: (json['balance_type'] ?? 'OPENING_PAYABLE').toString(),
      amount: SupplierLedgerSummaryModel._num(json['amount']),
      remainingAmount:
          SupplierLedgerSummaryModel._num(json['remaining_amount']),
      effectiveDate: (json['effective_date'] ?? '').toString(),
      referenceNumber: json['reference_number']?.toString(),
      description: json['description']?.toString(),
      status: (json['status'] ?? 'ACTIVE').toString(),
      reversalReason: json['reversal_reason']?.toString(),
    );
  }
}

class LedgerEntryModel {
  final String id;
  final int seqNo;
  final String transactionType;
  final String entryDate;
  final String? referenceNumber;
  final double debitAmount;
  final double creditAmount;
  final double runningBalance;
  final String description;
  final String? sourceType;
  final String? sourceId;
  final String createdBy;

  const LedgerEntryModel({
    required this.id,
    required this.seqNo,
    required this.transactionType,
    required this.entryDate,
    this.referenceNumber,
    required this.debitAmount,
    required this.creditAmount,
    required this.runningBalance,
    required this.description,
    this.sourceType,
    this.sourceId,
    required this.createdBy,
  });

  factory LedgerEntryModel.fromJson(Map<String, dynamic> json) {
    return LedgerEntryModel(
      id: (json['id'] ?? '').toString(),
      seqNo: (json['seq_no'] as num?)?.toInt() ?? 0,
      transactionType: (json['transaction_type'] ?? '').toString(),
      entryDate: (json['entry_date'] ?? '').toString(),
      referenceNumber: json['reference_number']?.toString(),
      debitAmount: SupplierLedgerSummaryModel._num(json['debit_amount']),
      creditAmount: SupplierLedgerSummaryModel._num(json['credit_amount']),
      runningBalance: SupplierLedgerSummaryModel._num(json['running_balance']),
      description: (json['description'] ?? '').toString(),
      sourceType: json['source_type']?.toString(),
      sourceId: json['source_id']?.toString(),
      createdBy: (json['created_by'] ?? '').toString(),
    );
  }
}

class SupplierStatementModel {
  final String storeId;
  final String supplierId;
  final String supplierName;
  final String? phone;
  final String? fromDate;
  final String? toDate;
  final double openingBalance;
  final double closingBalance;
  final SupplierLedgerSummaryModel summary;
  final List<LedgerEntryModel> entries;
  final List<SupplierPayableInvoiceModel> outstandingInvoices;
  final List<SupplierPaymentModel> payments;
  final List<OpeningBalanceModel> openingBalances;

  const SupplierStatementModel({
    required this.storeId,
    required this.supplierId,
    required this.supplierName,
    this.phone,
    this.fromDate,
    this.toDate,
    required this.openingBalance,
    required this.closingBalance,
    required this.summary,
    required this.entries,
    required this.outstandingInvoices,
    required this.payments,
    required this.openingBalances,
  });

  factory SupplierStatementModel.fromJson(Map<String, dynamic> json) {
    return SupplierStatementModel(
      storeId: (json['store_id'] ?? '').toString(),
      supplierId: (json['supplier_id'] ?? '').toString(),
      supplierName: (json['supplier_name'] ?? '').toString(),
      phone: json['phone']?.toString(),
      fromDate: json['from_date']?.toString(),
      toDate: json['to_date']?.toString(),
      openingBalance: SupplierLedgerSummaryModel._num(json['opening_balance']),
      closingBalance: SupplierLedgerSummaryModel._num(json['closing_balance']),
      summary: SupplierLedgerSummaryModel.fromJson(
        (json['summary'] as Map<String, dynamic>? ?? const {}),
      ),
      entries: (json['entries'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(LedgerEntryModel.fromJson)
          .toList(),
      outstandingInvoices:
          (json['outstanding_invoices'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(SupplierPayableInvoiceModel.fromJson)
              .toList(),
      payments: (json['payments'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SupplierPaymentModel.fromJson)
          .toList(),
      openingBalances: (json['opening_balances'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(OpeningBalanceModel.fromJson)
          .toList(),
    );
  }
}
