import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../api_session.dart';
import '../../../app_config.dart';
import '../../../core/theme/brand_colors.dart';
import '../../../modules/purchase_invoice_scanning/bill_check_view.dart';
import '../../../modules/purchase_invoice_scanning/invoice_api_service.dart';
import 'inward_bills_register_screen.dart';
import '../../../l10n/catalog.dart';

/// Bottom sheet displaying the full individual invoice details and inward medicines
/// matching Reference Photo 2.
class InwardBillDetailSheet extends StatefulWidget {
  final String invoiceId;
  final ConfirmedInvoiceSummary initialSummary;

  const InwardBillDetailSheet({
    super.key,
    required this.invoiceId,
    required this.initialSummary,
  });

  @override
  State<InwardBillDetailSheet> createState() => _InwardBillDetailSheetState();
}

class _InwardBillDetailSheetState extends State<InwardBillDetailSheet> {
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _invoiceDetail;

  /// Confirmed earlier, but its stock was never added.
  bool _needsCheck = false;

  /// Approved or rejected on the check screen, which can still show how.
  bool _wasChecked = false;
  late final _bills = InvoiceApiService(baseUrl: _baseUrl, storeId: _storeId);

  @override
  void initState() {
    super.initState();
    _fetchDetail();
    _fetchCheck();
  }

  @override
  void dispose() {
    // The check page opened from here keeps using the client.
    if (!_opened) _bills.close();
    super.dispose();
  }

  bool _opened = false;

  Future<void> _fetchCheck() async {
    final reply = await _bills.fetchBill(widget.invoiceId);
    if (!mounted) return;
    setState(() {
      _needsCheck = reply.data?['status'] == 'NEEDS_REVIEW';
      _wasChecked = !_needsCheck && reply.data?['has_check'] == true;
    });
  }

  void _openCheck() {
    _opened = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => BillCheckPage(api: _bills, invoiceId: widget.invoiceId)),
    );
  }

  String get _storeId => AppConfig.storeId;

  String get _baseUrl {
    final base = AppConfig.baseUrl;
    final uri = Uri.tryParse(base);
    if (uri != null && uri.hasScheme && uri.hasAuthority) {
      return '${uri.scheme}://${uri.authority}';
    }
    return 'http://127.0.0.1:8000';
  }

  Future<void> _fetchDetail() async {
    final candidateStores = [_storeId];

    final token = ApiSession.accessToken;
    final headers = <String, String>{
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    String? lastError;
    for (final store in candidateStores) {
      final url =
          '$_baseUrl/api/v1/stores/$store/purchase-invoices/${widget.invoiceId}';
      try {
        final response = await http
            .get(Uri.parse(url), headers: headers)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode == 200) {
          if (mounted) {
            setState(() {
              _invoiceDetail =
                  jsonDecode(response.body) as Map<String, dynamic>;
              _isLoading = false;
            });
          }
          return;
        }
        lastError = tx('Could not load details (${response.statusCode})');
      } catch (e) {
        lastError = e.toString();
      }
    }

    if (mounted) {
      setState(() {
        _errorMessage = lastError ?? 'Could not load details';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.initialSummary;
    final detail = _invoiceDetail;
    final items = (detail?['items'] as List<dynamic>?) ?? [];

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      builder: (ctx, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFFFFFFF), // off-white sheet background
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              // Top drag handle & close button
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const SizedBox(width: 32),
                    Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF334155)),
                      onPressed: () => Navigator.of(context).pop(),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),

              // Scrollable content
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    // Invoice Summary Card matching Photo 2
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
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
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF5EFEB),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.receipt_outlined,
                                  color: Color(0xFF7C6652),
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tx(summary.invoiceNumber),
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      tx(summary.supplierName),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE6F4EA),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  tx('✓ Confirmed'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF137333),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24, color: Color(0xFFE2E8F0)),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tx('Invoice Date'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    tx(summary.invoiceDate.isNotEmpty
                                        ? summary.invoiceDate
                                        : '—'),
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    tx('Grand Total'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '₹${summary.totalAmount.toStringAsFixed(2)}',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (_needsCheck) ...[
                      const SizedBox(height: 14),
                      Container(
                        key: const Key('stock_not_added'),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: BrandColors.warningBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: BrandColors.warning),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              tx('The stock of this bill was not added yet. Check the bill to add it.'),
                              style: const TextStyle(fontSize: 13, color: BrandColors.ink),
                            ),
                            const SizedBox(height: 10),
                            FilledButton(
                              key: const Key('check_bill_button'),
                              onPressed: _openCheck,
                              child: Text(tx('Check bill and add stock')),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_wasChecked) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          key: const Key('see_checks_button'),
                          onPressed: _openCheck,
                          icon: const Icon(Icons.fact_check_outlined, size: 20),
                          label: Text(tx('See checks and history')),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),

                    // Section Heading: Inward Medicines (N) & FEFO Recorded
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          tx('Inward Medicines (${items.isNotEmpty ? items.length : summary.totalItems})'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            tx('FEFO Recorded'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Medicines Cards
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 36),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: Color(0xFF0B4F3A),
                          ),
                        ),
                      )
                    else if (items.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Center(
                          child: Text(
                            tx(_errorMessage ??
                                'No line items recorded for this invoice.'),
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF64748B),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else
                      for (final item in items) ...[
                        _buildMedicineCard(item as Map<String, dynamic>),
                        const SizedBox(height: 12),
                      ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMedicineCard(Map<String, dynamic> item) {
    final name = item['product_name']?.toString() ??
        item['raw_medicine_name']?.toString() ??
        'Medicine Item';
    final batch = item['batch_number']?.toString() ?? '—';
    final exp = (item['expiry_date']?.toString() ?? '').split('T').first;
    final qty = item['quantity'] ?? item['received_quantity'] ?? 0;
    final free = double.tryParse(item['free_quantity']?.toString() ?? '') ?? 0.0;
    final unit = item['unit']?.toString() ?? 'units';
    final rate = double.tryParse(item['purchase_rate']?.toString() ??
            item['unit_cost_price']?.toString() ??
            '') ??
        0.0;
    final mrp = double.tryParse(item['mrp']?.toString() ?? '') ?? 0.0;
    final lineTotal = double.tryParse(item['line_total']?.toString() ?? '') ??
        (rate > 0 ? (rate * (qty as num).toDouble()) : 0.0);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Medicine Name & Line Price
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  tx(name),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '₹${lineTotal > 0 ? lineTotal.toStringAsFixed(2) : rate.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Batch & Expiry Pills
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  tx('Batch: $batch'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Exp: ${exp.isNotEmpty ? exp : '—'}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Qty, Rate, MRP details (wrap on small phones)
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(
                tx('Qty: $qty $unit'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF334155),
                ),
              ),
              if (free > 0)
                Text(
                  '${tx('Free quantity')}: ${free == free.roundToDouble() ? free.toInt() : free}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF334155),
                  ),
                ),
              Text(
                tx('Rate: ₹${rate.toStringAsFixed(2)}'),
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64748B),
                ),
              ),
              Text(
                'MRP: ₹${mrp.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

