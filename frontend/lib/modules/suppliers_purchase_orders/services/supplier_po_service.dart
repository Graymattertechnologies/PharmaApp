import 'dart:async';

import '../../../api_session.dart';
import '../../../core/api/api_client.dart';
import '../models/goods_receipt.dart';
import '../models/purchase_order.dart';
import '../models/supplier.dart';
import '../../../core/stock_store.dart';

/// Feature service for managing Suppliers, Purchase Orders, and Goods Receipts.
/// Uses the central ApiClient for all network communication while maintaining
/// local mock capabilities for isolated unit and widget tests.
class SupplierPOService {
  static final SupplierPOService _instance = SupplierPOService._internal();

  factory SupplierPOService({bool freshInstance = false, ApiClient? apiClient}) {
    if (freshInstance || apiClient != null) {
      return SupplierPOService._internal(apiClient: apiClient);
    }
    return _instance;
  }

  SupplierPOService._internal({ApiClient? apiClient}) : _apiClient = apiClient ?? ApiClient() {
    _seedLocalData();
  }

  final ApiClient _apiClient;
  // Set only by tests / tools; otherwise the signed-in shop is used.
  String? _storeIdOverride;

  String get baseUrl => _apiClient.baseUrl;
  String get storeId => _storeIdOverride ?? StockStore.id;
  String get _storeId => storeId;

  void configure({String? baseUrl, String? storeId}) {
    if (baseUrl != null) {
      _apiClient.setBaseUrl(baseUrl);
    }
    if (storeId != null) {
      _storeIdOverride = storeId;
    }
  }

  // Local fallback storage for testing & offline mode
  bool useLocalOnly = false;
  final List<Supplier> _localSuppliers = [];
  final List<PurchaseOrder> _localPurchaseOrders = [];
  final List<GoodsReceipt> _localReceipts = [];
  final List<Map<String, dynamic>> _localAudits = [];
  int _poSeq = 101;
  int _grSeq = 101;

  void _seedLocalData() {
    _localSuppliers.clear();
    _localPurchaseOrders.clear();
    _localReceipts.clear();
    _localAudits.clear();

    _localSuppliers.addAll([
      Supplier(
        id: 'sup-001',
        storeId: _storeId,
        code: 'SUP-000001',
        name: 'Sri Venkateswara Pharma Distributors',
        contactPerson: 'K. Venkatesh',
        phone: '9848022338',
        email: 'venkatesh@svpharma.in',
        address: 'Governorpet, Vijayawada, AP',
        city: 'Vijayawada',
        gstNumber: '37AAAAA0000A1Z5',
        paymentTerms: 'Credit 30 Days',
        active: true,
      ),
      Supplier(
        id: 'sup-002',
        storeId: _storeId,
        code: 'SUP-000002',
        name: 'Balaji Drug Agencies',
        contactPerson: 'R. Balaji Rao',
        phone: '9440188992',
        email: 'orders@balajidrugs.com',
        address: 'Kaleswara Rao Market, Vijayawada, AP',
        city: 'Vijayawada',
        gstNumber: '37BBBBB1111B1Z2',
        paymentTerms: 'Credit 15 Days',
        active: true,
      ),
      Supplier(
        id: 'sup-003',
        storeId: _storeId,
        code: 'SUP-000003',
        name: 'MedPlus Wholesale Supply',
        contactPerson: 'P. Satyanarayana',
        phone: '9848112233',
        email: 'supply@medplus.example.com',
        address: 'Bunder Road, Vijayawada, AP',
        city: 'Vijayawada',
        gstNumber: '37CCCCC2222C1Z3',
        paymentTerms: 'Immediate',
        active: true,
      ),
    ]);

    _localPurchaseOrders.add(
      PurchaseOrder(
        id: 'po-sample-1',
        storeId: _storeId,
        poNumber: 'PO-000101',
        supplierId: 'sup-001',
        supplierName: 'Sri Venkateswara Pharma Distributors',
        status: POStatus.draft,
        items: const [
          POLineItem(
            productId: 'MED-000101',
            productName: 'Dolo 650mg',
            orderedQuantity: 100,
            unit: 'strip',
            unitRatePaise: 3250,
            lineTotalPaise: 325000,
          ),
          POLineItem(
            productId: 'MED-000102',
            productName: 'Augmentin 625 Duo',
            orderedQuantity: 50,
            unit: 'strip',
            unitRatePaise: 17500,
            lineTotalPaise: 875000,
          ),
        ],
        totalOrderedUnits: 150,
        totalReceivedUnits: 0,
        estimatedTotalPaise: 1200000,
        notes: 'Monthly standard replenish order',
        createdAt: DateTime.now().subtract(const Duration(days: 2)),
      ),
    );

    _localPurchaseOrders.add(
      PurchaseOrder(
        id: 'po-sample-2',
        storeId: _storeId,
        poNumber: 'PO-000102',
        supplierId: 'sup-002',
        supplierName: 'Balaji Drug Agencies',
        status: POStatus.sent,
        items: const [
          POLineItem(
            productId: 'MED-000103',
            productName: 'Pan 40',
            orderedQuantity: 60,
            unit: 'strip',
            unitRatePaise: 5000,
            lineTotalPaise: 300000,
          ),
        ],
        totalOrderedUnits: 60,
        totalReceivedUnits: 0,
        estimatedTotalPaise: 300000,
        sentAt: DateTime.now().subtract(const Duration(hours: 18)),
        createdAt: DateTime.now().subtract(const Duration(days: 1)),
      ),
    );
  }

