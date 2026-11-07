/// Goods receipt domain model for Module 4.
class ReceiptLineItem {
  final String productId;
  final String productName;
  final int receivedNow;
  final int damagedOrShort;
  final String batchNumber;
  final String expiryDate;
  final String unit;
  final String? damageReason;
  final String? batchId;

  const ReceiptLineItem({
    required this.productId,
    required this.productName,
    required this.receivedNow,
    this.damagedOrShort = 0,
    required this.batchNumber,
    required this.expiryDate,
    this.unit = 'strip',
    this.damageReason,
    this.batchId,
  });

  int get acceptedQuantity => (receivedNow - damagedOrShort).clamp(0, receivedNow);

  factory ReceiptLineItem.fromJson(Map<String, dynamic> json) {
    return ReceiptLineItem(
      productId: json['product_id'] as String? ?? '',
      productName: json['product_name'] as String? ?? '',
      receivedNow: (json['received_now'] as num?)?.toInt() ?? 0,
      damagedOrShort: (json['damaged_or_short'] as num?)?.toInt() ?? 0,
      batchNumber: json['batch_number'] as String? ?? '',
      expiryDate: json['expiry_date'] as String? ?? '',
      unit: json['unit'] as String? ?? 'strip',
      damageReason: json['damage_reason'] as String?,
      batchId: json['batch_id'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'product_id': productId,
      'product_name': productName,
      'received_now': receivedNow,
      'damaged_or_short': damagedOrShort,
      'batch_number': batchNumber,
      'expiry_date': expiryDate,
      'unit': unit,
      'damage_reason': damageReason,
      'batch_id': batchId,
    };
  }
}

class GoodsReceipt {
  final String id;
  final String storeId;
  final String receiptNumber;
  final String poId;
  final String poNumber;
  final String? invoiceNumber;
  final String? invoiceDate;
  final String verifiedBy;
  final List<ReceiptLineItem> itemsReceived;
  final List<Map<String, dynamic>> stockMovements;
  final String poStatusAfterReceipt;
  final String? notes;
  final DateTime? createdAt;

  const GoodsReceipt({
    required this.id,
    this.storeId = 'main_store',
    required this.receiptNumber,
    required this.poId,
    required this.poNumber,
    this.invoiceNumber,
    this.invoiceDate,
    required this.verifiedBy,
    required this.itemsReceived,
    this.stockMovements = const [],
    required this.poStatusAfterReceipt,
    this.notes,
    this.createdAt,
  });

  factory GoodsReceipt.fromJson(Map<String, dynamic> json) {
    return GoodsReceipt(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      storeId: json['store_id'] as String? ?? 'main_store',
      receiptNumber: json['receipt_number'] as String? ?? '',
      poId: json['po_id'] as String? ?? '',
      poNumber: json['po_number'] as String? ?? '',
      invoiceNumber: json['invoice_number'] as String?,
      invoiceDate: json['invoice_date'] as String?,
      verifiedBy: json['verified_by'] as String? ?? '',
      itemsReceived: (json['items_received'] as List<dynamic>?)
              ?.map((e) => ReceiptLineItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      stockMovements: (json['stock_movements'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          [],
      poStatusAfterReceipt: json['po_status_after_receipt'] as String? ?? 'Partially Received',
      notes: json['notes'] as String?,
      createdAt: json['created_date'] != null
          ? DateTime.tryParse(json['created_date'].toString())
          : (json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'store_id': storeId,
      'receipt_number': receiptNumber,
      'po_id': poId,
      'po_number': poNumber,
      'invoice_number': invoiceNumber,
      'invoice_date': invoiceDate,
      'verified_by': verifiedBy,
      'items_received': itemsReceived.map((e) => e.toJson()).toList(),
      'stock_movements': stockMovements,
      'po_status_after_receipt': poStatusAfterReceipt,
      'notes': notes,
      'created_at': createdAt?.toIso8601String(),
    };
  }
}

