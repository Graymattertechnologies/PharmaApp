import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../core/app_config.dart';
import '../models/medicine_model.dart';

/// Service managing Medicine Catalogue, Search indexing, and Unit Conversions (Module 2 / Member 2).
class CatalogueService extends ChangeNotifier {
  static final CatalogueService _instance = CatalogueService._internal();
  factory CatalogueService() => _instance;

  CatalogueService._internal() {
    _seedDefaultData();
  }

  final List<Medicine> _medicines = [];
  bool _isLoading = false;
  String? _lastError;

  List<Medicine> get medicines => List.unmodifiable(_medicines);
  bool get isLoading => _isLoading;
  String? get lastError => _lastError;

  int get totalMedicines => _medicines.length;
  int get activeMedicinesCount => _medicines.where((m) => m.isActive).length;
  int get lowStockCount => _medicines.where((m) => m.isActive && m.isLowStock).length;

  // ===========================================================================
  // UNIT CONVERSION ENGINE (Pure Functions matching Golden Contract)
  // ===========================================================================

  /// Convert pack count into base units: Base Units = Packs * factor
  static int packsToUnits(int packs, int factor) {
    if (factor < 1) throw ArgumentError('Conversion factor must be >= 1.');
    return packs * factor;
  }

  /// Convert base units into full packs and remaining loose units.
  static ({int packs, int looseUnits}) unitsToPacks(int units, int factor) {
    if (factor < 1) throw ArgumentError('Conversion factor must be >= 1.');
    return (packs: units ~/ factor, looseUnits: units % factor);
  }

  /// Calculate unit price for loose items: loose_price = pack_price / factor
  static double looseUnitPrice(double packPrice, int factor) {
    if (factor < 1) throw ArgumentError('Conversion factor must be >= 1.');
    return double.parse((packPrice / factor).toStringAsFixed(2));
  }

  // ===========================================================================
  // SEARCH & FILTERING
  // ===========================================================================

