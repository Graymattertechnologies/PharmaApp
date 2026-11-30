import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../api_session.dart';
import '../../../app_config.dart';
import '../../../core/theme/colors.dart';
import 'inward_bill_detail_sheet.dart';

/// Model representing a confirmed purchase invoice record from PostgreSQL.
class ConfirmedInvoiceSummary {
  final String id;
  final String storeId;
  final String invoiceNumber;
  final String supplierName;
  final String invoiceDate;
  final int totalItems;
  final double totalAmount;
  final String status;

  ConfirmedInvoiceSummary({
    required this.id,
    this.storeId = 'default_store',
    required this.invoiceNumber,
    required this.supplierName,
    required this.invoiceDate,
    required this.totalItems,
    required this.totalAmount,
    required this.status,
  });

  factory ConfirmedInvoiceSummary.fromJson(
    Map<String, dynamic> json, {
    String fallbackStoreId = 'default_store',
  }) {
    final rawStore = json['store_id']?.toString().trim() ?? '';
    return ConfirmedInvoiceSummary(
      id: json['id']?.toString() ?? '',
      storeId: rawStore.isNotEmpty ? rawStore : fallbackStoreId,
      invoiceNumber: json['invoice_number']?.toString() ?? 'INV',
      supplierName: json['supplier_name']?.toString() ?? 'Supplier',
      invoiceDate: (json['invoice_date']?.toString() ?? '').split('T').first,
      totalItems: int.tryParse(json['total_items']?.toString() ?? '') ?? 0,
      totalAmount: double.tryParse(json['total_amount']?.toString() ?? '') ?? 0.0,
      status: json['status']?.toString() ?? 'CONFIRMED',
    );
  }
}

/// S3 / Inward Bills Register Screen:
/// Displays total confirmed bills count, total amount, search bar,
/// Scan New Bill (OCR) CTA, and individual invoice cards matching Reference Photo 1.
class InwardBillsRegisterScreen extends StatefulWidget {
  const InwardBillsRegisterScreen({super.key});

  @override
  State<InwardBillsRegisterScreen> createState() =>
      _InwardBillsRegisterScreenState();
}

