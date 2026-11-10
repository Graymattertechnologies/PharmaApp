/// Purchase order domain model for Module 4.
enum POStatus {
  draft,
  sent,
  partiallyReceived,
  received,
  cancelled;

  String get label {
    switch (this) {
      case POStatus.draft:
        return 'Draft';
      case POStatus.sent:
        return 'Sent';
      case POStatus.partiallyReceived:
        return 'Partially Received';
      case POStatus.received:
        return 'Received';
      case POStatus.cancelled:
        return 'Cancelled';
    }
  }

  static POStatus fromString(String? val) {
    if (val == null) return POStatus.draft;
    final lower = val.toLowerCase().replaceAll(' ', '').replaceAll('_', '');
    if (lower == 'draft') return POStatus.draft;
    if (lower == 'sent') return POStatus.sent;
    if (lower == 'partiallyreceived') return POStatus.partiallyReceived;
    if (lower == 'received') return POStatus.received;
    if (lower == 'cancelled') return POStatus.cancelled;
    return POStatus.draft;
  }
}

class POLineItem {
  final String productId;
  final String productName;
  final int orderedQuantity;
  final int receivedQuantity;
  final String unit;
  final int unitRatePaise;
  final int lineTotalPaise;
  final String? batchId;

  const POLineItem({
    required this.productId,
    required this.productName,
    required this.orderedQuantity,
    this.receivedQuantity = 0,
    this.unit = 'strip',
    required this.unitRatePaise,
    int? lineTotalPaise,
    this.batchId,
  }) : lineTotalPaise = lineTotalPaise ?? (orderedQuantity * unitRatePaise);

  double get unitRateRupees => unitRatePaise / 100.0;
  double get lineTotalRupees => lineTotalPaise / 100.0;

  int get remainingQuantity => (orderedQuantity - receivedQuantity).clamp(0, orderedQuantity);
  bool get isFulfilled => receivedQuantity >= orderedQuantity;

  factory POLineItem.fromJson(Map<String, dynamic> json) {
    final ordered = (json['ordered_quantity'] as num?)?.toInt() ?? 0;
    final rate = (json['unit_rate_paise'] as num?)?.toInt() ??
        ((json['expected_unit_rate'] as num?) != null ? ((json['expected_unit_rate'] as num) * 100).toInt() : 0);
    final total = (json['line_total_paise'] as num?)?.toInt() ?? (ordered * rate);

    return POLineItem(
      productId: json['product_id'] as String? ?? '',
      productName: json['product_name'] as String? ?? '',
      orderedQuantity: ordered,
      receivedQuantity: (json['received_quantity'] as num?)?.toInt() ?? 0,
      unit: json['unit'] as String? ?? json['unit_of_purchase'] as String? ?? 'strip',
      unitRatePaise: rate,
      lineTotalPaise: total,
      batchId: json['batch_id'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'product_id': productId,
      'product_name': productName,
      'ordered_quantity': orderedQuantity,
      'received_quantity': receivedQuantity,
      'unit': unit,
      'unit_rate_paise': unitRatePaise,
      'line_total_paise': lineTotalPaise,
      'batch_id': batchId,
    };
  }

  POLineItem copyWith({
    String? productId,
    String? productName,
    int? orderedQuantity,
    int? receivedQuantity,
    String? unit,
    int? unitRatePaise,
    int? lineTotalPaise,
    String? batchId,
  }) {
    return POLineItem(
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      orderedQuantity: orderedQuantity ?? this.orderedQuantity,
      receivedQuantity: receivedQuantity ?? this.receivedQuantity,
      unit: unit ?? this.unit,
      unitRatePaise: unitRatePaise ?? this.unitRatePaise,
      lineTotalPaise: lineTotalPaise ?? this.lineTotalPaise,
      batchId: batchId ?? this.batchId,
    );
  }
}

class PurchaseOrder {
  final String id;
  final String storeId;
  final String poNumber;
  final String supplierId;
  final String supplierName;
  final POStatus status;
  final List<POLineItem> items;
  final int totalOrderedUnits;
  final int totalReceivedUnits;
  final int estimatedTotalPaise;
  final String? notes;
  final DateTime? sentAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final bool isDeleted;

