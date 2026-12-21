import 'package:flutter/material.dart';

import '../../../api_session.dart';
import '../../../core/api/api_client.dart';
import '../../../core/stock_store.dart';
import '../models/goods_receipt.dart';
import '../models/purchase_order.dart';
import '../models/supplier.dart';
import '../services/supplier_po_service.dart';

/// State management provider for Suppliers and Purchase Orders.
/// Manages loading, error, empty, and success states for screens.
class SupplierPOProvider extends ChangeNotifier {
  static SupplierPOProvider? _instance;
  factory SupplierPOProvider([SupplierPOService? service]) {
    if (service != null) {
      return SupplierPOProvider._internal(service);
    }
    return _instance ??= SupplierPOProvider._internal(SupplierPOService());
  }
  SupplierPOProvider._internal(this._service) {
    ApiSession.shopInUse.addListener(_onShopChanged);
  }

  void _onShopChanged() {
    reset();
    if (ApiSession.isSignedIn && StockStore.id != 'no-shop-open') initialize();
  }

  @override
  void dispose() {
    ApiSession.shopInUse.removeListener(_onShopChanged);
    super.dispose();
  }

  final SupplierPOService _service;

  // State
  bool _isLoading = false;
  String? _errorMessage;

  List<Supplier> _suppliers = [];
  List<PurchaseOrder> _purchaseOrders = [];
  List<GoodsReceipt> _currentReceipts = [];
  List<Map<String, dynamic>> _currentAudits = [];

  PurchaseOrder? _selectedPO;
  Supplier? _selectedSupplier;

  String _statusFilter = 'All';
  String _searchQuery = '';

  // Getters
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get hasError => _errorMessage != null;

  List<Supplier> get suppliers => _suppliers;
  List<PurchaseOrder> get purchaseOrders => _purchaseOrders;
  List<GoodsReceipt> get currentReceipts => _currentReceipts;
  List<Map<String, dynamic>> get currentAudits => _currentAudits;

  PurchaseOrder? get selectedPO => _selectedPO;
  Supplier? get selectedSupplier => _selectedSupplier;

  String get statusFilter => _statusFilter;
  String get searchQuery => _searchQuery;

  // Initializer
  Future<void> initialize() async {
    await Future.wait([
      loadSuppliers(),
      loadPurchaseOrders(),
    ]);
  }

  Future<void> setStatusFilter(String status) async {
    _statusFilter = status;
    await loadPurchaseOrders();
  }

  Future<void> setSearchQuery(String query) async {
    _searchQuery = query;
    await loadPurchaseOrders();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void reset() {
    _statusFilter = 'All';
    _searchQuery = '';
    _errorMessage = null;
    _isLoading = false;
    _suppliers = [];
    _purchaseOrders = [];
    _currentReceipts = [];
    _currentAudits = [];
    _selectedPO = null;
    _selectedSupplier = null;
    notifyListeners();
  }

  // --------------------------------------------------------------------------
  // SUPPLIER ACTIONS
  // --------------------------------------------------------------------------
  Future<void> loadSuppliers({bool activeOnly = false, String? search}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _suppliers = await _service.getSuppliers(
        activeOnly: activeOnly,
        search: search ?? _searchQuery,
      );
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Supplier?> selectSupplier(String id) async {
    try {
      _selectedSupplier = await _service.getSupplier(id);
      notifyListeners();
      return _selectedSupplier;
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> createSupplier(Supplier supplier) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final created = await _service.createSupplier(supplier);
      _suppliers.insert(0, created);
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateSupplier(Supplier supplier) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.updateSupplier(supplier);
      final idx = _suppliers.indexWhere((s) => s.id == updated.id);
      if (idx != -1) _suppliers[idx] = updated;
      if (_selectedSupplier?.id == updated.id) _selectedSupplier = updated;
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> deleteSupplier(String id) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _service.deleteSupplier(id);
      _suppliers.removeWhere((s) => s.id == id);
      if (_selectedSupplier?.id == id) {
        _selectedSupplier = null;
      }
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // --------------------------------------------------------------------------
  // PURCHASE ORDER ACTIONS
  // --------------------------------------------------------------------------
  Future<void> loadPurchaseOrders() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _purchaseOrders = await _service.getPurchaseOrders(
        status: _statusFilter,
        search: _searchQuery,
      );
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<PurchaseOrder?> selectPurchaseOrder(String id) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _selectedPO = await _service.getPurchaseOrder(id);
      _currentReceipts = await _service.getReceiptsForPO(id);
      _currentAudits = await _service.getAuditHistory(id);
      return _selectedPO;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<PurchaseOrder?> createPurchaseOrder(PurchaseOrder po) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final created = await _service.createPurchaseOrder(po);
      _purchaseOrders.insert(0, created);
      _selectedPO = created;
      return created;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<PurchaseOrder?> updatePurchaseOrder(PurchaseOrder po) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.updatePurchaseOrder(po);
      final idx = _purchaseOrders.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _purchaseOrders[idx] = updated;
      if (_selectedPO?.id == updated.id) _selectedPO = updated;
      return updated;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> sendPurchaseOrder(String poId) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.sendPurchaseOrder(poId);
      final idx = _purchaseOrders.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _purchaseOrders[idx] = updated;
      if (_selectedPO?.id == updated.id) _selectedPO = updated;
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> cancelPurchaseOrder(String poId) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.cancelPurchaseOrder(poId);
      final idx = _purchaseOrders.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _purchaseOrders[idx] = updated;
      if (_selectedPO?.id == updated.id) _selectedPO = updated;
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // --------------------------------------------------------------------------
  // LINE ITEM ACTIONS
  // --------------------------------------------------------------------------
  Future<bool> addLineItem(String poId, POLineItem item) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.addLineItem(poId, item);
      final idx = _purchaseOrders.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _purchaseOrders[idx] = updated;
      if (_selectedPO?.id == updated.id) _selectedPO = updated;
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> updateLineItem(String poId, int index, POLineItem item) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.updateLineItem(poId, index, item);
      final idx = _purchaseOrders.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _purchaseOrders[idx] = updated;
      if (_selectedPO?.id == updated.id) _selectedPO = updated;
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> removeLineItem(String poId, int index) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final updated = await _service.removeLineItem(poId, index);
      final idx = _purchaseOrders.indexWhere((p) => p.id == updated.id);
      if (idx != -1) _purchaseOrders[idx] = updated;
      if (_selectedPO?.id == updated.id) _selectedPO = updated;
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // --------------------------------------------------------------------------
  // GOODS RECEIPT ACTIONS
  // --------------------------------------------------------------------------
  Future<GoodsReceipt?> recordGoodsReceipt(
    String poId, {
    String? invoiceNumber,
    String? invoiceDate,
    required String verifiedBy,
    required List<ReceiptLineItem> items,
    String? notes,
    String? idempotencyKey,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final receipt = await _service.recordGoodsReceipt(
        poId,
        invoiceNumber: invoiceNumber,
        invoiceDate: invoiceDate,
        verifiedBy: verifiedBy,
        items: items,
        notes: notes,
        idempotencyKey: idempotencyKey,
      );
      // Reload updated PO
      _selectedPO = await _service.getPurchaseOrder(poId);
      final idx = _purchaseOrders.indexWhere((p) => p.id == poId);
      if (idx != -1 && _selectedPO != null) {
        _purchaseOrders[idx] = _selectedPO!;
      }
      _currentReceipts.insert(0, receipt);
      return receipt;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
