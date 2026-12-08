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

  /// False for a medicine that has never had stock (no batches yet). It shows
  /// as "Not stocked yet" and is not counted as low stock, like on Home.
  final bool isStocked;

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
    this.isStocked = true,
  });

  /// Same rule as Home and the Low stock page: unexpired stock at or below
  /// the reorder level.
  bool get isLowStock => isStocked && currentStock <= lowStockThreshold;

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
      isStocked: isStocked,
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
      final value = json['strength_value'];
      final shown = value is num && value == value.roundToDouble() ? value.toInt().toString() : value.toString();
      strengthStr = '$shown ${json['strength_unit'] ?? 'mg'}'.trim();
    }

    return Medicine(
      productId: (json['id'] ?? json['productId'] ?? json['_id'] ?? '').toString(),
      name: (json['brand_name'] ?? json['name'] ?? '').toString(),
      genericName: (json['generic_name'] ?? json['genericName'] ?? '').toString(),
      strength: strengthStr,
      form: MedicineForms.normalize(json['form']?.toString(),
          unit: (json['base_unit'] ?? json['sale_unit'] ?? json['saleUnit'])?.toString()),
      category: (json['category'] ?? 'Medicine').toString(),
      manufacturer: (json['manufacturer'] ?? '').toString(),
      packUnit: pack,
      saleUnit: (json['base_unit'] ?? json['sale_unit'] ?? json['saleUnit'] ?? 'tablet').toString(),
      unitsPerPack: factor > 0 ? factor : 1,
      currentStock: (json['current_stock'] ?? json['currentStock'] as num?)?.toInt() ?? 0,
      lowStockThreshold: (json['low_stock_threshold'] ?? json['lowStockThreshold'] as num?)?.toInt() ?? 20,
      isActive: json['status'] == null ? (json['is_active'] ?? json['isActive'] ?? true) : json['status'] == 'active',
      batches: [
        for (final b in (json['batches'] as List<dynamic>? ?? const []))
          if (b is Map && DateTime.tryParse('${b['expiry_date']}') != null)
            MedicineBatchSummary(
              batchNumber: '${b['batch_number'] ?? ''}',
              expiryDate: DateTime.parse('${b['expiry_date']}'),
              quantity: (b['quantity'] as num?)?.toInt() ?? 0,
            ),
      ],
      isStocked: json['stocked'] != false,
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

/// Dosage forms. Each one has the unit stock is counted in and the usual
/// pack, so a syrup is counted in bottles and a gel in tubes, not tablets.
class DosageUnits {
  final String saleUnit;
  final String packUnit;
  final int unitsPerPack;
  const DosageUnits(this.saleUnit, this.packUnit, this.unitsPerPack);
}

abstract class MedicineForms {
  static const String tablet = 'Tablet';
  static const String capsule = 'Capsule';
  static const String syrup = 'Syrup';
  static const String drops = 'Drops';
  static const String injection = 'Injection';
  static const String creamGel = 'Cream / Gel';
  static const String powder = 'Powder';
  static const String inhaler = 'Inhaler';
  static const String other = 'Other';

  static const List<String> all = [
    tablet,
    capsule,
    syrup,
    drops,
    injection,
    creamGel,
    powder,
    inhaler,
    other,
  ];

  static const Map<String, String> _codes = {
    tablet: 'tablet',
    capsule: 'capsule',
    syrup: 'syrup',
    drops: 'drops',
    injection: 'injection',
    creamGel: 'cream_gel',
    powder: 'powder',
    inhaler: 'inhaler',
    other: 'other',
  };

  static const Map<String, DosageUnits> _units = {
    tablet: DosageUnits('tablet', 'strip', 10),
    capsule: DosageUnits('capsule', 'strip', 10),
    syrup: DosageUnits('bottle', 'bottle', 1),
    drops: DosageUnits('bottle', 'bottle', 1),
    injection: DosageUnits('vial', 'vial', 1),
    creamGel: DosageUnits('tube', 'tube', 1),
    powder: DosageUnits('sachet', 'sachet', 1),
    inhaler: DosageUnits('piece', 'piece', 1),
    other: DosageUnits('piece', 'piece', 1),
  };

  /// Units stock can be counted in (same list as the stock module).
  static const List<String> saleUnits = [
    'tablet', 'capsule', 'bottle', 'vial', 'ampoule', 'tube', 'sachet', 'piece', 'ml', 'gm',
  ];

  /// The code sent to the server, e.g. "cream_gel".
  static String code(String form) => _codes[normalize(form)] ?? 'other';

  static DosageUnits unitsFor(String form) => _units[normalize(form)] ?? _units[other]!;

  /// Reads a form from the server or older records ("strip", "bottle",
  /// "tube" were packs, not forms). When the form says nothing useful the
  /// stock unit decides, so a medicine counted in bottles is a syrup.
  static String normalize(String? raw, {String? unit}) {
    final r = (raw ?? '').trim().toLowerCase();
    for (final e in _codes.entries) {
      if (r == e.value || r == e.key.toLowerCase()) {
        if (e.key == tablet && unit != null) return fromUnit(unit) ?? tablet;
        return e.key;
      }
    }
    switch (r) {
      case 'strip':
        return tablet;
      case 'bottle':
      case 'liquid':
      case 'suspension':
        return syrup;
      case 'tube':
      case 'cream':
      case 'gel':
      case 'ointment':
        return creamGel;
    }
    return (unit != null ? fromUnit(unit) : null) ?? (r.isEmpty ? tablet : other);
  }

  /// Form implied by a stock unit, or null for tablets / unknown.
  static String? fromUnit(String unit) {
    switch (unit.trim().toLowerCase()) {
      case 'capsule':
        return capsule;
      case 'bottle':
      case 'ml':
        return syrup;
      case 'vial':
      case 'ampoule':
        return injection;
      case 'tube':
      case 'gm':
        return creamGel;
      case 'sachet':
        return powder;
    }
    return null;
  }
}