  List<Medicine> search({
    String query = '',
    String status = 'active', // 'active', 'inactive', 'all', 'low_stock'
    String category = 'All',
    String form = 'All',
  }) {
    final cleanQuery = query.trim().toLowerCase();

    return _medicines.where((med) {
      // Status filter
      if (status == 'active' && !med.isActive) return false;
      if (status == 'inactive' && med.isActive) return false;
      if (status == 'low_stock' && (!med.isActive || !med.isLowStock)) return false;

      // Category filter
      if (category != 'All' && !med.category.toLowerCase().contains(category.toLowerCase())) {
        return false;
      }

      // Form filter
      if (form != 'All' && !med.form.toLowerCase().contains(form.toLowerCase())) {
        return false;
      }

      // Text Search across ID, name, generic name, category, manufacturer
      if (cleanQuery.isNotEmpty) {
        final matchesId = med.productId.toLowerCase().contains(cleanQuery);
        final matchesName = med.name.toLowerCase().contains(cleanQuery);
        final matchesGeneric = med.genericName.toLowerCase().contains(cleanQuery);
        final matchesCategory = med.category.toLowerCase().contains(cleanQuery);
        final matchesMaker = med.manufacturer.toLowerCase().contains(cleanQuery);
        final matchesStrength = med.strength.toLowerCase().contains(cleanQuery);

        if (!matchesId && !matchesName && !matchesGeneric && !matchesCategory && !matchesMaker && !matchesStrength) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  Medicine? getByProductId(String productId) {
    final clean = productId.trim().toUpperCase();
    try {
      return _medicines.firstWhere((m) => m.productId.toUpperCase() == clean);
    } catch (_) {
      return null;
    }
  }

  // ===========================================================================
  // DUPLICATE DETECTION RULE (Exact (name, strength, form) on active items)
  // ===========================================================================

  bool hasDuplicateActive({
    required String name,
    required String strength,
    required String form,
    String? excludeProductId,
  }) {
    final cleanName = name.trim().toLowerCase();
    final cleanStrength = strength.trim().toLowerCase();
    final cleanForm = form.trim().toLowerCase();

    return _medicines.any((m) {
      if (!m.isActive) return false;
      if (excludeProductId != null && m.productId.toUpperCase() == excludeProductId.toUpperCase()) {
        return false;
      }
      return m.name.trim().toLowerCase() == cleanName &&
          m.strength.trim().toLowerCase() == cleanStrength &&
          m.form.trim().toLowerCase() == cleanForm;
    });
  }

  // ===========================================================================
  // CRUD MUTATIONS (Local + Backend API Sync)
  // ===========================================================================

  Future<Medicine> addMedicine({
    required String name,
    required String genericName,
    required String strength,
    required String form,
    required String category,
    required String manufacturer,
    required String packUnit,
    required String saleUnit,
    required int unitsPerPack,
    int initialStock = 0,
    int lowStockThreshold = 20,
  }) async {
    if (name.trim().isEmpty) {
      throw Exception('Medicine brand name cannot be empty.');
    }
    if (unitsPerPack < 1) {
      throw Exception('Pack-to-unit conversion factor must be at least 1.');
    }
    if (hasDuplicateActive(name: name, strength: strength, form: form)) {
      throw Exception(
        'An active medicine with name "$name", strength "$strength", and form "$form" already exists.',
      );
    }

    // Stable Product ID Generation
    final nextNum = _medicines.length + 101;
    final productId = 'MED-${nextNum.toString().padLeft(6, '0')}';

    final newMed = Medicine(
      productId: productId,
      name: name.trim(),
      genericName: genericName.trim(),
      strength: strength.trim(),
      form: form.trim(),
      category: category.trim(),
      manufacturer: manufacturer.trim(),
      packUnit: packUnit.trim(),
      saleUnit: saleUnit.trim(),
      unitsPerPack: unitsPerPack,
      currentStock: initialStock,
      lowStockThreshold: lowStockThreshold,
      isActive: true,
    );

    // Optimistic local add
    _medicines.insert(0, newMed);
    notifyListeners();

    // Try posting to backend API
    try {
      final payload = {
        'catalogue_scope': 'shared',
        'brand_name': newMed.name,
        'generic_name': newMed.genericName.isNotEmpty ? newMed.genericName : null,
        'manufacturer': newMed.manufacturer.isNotEmpty ? newMed.manufacturer : null,
        'strength_value': _extractNumericStrength(newMed.strength),
        'strength_unit': _extractStrengthUnit(newMed.strength),
        'form': newMed.form.toLowerCase(),
        'category': _mapCategoryToBackend(newMed.category),
        'base_unit': newMed.saleUnit.toLowerCase(),
        'unit_conversions': [
          {'pack_unit': newMed.packUnit.toLowerCase(), 'factor': newMed.unitsPerPack}
        ],
      };

      final uri = Uri.parse('${AppConfig.baseUrl}/products');
      await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Local addition remains valid in offline/mock mode
    }

    return newMed;
  }

  Future<Medicine> updateMedicine(Medicine updated) async {
    final index = _medicines.indexWhere((m) => m.productId == updated.productId);
    if (index == -1) {
      throw Exception('Medicine not found: ${updated.productId}');
    }

    if (hasDuplicateActive(
      name: updated.name,
      strength: updated.strength,
      form: updated.form,
      excludeProductId: updated.productId,
    )) {
      throw Exception('Another active medicine with identical name, strength, and form already exists.');
    }

    _medicines[index] = updated;
    notifyListeners();

    try {
      final uri = Uri.parse('${AppConfig.baseUrl}/products/${updated.productId}');
      final payload = {
        'brand_name': updated.name,
        'generic_name': updated.genericName,
        'manufacturer': updated.manufacturer,
        'strength_value': _extractNumericStrength(updated.strength),
        'strength_unit': _extractStrengthUnit(updated.strength),
        'form': updated.form.toLowerCase(),
        'category': _mapCategoryToBackend(updated.category),
        'base_unit': updated.saleUnit.toLowerCase(),
        'unit_conversions': [
          {'pack_unit': updated.packUnit.toLowerCase(), 'factor': updated.unitsPerPack}
        ],
      };
      await http.put(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}

    return updated;
  }

  Future<void> deactivateMedicine(String productId) async {
    final index = _medicines.indexWhere((m) => m.productId == productId);
    if (index != -1) {
      _medicines[index] = _medicines[index].copyWith(isActive: false);
      notifyListeners();

      try {
        final uri = Uri.parse('${AppConfig.baseUrl}/products/$productId/deactivate');
        await http.post(uri).timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
  }

  Future<void> reactivateMedicine(String productId) async {
    final index = _medicines.indexWhere((m) => m.productId == productId);
    if (index != -1) {
      _medicines[index] = _medicines[index].copyWith(isActive: true);
      notifyListeners();
    }
  }

  Future<void> syncFromBackend() async {
    _isLoading = true;
    _lastError = null;
    notifyListeners();

    try {
      final uri = Uri.parse('${AppConfig.baseUrl}/products?status=all');
      final res = await http.get(uri).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final List<dynamic> list = jsonDecode(utf8.decode(res.bodyBytes));
        if (list.isNotEmpty) {
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              final med = Medicine.fromJson(item);
              final idx = _medicines.indexWhere((m) => m.productId == med.productId);
              if (idx != -1) {
                _medicines[idx] = med;
              } else {
                _medicines.add(med);
              }
            }
          }
        }
      }
    } catch (e) {
      _lastError = 'Working in offline mode (mock dataset active)';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ===========================================================================
  // SEED INITIAL DATA (Standard Indian Medical Shop Catalogue)
  // ===========================================================================

  void _seedDefaultData() {
    _medicines.addAll([
      const Medicine(
        productId: 'MED-000101',
        name: 'Dolo 650',
        genericName: 'Paracetamol',
        strength: '650 mg',
        form: 'Tablet',
        category: 'Medicine',
        manufacturer: 'Micro Labs Ltd',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 15,
        currentStock: 450,
        lowStockThreshold: 100,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000102',
        name: 'Azithral 500',
        genericName: 'Azithromycin',
        strength: '500 mg',
        form: 'Tablet',
        category: 'Medicine',
        manufacturer: 'Alembic Pharmaceuticals',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 5,
        currentStock: 120,
        lowStockThreshold: 30,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000103',
        name: 'Augmentin 625 Duo',
        genericName: 'Amoxicillin + Clavulanic Acid',
        strength: '625 mg',
        form: 'Tablet',
        category: 'Medicine',
        manufacturer: 'GlaxoSmithKline',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 10,
        currentStock: 180,
        lowStockThreshold: 40,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000104',
        name: 'Pan-D',
        genericName: 'Pantoprazole + Domperidone',
        strength: '40 mg / 30 mg',
        form: 'Capsule',
        category: 'Medicine',
        manufacturer: 'Alkem Laboratories',
        packUnit: 'strip',
        saleUnit: 'capsule',
        unitsPerPack: 15,
        currentStock: 300,
        lowStockThreshold: 50,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000105',
        name: 'Glycomet-GP 2',
        genericName: 'Glimepiride + Metformin',
        strength: '2 mg / 500 mg',
        form: 'Tablet',
        category: 'Medicine',
        manufacturer: 'USV Pvt Ltd',
        packUnit: 'strip',
        saleUnit: 'tablet',
        unitsPerPack: 15,
        currentStock: 15, // Low stock demo
        lowStockThreshold: 50,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000106',
        name: 'Betadine Ointment 5%',
        genericName: 'Povidone Iodine',
        strength: '5 % w/w',
        form: 'Tube',
        category: 'Derma and skin care',
        manufacturer: 'Win-Medicare',
        packUnit: 'tube',
        saleUnit: 'tube',
        unitsPerPack: 1,
        currentStock: 8, // Low stock demo
        lowStockThreshold: 15,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000107',
        name: 'Benadryl Cough Syrup',
        genericName: 'Diphenhydramine HCl',
        strength: '14.08 mg / 5ml',
        form: 'Bottle',
        category: 'Medicine',
        manufacturer: 'Johnson & Johnson',
        packUnit: 'bottle',
        saleUnit: 'bottle',
        unitsPerPack: 1,
        currentStock: 45,
        lowStockThreshold: 10,
        isActive: true,
      ),
      const Medicine(
        productId: 'MED-000108',
        name: 'Sterile Cotton Roll 100g',
        genericName: 'Absorbent Cotton',
        strength: '100 g',
        form: 'Other',
        category: 'Clinic item',
        manufacturer: 'Sample Surgicals',
        packUnit: 'pack',
        saleUnit: 'piece',
        unitsPerPack: 1,
        currentStock: 60,
        lowStockThreshold: 20,
        isActive: true,
      ),
    ]);
  }

  static double? _extractNumericStrength(String str) {
    final match = RegExp(r'(\d+(\.\d+)?)').firstMatch(str);
    return match != null ? double.tryParse(match.group(1)!) : null;
  }

  static String? _extractStrengthUnit(String str) {
    final match = RegExp(r'[a-zA-Z%]+').firstMatch(str);
    return match?.group(0);
  }

  static String _mapCategoryToBackend(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('derma')) return 'derma';
    if (lower.contains('clinic')) return 'clinic';
    if (lower.contains('personal')) return 'personal_care';
    if (lower.contains('sanitary')) return 'sanitary';
    if (lower.contains('food')) return 'food';
    return 'medicine';
  }
}