  const PurchaseOrder({
    required this.id,
    this.storeId = 'main_store',
    required this.poNumber,
    required this.supplierId,
    required this.supplierName,
    required this.status,
    required this.items,
    required this.totalOrderedUnits,
    this.totalReceivedUnits = 0,
    required this.estimatedTotalPaise,
    this.notes,
    this.sentAt,
    this.createdAt,
    this.updatedAt,
    this.isDeleted = false,
  });

  double get estimatedTotalRupees => estimatedTotalPaise / 100.0;
  double get progressPercentage =>
      totalOrderedUnits > 0 ? (totalReceivedUnits / totalOrderedUnits).clamp(0.0, 1.0) : 0.0;

  bool get isDraft => status == POStatus.draft;
  bool get isSent => status == POStatus.sent;
  bool get isPartiallyReceived => status == POStatus.partiallyReceived;
  bool get isReceived => status == POStatus.received;
  bool get isCancelled => status == POStatus.cancelled;
  bool get isFulfilled => totalReceivedUnits >= totalOrderedUnits && totalOrderedUnits > 0;
  bool get canEdit => isDraft;
  bool get canReceive => isSent || isPartiallyReceived;
  bool get canCancel => (isDraft || isSent) && totalReceivedUnits == 0;

  factory PurchaseOrder.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List<dynamic>?)
            ?.map((e) => POLineItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final totalOrdered = (json['total_ordered_units'] as num?)?.toInt() ??
        rawItems.fold<int>(0, (sum, it) => sum + it.orderedQuantity);
    final totalRecv = (json['total_received_units'] as num?)?.toInt() ??
        rawItems.fold<int>(0, (sum, it) => sum + it.receivedQuantity);
    final estimatedPaise = (json['estimated_total_paise'] as num?)?.toInt() ??
        rawItems.fold<int>(0, (sum, it) => sum + it.lineTotalPaise);

    return PurchaseOrder(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      storeId: json['store_id'] as String? ?? 'main_store',
      poNumber: json['po_number'] as String? ?? json['id'] as String? ?? '',
      supplierId: json['supplier_id'] as String? ?? '',
      supplierName: json['supplier_name'] as String? ?? '',
      status: POStatus.fromString(json['status'] as String?),
      items: rawItems,
      totalOrderedUnits: totalOrdered,
      totalReceivedUnits: totalRecv,
      estimatedTotalPaise: estimatedPaise,
      notes: json['notes'] as String?,
      sentAt: json['sent_at'] != null ? DateTime.tryParse(json['sent_at'].toString()) : null,
      createdAt: json['created_date'] != null
          ? DateTime.tryParse(json['created_date'].toString())
          : (json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null),
      updatedAt: json['modified_date'] != null
          ? DateTime.tryParse(json['modified_date'].toString())
          : (json['updated_at'] != null ? DateTime.tryParse(json['updated_at'].toString()) : null),
      isDeleted: json['is_deleted'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'store_id': storeId,
      'po_number': poNumber,
      'supplier_id': supplierId,
      'supplier_name': supplierName,
      'status': status.label,
      'items': items.map((e) => e.toJson()).toList(),
      'total_ordered_units': totalOrderedUnits,
      'total_received_units': totalReceivedUnits,
      'estimated_total_paise': estimatedTotalPaise,
      'notes': notes,
      'sent_at': sentAt?.toIso8601String(),
      'created_date': createdAt?.toIso8601String(),
      'modified_date': updatedAt?.toIso8601String(),
      'is_deleted': isDeleted,
    };
  }

  PurchaseOrder copyWith({
    String? id,
    String? storeId,
    String? poNumber,
    String? supplierId,
    String? supplierName,
    POStatus? status,
    List<POLineItem>? items,
    int? totalOrderedUnits,
    int? totalReceivedUnits,
    int? estimatedTotalPaise,
    String? notes,
    DateTime? sentAt,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
  }) {
    return PurchaseOrder(
      id: id ?? this.id,
      storeId: storeId ?? this.storeId,
      poNumber: poNumber ?? this.poNumber,
      supplierId: supplierId ?? this.supplierId,
      supplierName: supplierName ?? this.supplierName,
      status: status ?? this.status,
      items: items ?? this.items,
      totalOrderedUnits: totalOrderedUnits ?? this.totalOrderedUnits,
      totalReceivedUnits: totalReceivedUnits ?? this.totalReceivedUnits,
      estimatedTotalPaise: estimatedTotalPaise ?? this.estimatedTotalPaise,
      notes: notes ?? this.notes,
      sentAt: sentAt ?? this.sentAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }
}

