/// Medicine data model matching PART 10.3 and PART 8.2 catalogue contract.
class Medicine {
  final String productId; // e.g. "MED-000101"
  final String name;
  final String genericName;
  final String strength;
  final String form; // e.g. "Tablet", "Capsule", "Syrup", "Injection", "Tube", "Other"
  final String category; // e.g. "Medicine", "Derma and skin care", etc.
  final String manufacturer;
  final String packUnit; // e.g. "strip", "bottle", "box"
  final String saleUnit; // e.g. "tablet", "capsule", "ml", "piece"
  final int unitsPerPack; // integer >= 1
  final int currentStock; // in smallest sale units
  final int lowStockThreshold;
  final bool isActive;
  final List<MedicineBatchSummary> batches;

  const Medicine({
    required this.productId,
    required this.name,
    required this.genericName,
    required this.strength,
    required this.form,
    required this.category,
    required this.manufacturer,
    required this.packUnit,
    required this.saleUnit,
    this.unitsPerPack = 10,
    this.currentStock = 0,
    this.lowStockThreshold = 20,
    this.isActive = true,
    this.batches = const [],
  });

  bool get isLowStock => currentStock <= lowStockThreshold;

  int get totalBatches => batches.length;

  bool get hasExpiringBatches => batches.any((b) => b.isNearExpiry);

  bool get hasExpiredBatches => batches.any((b) => b.isExpired);

  String get id => productId;
  String get genericComposition => genericName;
  String get conversionSummary =>
      '1 $packUnit = $unitsPerPack $saleUnit${unitsPerPack > 1 ? 's' : ''}';

  /// Calculate how many full packs and remaining loose units current stock represents.
  String get stockInPacksSummary {
    if (unitsPerPack <= 1) return '$currentStock $saleUnit';
    final packs = currentStock ~/ unitsPerPack;
    final loose = currentStock % unitsPerPack;
    if (loose == 0) return '$packs $packUnit${packs != 1 ? 's' : ''}';
    return '$packs $packUnit${packs != 1 ? 's' : ''} + $loose $saleUnit';
  }

  Medicine copyWith({
    String? productId,
    String? name,
    String? genericName,
    String? strength,
    String? form,
    String? category,
    String? manufacturer,
    String? packUnit,
    String? saleUnit,
    int? unitsPerPack,
    int? currentStock,
    int? lowStockThreshold,
    bool? isActive,
    List<MedicineBatchSummary>? batches,
  }) {
    return Medicine(
      productId: productId ?? this.productId,
      name: name ?? this.name,
      genericName: genericName ?? this.genericName,
      strength: strength ?? this.strength,
      form: form ?? this.form,
      category: category ?? this.category,
      manufacturer: manufacturer ?? this.manufacturer,
      packUnit: packUnit ?? this.packUnit,
      saleUnit: saleUnit ?? this.saleUnit,
      unitsPerPack: unitsPerPack ?? this.unitsPerPack,
      currentStock: currentStock ?? this.currentStock,
      lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
      isActive: isActive ?? this.isActive,
      batches: batches ?? this.batches,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': productId,
      'productId': productId,
      'brand_name': name,
      'generic_name': genericName,
      'strength': strength,
      'form': form,
      'category': category,
      'manufacturer': manufacturer,
      'pack_unit': packUnit,
      'base_unit': saleUnit,
      'sale_unit': saleUnit,
      'units_per_pack': unitsPerPack,
      'current_stock': currentStock,
      'low_stock_threshold': lowStockThreshold,
      'is_active': isActive,
      'unit_conversions': [
        {'pack_unit': packUnit, 'factor': unitsPerPack}
      ],
    };
  }

  factory Medicine.fromJson(Map<String, dynamic> json) {
    int factor = 1;
    String pack = (json['pack_unit'] ?? json['packUnit'] ?? 'strip').toString();
    if (json['unit_conversions'] is List && (json['unit_conversions'] as List).isNotEmpty) {
      final first = (json['unit_conversions'] as List).first;
      if (first is Map) {
        factor = (first['factor'] as num?)?.toInt() ?? 1;
        pack = (first['pack_unit'] ?? pack).toString();
      }
    } else if (json['units_per_pack'] != null || json['unitsPerPack'] != null) {
      factor = (json['units_per_pack'] ?? json['unitsPerPack'] as num?)?.toInt() ?? 10;
    }

    String strengthStr = '';
    if (json['strength'] != null) {
      strengthStr = json['strength'].toString();
    } else if (json['strength_value'] != null) {
      strengthStr = '${json['strength_value']} ${json['strength_unit'] ?? 'mg'}';
    }

    return Medicine(
      productId: (json['id'] ?? json['productId'] ?? json['_id'] ?? '').toString(),
      name: (json['brand_name'] ?? json['name'] ?? '').toString(),
      genericName: (json['generic_name'] ?? json['genericName'] ?? '').toString(),
      strength: strengthStr,
      form: (json['form'] ?? 'Tablet').toString(),
      category: (json['category'] ?? 'Medicine').toString(),
      manufacturer: (json['manufacturer'] ?? '').toString(),
      packUnit: pack,
      saleUnit: (json['base_unit'] ?? json['sale_unit'] ?? json['saleUnit'] ?? 'tablet').toString(),
      unitsPerPack: factor > 0 ? factor : 1,
      currentStock: (json['current_stock'] ?? json['currentStock'] as num?)?.toInt() ?? 0,
      lowStockThreshold: (json['low_stock_threshold'] ?? json['lowStockThreshold'] as num?)?.toInt() ?? 20,
      isActive: json['status'] == null ? (json['is_active'] ?? json['isActive'] ?? true) : json['status'] == 'active',
      batches: [],
    );
  }
}

/// Batch summary for quick expiry/stock inspection
class MedicineBatchSummary {
  final String batchNumber;
  final DateTime expiryDate;
  final int quantity;
  final String? supplierName;

  const MedicineBatchSummary({
    required this.batchNumber,
    required this.expiryDate,
    required this.quantity,
    this.supplierName,
  });

  bool get isExpired => DateTime.now().isAfter(expiryDate);
  int get daysUntilExpiry => expiryDate.difference(DateTime.now()).inDays;
  bool get isNearExpiry => !isExpired && daysUntilExpiry <= 90;
}

/// Official Categories matching MongoDB & backend products validator
abstract class MedicineCategories {
  static const String medicine = 'Medicine';
  static const String derma = 'Derma and skin care';
  static const String clinic = 'Clinic item';
  static const String personalCare = 'Personal care';
  static const String sanitary = 'Sanitary';
  static const String food = 'Food';

  static const List<String> all = [
    medicine,
    derma,
    clinic,
    personalCare,
    sanitary,
    food,
  ];
}

/// Official Forms matching backend products validator
abstract class MedicineForms {
  static const String tablet = 'Tablet';
  static const String strip = 'Strip';
  static const String bottle = 'Bottle';
  static const String injection = 'Injection';
  static const String tube = 'Tube';
  static const String other = 'Other';

  static const List<String> all = [
    tablet,
    strip,
    bottle,
    injection,
    tube,
    other,
  ];
}