  void resetLocal({bool localOnly = true}) {
    useLocalOnly = localOnly;
    _seedLocalData();
  }

  // --------------------------------------------------------------------------
  // SUPPLIERS
  // --------------------------------------------------------------------------
  Future<List<Supplier>> getSuppliers({bool activeOnly = false, String? search}) async {
    if (!useLocalOnly) {
      try {
        final query = <String, dynamic>{
          if (activeOnly) 'active_only': true,
          if (search != null && search.isNotEmpty) 'search': search,
        };
        final res = await _apiClient.get(
          'stores/$_storeId/suppliers',
          queryParameters: query,
          timeout: const Duration(seconds: 3),
        );
        if (res is List) {
          return res.map((e) => Supplier.fromJson(Map<String, dynamic>.from(e))).toList();
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    var list = _localSuppliers.where((s) => !s.isDeleted);
    if (activeOnly) list = list.where((s) => s.active);
    if (search != null && search.isNotEmpty) {
      final q = search.toLowerCase();
      list = list.where((s) =>
          s.name.toLowerCase().contains(q) ||
          s.code.toLowerCase().contains(q) ||
          s.phone.toLowerCase().contains(q));
    }
    return list.toList();
  }

  Future<Supplier> getSupplier(String id) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.get(
          'stores/$_storeId/suppliers/$id',
          timeout: const Duration(seconds: 3),
        );
        if (res is Map) {
          return Supplier.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final match = _localSuppliers.firstWhere(
      (s) => s.id == id && !s.isDeleted,
      orElse: () => throw Exception('Supplier not found'),
    );
    return match;
  }

  Future<Supplier> createSupplier(Supplier supplier) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.post(
          'stores/$_storeId/suppliers',
          body: supplier.toJson(),
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return Supplier.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final created = supplier.copyWith(
      id: 'sup-${DateTime.now().millisecondsSinceEpoch}',
      code: 'SUP-${(100 + _localSuppliers.length + 1).toString().padLeft(6, '0')}',
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    _localSuppliers.add(created);
    return created;
  }

  Future<Supplier> updateSupplier(Supplier supplier) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.patch(
          'stores/$_storeId/suppliers/${supplier.id}',
          body: supplier.toJson(),
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return Supplier.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localSuppliers.indexWhere((s) => s.id == supplier.id);
    if (idx != -1) {
      _localSuppliers[idx] = supplier.copyWith(updatedAt: DateTime.now());
      return _localSuppliers[idx];
    }
    throw Exception('Supplier not found');
  }

  Future<void> deleteSupplier(String id) async {
    if (!useLocalOnly) {
      try {
        await _apiClient.delete(
          'stores/$_storeId/suppliers/$id',
          timeout: const Duration(seconds: 4),
        );
        final idx = _localSuppliers.indexWhere((s) => s.id == id);
        if (idx != -1) {
          _localSuppliers[idx] = _localSuppliers[idx].copyWith(isDeleted: true, active: false);
        }
        return;
      } on ApiException {
        rethrow;
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    // Local / offline fallback logic
    final idx = _localSuppliers.indexWhere((s) => s.id == id && !s.isDeleted);
    if (idx == -1) {
      throw const ApiException(
        'Supplier not found',
        code: 'SUPPLIER_NOT_FOUND',
        statusCode: 404,
      );
    }

    // Check dependency: active purchase orders
    final hasActiveOrders = _localPurchaseOrders.any(
      (po) =>
          po.supplierId == id &&
          (po.status == POStatus.draft ||
              po.status == POStatus.sent ||
              po.status == POStatus.partiallyReceived),
    );
    if (hasActiveOrders) {
      throw const ApiException(
        'Cannot delete supplier with active purchase orders. Cancel or complete pending orders first.',
        code: 'SUPPLIER_HAS_ACTIVE_ORDERS',
        statusCode: 400,
      );
    }

    _localSuppliers[idx] = _localSuppliers[idx].copyWith(isDeleted: true, active: false);
  }

  // --------------------------------------------------------------------------
  // PURCHASE ORDERS
  // --------------------------------------------------------------------------
  Future<List<PurchaseOrder>> getPurchaseOrders({String? status, String? search}) async {
    if (!useLocalOnly) {
      try {
        final query = <String, dynamic>{
          if (status != null && status.isNotEmpty && status != 'All') 'status': status,
          if (search != null && search.isNotEmpty) 'search': search,
        };
        final res = await _apiClient.get(
          'stores/$_storeId/purchase-orders',
          queryParameters: query,
          timeout: const Duration(seconds: 3),
        );
        if (res is List) {
          return res.map((e) => PurchaseOrder.fromJson(Map<String, dynamic>.from(e))).toList();
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    var list = _localPurchaseOrders.where((po) => !po.isDeleted);
    if (status != null && status.isNotEmpty && status != 'All') {
      list = list.where((po) => po.status.label.toLowerCase() == status.toLowerCase());
    }
    if (search != null && search.isNotEmpty) {
      final q = search.toLowerCase();
      list = list.where((po) =>
          po.poNumber.toLowerCase().contains(q) ||
          po.supplierName.toLowerCase().contains(q));
    }
    return list.toList();
  }

  Future<PurchaseOrder> getPurchaseOrder(String id) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.get(
          'stores/$_storeId/purchase-orders/$id',
          timeout: const Duration(seconds: 3),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    return _localPurchaseOrders.firstWhere(
      (po) => po.id == id && !po.isDeleted,
      orElse: () => throw Exception('Purchase order not found'),
    );
  }

  Future<PurchaseOrder> createPurchaseOrder(PurchaseOrder po) async {
    if (po.items.isEmpty) {
      throw Exception('Purchase order must contain at least one line item');
    }
    if (po.supplierId.isEmpty) {
      throw Exception('Please select a supplier');
    }

    if (!useLocalOnly) {
      try {
        final payload = {
          'supplier_id': po.supplierId,
          'items': po.items.map((it) => it.toJson()).toList(),
          'notes': po.notes,
        };
        final res = await _apiClient.post(
          'stores/$_storeId/purchase-orders',
          body: payload,
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    _poSeq++;
    final poNumber = 'PO-${_poSeq.toString().padLeft(6, '0')}';
    final created = po.copyWith(
      id: 'po-${DateTime.now().millisecondsSinceEpoch}',
      poNumber: poNumber,
      status: POStatus.draft,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    _localPurchaseOrders.insert(0, created);
    return created;
  }

  Future<PurchaseOrder> updatePurchaseOrder(PurchaseOrder po) async {
    if (!useLocalOnly) {
      try {
        final payload = {
          'supplier_id': po.supplierId,
          'items': po.items.map((it) => it.toJson()).toList(),
          'notes': po.notes,
        };
        final res = await _apiClient.patch(
          'stores/$_storeId/purchase-orders/${po.id}',
          body: payload,
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localPurchaseOrders.indexWhere((p) => p.id == po.id);
    if (idx != -1) {
      _localPurchaseOrders[idx] = po.copyWith(updatedAt: DateTime.now());
      return _localPurchaseOrders[idx];
    }
    throw Exception('Purchase order not found');
  }

  Future<PurchaseOrder> sendPurchaseOrder(String poId) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.post(
          'stores/$_storeId/purchase-orders/$poId/send',
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localPurchaseOrders.indexWhere((p) => p.id == poId);
    if (idx != -1) {
      _localPurchaseOrders[idx] = _localPurchaseOrders[idx].copyWith(
        status: POStatus.sent,
        sentAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      return _localPurchaseOrders[idx];
    }
    throw Exception('Purchase order not found');
  }

  Future<PurchaseOrder> cancelPurchaseOrder(String poId) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.post(
          'stores/$_storeId/purchase-orders/$poId/cancel',
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localPurchaseOrders.indexWhere((p) => p.id == poId);
    if (idx != -1) {
      _localPurchaseOrders[idx] = _localPurchaseOrders[idx].copyWith(
        status: POStatus.cancelled,
        updatedAt: DateTime.now(),
      );
      return _localPurchaseOrders[idx];
    }
    throw Exception('Purchase order not found');
  }

  // --------------------------------------------------------------------------
  // LINE ITEMS
  // --------------------------------------------------------------------------
  Future<PurchaseOrder> addLineItem(String poId, POLineItem item) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.post(
          'stores/$_storeId/purchase-orders/$poId/items',
          body: item.toJson(),
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localPurchaseOrders.indexWhere((p) => p.id == poId);
    if (idx != -1) {
      final current = _localPurchaseOrders[idx];
      final newItems = List<POLineItem>.from(current.items)..add(item);
      final newTotalUnits = newItems.fold<int>(0, (sum, i) => sum + i.orderedQuantity);
      final newTotalPaise = newItems.fold<int>(0, (sum, i) => sum + i.lineTotalPaise);
      _localPurchaseOrders[idx] = current.copyWith(
        items: newItems,
        totalOrderedUnits: newTotalUnits,
        estimatedTotalPaise: newTotalPaise,
        updatedAt: DateTime.now(),
      );
      return _localPurchaseOrders[idx];
    }
    throw Exception('Purchase order not found');
  }

  Future<PurchaseOrder> updateLineItem(String poId, int index, POLineItem item) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.patch(
          'stores/$_storeId/purchase-orders/$poId/items/$index',
          body: item.toJson(),
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localPurchaseOrders.indexWhere((p) => p.id == poId);
    if (idx != -1) {
      final current = _localPurchaseOrders[idx];
      if (index >= 0 && index < current.items.length) {
        final newItems = List<POLineItem>.from(current.items)..[index] = item;
        final newTotalUnits = newItems.fold<int>(0, (sum, i) => sum + i.orderedQuantity);
        final newTotalPaise = newItems.fold<int>(0, (sum, i) => sum + i.lineTotalPaise);
        _localPurchaseOrders[idx] = current.copyWith(
          items: newItems,
          totalOrderedUnits: newTotalUnits,
          estimatedTotalPaise: newTotalPaise,
          updatedAt: DateTime.now(),
        );
        return _localPurchaseOrders[idx];
      }
    }
    throw Exception('Purchase order or item not found');
  }

  Future<PurchaseOrder> removeLineItem(String poId, int index) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.delete(
          'stores/$_storeId/purchase-orders/$poId/items/$index',
          timeout: const Duration(seconds: 4),
        );
        if (res is Map) {
          return PurchaseOrder.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final idx = _localPurchaseOrders.indexWhere((p) => p.id == poId);
    if (idx != -1) {
      final current = _localPurchaseOrders[idx];
      if (current.items.length <= 1) {
        throw Exception('Purchase order must contain at least one line item');
      }
      if (index >= 0 && index < current.items.length) {
        final newItems = List<POLineItem>.from(current.items)..removeAt(index);
        final newTotalUnits = newItems.fold<int>(0, (sum, i) => sum + i.orderedQuantity);
        final newTotalPaise = newItems.fold<int>(0, (sum, i) => sum + i.lineTotalPaise);
        _localPurchaseOrders[idx] = current.copyWith(
          items: newItems,
          totalOrderedUnits: newTotalUnits,
          estimatedTotalPaise: newTotalPaise,
          updatedAt: DateTime.now(),
        );
        return _localPurchaseOrders[idx];
      }
    }
    throw Exception('Purchase order or item not found');
  }

  // --------------------------------------------------------------------------
  // GOODS RECEIPTS
  // --------------------------------------------------------------------------
  Future<GoodsReceipt> recordGoodsReceipt(
    String poId, {
    String? invoiceNumber,
    String? invoiceDate,
    required String verifiedBy,
    required List<ReceiptLineItem> items,
    String? notes,
    String? idempotencyKey,
  }) async {
    if (!useLocalOnly) {
      try {
        final payload = {
          'invoice_number': invoiceNumber,
          'invoice_date': invoiceDate,
          'verified_by': verifiedBy,
          'items': items.map((it) => it.toJson()).toList(),
          'notes': notes,
        };
        final res = await _apiClient.post(
          'stores/$_storeId/purchase-orders/$poId/receipts',
          body: payload,
          idempotencyKey: idempotencyKey,
          timeout: const Duration(seconds: 5),
        );
        if (res is Map) {
          return GoodsReceipt.fromJson(Map<String, dynamic>.from(res));
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    final poIdx = _localPurchaseOrders.indexWhere((p) => p.id == poId);
    if (poIdx == -1) throw Exception('Purchase order not found');

    final po = _localPurchaseOrders[poIdx];
    _grSeq++;
    final grNumber = 'GRN-${_grSeq.toString().padLeft(6, '0')}';

    final updatedItems = List<POLineItem>.from(po.items);
    int totalRecv = po.totalReceivedUnits;

    for (final recItem in items) {
      for (int i = 0; i < updatedItems.length; i++) {
        if (updatedItems[i].productId == recItem.productId) {
          final newRecv = updatedItems[i].receivedQuantity + recItem.receivedNow;
          updatedItems[i] = updatedItems[i].copyWith(
            receivedQuantity: newRecv,
            batchId: updatedItems[i].batchId ?? recItem.batchNumber,
          );
          totalRecv += recItem.receivedNow;
          break;
        }
      }
    }

    final isAllFulfilled = updatedItems.every((it) => it.receivedQuantity >= it.orderedQuantity);
    final newStatus = isAllFulfilled ? POStatus.received : POStatus.partiallyReceived;

    _localPurchaseOrders[poIdx] = po.copyWith(
      items: updatedItems,
      totalReceivedUnits: totalRecv,
      status: newStatus,
      updatedAt: DateTime.now(),
    );

    final gr = GoodsReceipt(
      id: 'gr-${DateTime.now().millisecondsSinceEpoch}',
      storeId: _storeId,
      receiptNumber: grNumber,
      poId: poId,
      poNumber: po.poNumber,
      invoiceNumber: invoiceNumber,
      invoiceDate: invoiceDate,
      verifiedBy: verifiedBy,
      itemsReceived: items,
      poStatusAfterReceipt: newStatus.label,
      notes: notes,
      createdAt: DateTime.now(),
    );
    _localReceipts.add(gr);
    return gr;
  }

  Future<List<GoodsReceipt>> getReceiptsForPO(String poId) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.get(
          'stores/$_storeId/purchase-orders/$poId/receipts',
          timeout: const Duration(seconds: 3),
        );
        if (res is List) {
          return res.map((e) => GoodsReceipt.fromJson(Map<String, dynamic>.from(e))).toList();
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    return _localReceipts.where((r) => r.poId == poId).toList();
  }

  Future<List<Map<String, dynamic>>> getAuditHistory(String poId) async {
    if (!useLocalOnly) {
      try {
        final res = await _apiClient.get(
          'stores/$_storeId/purchase-orders/$poId/audit-history',
          timeout: const Duration(seconds: 3),
        );
        if (res is List) {
          return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        }
      } catch (_) {
        if (ApiSession.isSignedIn) rethrow; // sample data is for tests only
      }
    }

    return _localAudits.where((a) => a['po_id'] == poId).toList();
  }
}
