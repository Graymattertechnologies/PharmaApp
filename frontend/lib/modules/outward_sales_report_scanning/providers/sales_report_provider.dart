import 'package:flutter/foundation.dart';
import '../models/sales_report.dart';
import '../services/sales_report_api_service.dart';

/// Provider for reactive state management of Outward Sales Reports.
class SalesReportProvider extends ChangeNotifier {
  final SalesReportApiService _apiService = SalesReportApiService();

  List<SalesReport> _reports = [];
  SalesReport? _activeReport;
  bool _isLoading = false;
  String? _errorMessage;

  List<SalesReport> get reports => _reports;
  SalesReport? get activeReport => _activeReport;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void setActiveReport(SalesReport? report) {
    _activeReport = report;
    notifyListeners();
  }

  /// Load sales reports from API
  Future<void> loadReports({String? status}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _apiService.listReports(status: status);
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _isLoading = false;
      _errorMessage = e.toString();
      notifyListeners();
    }
  }

  /// Update a line item match in the active report
  void updateLineItem({
    required int lineIndex,
    required String productId,
    required String brandName,
    String? genericName,
    int? quantity,
    String? unit,
    int conversionFactor = 1,
  }) {
    if (_activeReport == null || lineIndex < 0 || lineIndex >= _activeReport!.lines.length) {
      return;
    }

    final currentLine = _activeReport!.lines[lineIndex];
    final updatedQty = quantity ?? currentLine.quantity;
    final updatedUnit = unit ?? currentLine.unit;

    final updatedLine = currentLine.copyWith(
      matchedProductId: productId,
      matchedProductName: brandName,
      genericName: genericName ?? currentLine.genericName,
      quantity: updatedQty,
      unit: updatedUnit,
      unitsPerPack: conversionFactor,
      confidenceScore: 1.0,
      reviewStatus: SalesLineReviewStatus.manuallyResolved,
    );

    final newLines = List<SalesLineItem>.from(_activeReport!.lines);
    newLines[lineIndex] = updatedLine;

    _activeReport = _activeReport!.copyWith(lines: newLines);
    notifyListeners();
  }

  /// Set mock reports for offline / testing mode
  void setReports(List<SalesReport> reports) {
    _reports = reports;
    notifyListeners();
  }
}