class _InwardBillsRegisterScreenState extends State<InwardBillsRegisterScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<ConfirmedInvoiceSummary> _invoices = [];
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetchInwardBills();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<String> get _candidateStores {
    final activeStore = (ApiSession.user['ownerStoreId'] ??
            ApiSession.user['storeId'] ??
            '')
        .toString()
        .trim();
    final cfgStore = AppConfig.storeId.trim();
    return <String>{
      if (activeStore.isNotEmpty && activeStore != 's1') activeStore,
      if (cfgStore.isNotEmpty && cfgStore != 's1') cfgStore,
      'default_store',
      'main_store',
    }.toList(growable: false);
  }

  String get _baseUrl {
    final base = AppConfig.baseUrl;
    final uri = Uri.tryParse(base);
    if (uri != null && uri.hasScheme && uri.hasAuthority) {
      return '${uri.scheme}://${uri.authority}';
    }
    return 'http://127.0.0.1:8000';
  }

  Future<void> _fetchInwardBills() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final token = ApiSession.accessToken;
    final headers = <String, String>{
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    final stores = _candidateStores;
    final seenIds = <String>{};
    final merged = <ConfirmedInvoiceSummary>[];
    int successCount = 0;
    String? lastErr;

    await Future.wait(
      stores.map((store) async {
        final url = '$_baseUrl/api/v1/stores/$store/purchase-invoices/';
        try {
          final response = await http
              .get(Uri.parse(url), headers: headers)
              .timeout(const Duration(seconds: 10));
          if (response.statusCode == 200) {
            successCount++;
            final decoded = jsonDecode(response.body) as Map<String, dynamic>;
            final items = (decoded['items'] as List<dynamic>? ?? [])
                .map(
                  (e) => ConfirmedInvoiceSummary.fromJson(
                    e as Map<String, dynamic>,
                    fallbackStoreId: store,
                  ),
                )
                .where(
                  (inv) =>
                      inv.status.toUpperCase() == 'CONFIRMED' ||
                      inv.status.toUpperCase() == 'UPLOADED' ||
                      inv.status.toUpperCase() == 'POSTED',
                );
            for (final inv in items) {
              if (inv.id.isNotEmpty && seenIds.add(inv.id)) {
                merged.add(inv);
              }
            }
          } else {
            lastErr = 'Server returned ${response.statusCode}';
          }
        } catch (e) {
          lastErr = e.toString();
        }
      }),
    );

    merged.sort((a, b) => b.invoiceDate.compareTo(a.invoiceDate));

    if (mounted) {
      setState(() {
        _invoices = merged;
        _errorMessage = (successCount == 0 && merged.isEmpty) ? lastErr : null;
        _isLoading = false;
      });
    }
  }

  List<ConfirmedInvoiceSummary> get _filteredInvoices {
    if (_searchQuery.trim().isEmpty) return _invoices;
    final q = _searchQuery.toLowerCase().trim();
    return _invoices.where((inv) {
      return inv.invoiceNumber.toLowerCase().contains(q) ||
          inv.supplierName.toLowerCase().contains(q);
    }).toList();
  }

  double get _totalConfirmedAmount {
    return _filteredInvoices.fold<double>(0.0, (sum, inv) => sum + inv.totalAmount);
  }

  void _openBillDetails(ConfirmedInvoiceSummary invoice) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => InwardBillDetailSheet(
        invoiceId: invoice.id,
        initialSummary: invoice,
      ),
    );
  }

  Future<void> _scanNewBill() async {
    await Navigator.of(context).pushNamed('/purchase-invoices');
    if (mounted) {
      _fetchInwardBills();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF4F1EA), // beige canvas
      child: RefreshIndicator(
        onRefresh: _fetchInwardBills,
        color: const Color(0xFF5B7050),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Top Summary Card matching Photo 1
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE5E0D8)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Inward Bills Register',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${_filteredInvoices.length} confirmed bills · ₹${_totalConfirmedAmount.toStringAsFixed(2)} total',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        onPressed: _fetchInwardBills,
                        icon: const Icon(Icons.refresh_rounded),
                        color: const Color(0xFF475569),
                        tooltip: 'Refresh',
                        constraints: const BoxConstraints(),
                        padding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton.icon(
                      onPressed: _scanNewBill,
                      icon: const Icon(Icons.document_scanner_outlined, size: 20),
                      label: const Text(
                        '+ Scan New Bill (OCR)',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF4A5F45), // matcha dark green
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Search Bar matching Photo 1
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE5E0D8)),
              ),
              child: TextField(
                controller: _searchController,
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: const InputDecoration(
                  hintText: 'Search by supplier, invoice #...',
                  hintStyle: TextStyle(fontSize: 14, color: Color(0xFF94A3B8)),
                  prefixIcon: Icon(Icons.search, color: Color(0xFF64748B), size: 20),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Invoices List
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: CircularProgressIndicator(color: Color(0xFF4A5F45)),
                ),
              )
            else if (_errorMessage != null)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE5E0D8)),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.cloud_off_rounded, size: 36, color: Color(0xFF94A3B8)),
                    const SizedBox(height: 10),
                    Text(
                      'Could not load invoices: $_errorMessage',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _fetchInwardBills,
                      child: const Text('Try Again'),
                    ),
                  ],
                ),
              )
            else if (_filteredInvoices.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE5E0D8)),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.receipt_long_outlined, size: 48, color: Color(0xFF94A3B8)),
                    const SizedBox(height: 12),
                    const Text(
                      'No Inward Bills Found',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Scan a purchase invoice using OCR or enter manual inward to record incoming stock.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B), height: 1.4),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF4A5F45),
                      ),
                      onPressed: () {
                        Navigator.of(context).pushNamed('/purchase-invoices');
                      },
                      child: const Text('Scan Invoice Now'),
                    ),
                  ],
                ),
              )
            else
              for (final inv in _filteredInvoices) ...[
                _buildInvoiceCard(inv),
                const SizedBox(height: 12),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildInvoiceCard(ConfirmedInvoiceSummary invoice) {
    return InkWell(
      onTap: () => _openBillDetails(invoice),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE5E0D8)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.03),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Invoice Number & Status Chip
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    invoice.invoiceNumber,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE6F4EA),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Text(
                        '• Confirmed',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF137333),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Store Name & Date
            Row(
              children: [
                const Icon(Icons.storefront_outlined, size: 16, color: Color(0xFF64748B)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    invoice.supplierName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF334155),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.calendar_today_outlined, size: 15, color: Color(0xFF64748B)),
                const SizedBox(width: 4),
                Text(
                  invoice.invoiceDate.isNotEmpty ? invoice.invoiceDate : '—',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Bottom Row: Medicines Pill & Grand Total with arrow
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${invoice.totalItems > 0 ? invoice.totalItems : '—'} medicines',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Text(
                      '₹${invoice.totalAmount.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: Color(0xFF64748B),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

