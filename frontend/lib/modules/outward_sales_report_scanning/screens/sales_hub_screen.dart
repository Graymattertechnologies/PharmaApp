import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/api/models.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/app_config.dart';
import 'package:pharmacy_app/core/theme/colors.dart';
import 'package:pharmacy_app/core/theme/text_styles.dart';
import 'package:pharmacy_app/core/localization/app_localizations.dart';
import 'package:pharmacy_app/core/ui/status_chip.dart';
import '../models/sales_report.dart';
import '../services/mock_sales_ocr_adapter.dart';
import 'sales_report_scan_screen.dart';
import 'sales_report_detail_screen.dart';
import '../../../l10n/catalog.dart';

/// Screen 5: SALES HUB & REPORT HISTORY SCREEN per Section 9.
/// Displays previously imported reports with search, status filtering,
/// duplicate awareness, resume review action, and tap-to-view detail.
class SalesHubScreen extends StatefulWidget {
  const SalesHubScreen({super.key});

  @override
  State<SalesHubScreen> createState() => _SalesHubScreenState();
}

class _SalesHubScreenState extends State<SalesHubScreen> {
  final MockSalesOcrAdapter _ocrAdapter = MockSalesOcrAdapter();
  String _searchQuery = '';
  SalesReportStatus? _statusFilter;
  double _udhaarCollected = 0;
  double _totalPaid = 0;
  double _udhaarOutstanding = 0;
  List<Map<String, dynamic>> _udhaarPayments = const [];

  @override
  void initState() {
    super.initState();
    _ocrAdapter.addListener(_onAdapterUpdated);
    _ocrAdapter.syncReportsFromBackend();
    _loadUdhaarCollections();
  }

  Future<void> _loadUdhaarCollections() async {
    try {
      final ownerStoreId = (ApiSession.user['ownerStoreId'] ??
              ApiSession.user['storeId'] ??
              '')
          .toString()
          .trim();
      final candidateStores = <String>{
        if (AppConfig.storeId.trim().isNotEmpty) AppConfig.storeId.trim(),
        if (ownerStoreId.isNotEmpty) ownerStoreId,
        's1',
      }.toList(growable: false);

      final api = ApiClient(
        baseUrl: AppConfig.baseUrl,
        headers: {
          ...ApiSession.headers,
          'X-User-Id': AppConfig.userId,
          'X-Store-Id': AppConfig.storeId,
          'X-Store-Role': AppConfig.storeRole,
          'X-Store-Name': AppConfig.storeName,
        },
      );

      final paymentListsFuture = Future.wait(
        candidateStores.map(
          (sid) => api
              .listCollectionHistory(sid)
              .catchError((_) => const <Map<String, dynamic>>[]),
        ),
      );
      final udhaarListsFuture = Future.wait(
        candidateStores.map(
          (sid) => api.listUdhaar(sid).catchError(
                (_) => const UdhaarListResult(
                  items: [],
                  totalOutstanding: 0,
                  customerCount: 0,
                  overdueCount: 0,
                  overdueAfterDays: 30,
                ),
              ),
        ),
      );

      final baseOrigin = AppConfig.baseUrl.replaceFirst(RegExp(r'/api(/v1)?$'), '');
      final isOwner = ApiSession.user['role'] == 'SHOP_OWNER';
      final reportUri = Uri.parse('$baseOrigin/api/reports/overview').replace(
        queryParameters: isOwner ? null : {'storeId': AppConfig.storeId},
      );
      final reportFuture = http
          .get(
            reportUri,
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8))
          .catchError((_) => http.Response('', 500));

      final results = await Future.wait([
        paymentListsFuture,
        udhaarListsFuture,
        reportFuture,
      ]);
      final paymentLists = results[0] as List<List<Map<String, dynamic>>>;
      final udhaarLists = results[1] as List<UdhaarListResult>;
      final reportRes = results[2] as http.Response;

      final seenPaymentKeys = <String>{};
      final mergedPayments = <Map<String, dynamic>>[];
      for (final list in paymentLists) {
        for (final p in list) {
          final key = (p['id'] ??
                  '${p['customer_id']}_${p['date']}_${p['amount']}_${p['created_at']}')
              .toString();
          if (seenPaymentKeys.add(key)) {
            mergedPayments.add(p);
          }
        }
      }

      final seenCustomers = <String>{};
      double dbOutstanding = 0;
      for (final res in udhaarLists) {
        for (final item in res.items) {
          if (seenCustomers.add(item.customerId)) {
            dbOutstanding += item.outstandingBalance;
          }
        }
      }

      final paymentsSum = mergedPayments.fold<double>(
        0,
        (s, p) => s + ((p['amount'] as num?)?.toDouble() ?? 0),
      );

      double collected = paymentsSum;
      double totalPaid = paymentsSum;
      double outstanding = dbOutstanding;
      if (reportRes.statusCode == 200) {
        final data = jsonDecode(reportRes.body) as Map<String, dynamic>;
        final sales = data['sales'] as Map<String, dynamic>? ?? {};
        final customers = data['customers'] as Map<String, dynamic>? ?? {};
        final reportCollected = (sales['udhaarCollected'] as num?)?.toDouble() ?? 0;
        final reportPaid = (sales['paid'] as num?)?.toDouble() ?? 0;
        final reportOutstanding =
            (customers['outstanding'] as num?)?.toDouble() ?? 0;
        final billSalesOnly = math.max<double>(0, reportPaid - reportCollected);
        collected = math.max(reportCollected, paymentsSum);
        totalPaid = billSalesOnly + collected;
        outstanding = math.max(reportOutstanding, dbOutstanding);
      }
      if (mounted) {
        setState(() {
          _udhaarPayments = mergedPayments;
          _udhaarCollected = collected;
          _totalPaid = totalPaid;
          _udhaarOutstanding = outstanding;
        });
      }
    } catch (_) {
      // Keep UI responsive even if Udhaar fetch fails
    }
  }

  @override
  void dispose() {
    _ocrAdapter.removeListener(_onAdapterUpdated);
    super.dispose();
  }

  void _onAdapterUpdated() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final history = _ocrAdapter.history;

    // Filter list
    final filtered = history.where((r) {
      if (_statusFilter != null && r.status != _statusFilter) return false;
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final matchRef = r.reportReference.toLowerCase().contains(q);
        final matchAuth = r.authorizer.toLowerCase().contains(q);
        final matchFile = r.selectedFileName.toLowerCase().contains(q);
        if (!matchRef && !matchAuth && !matchFile) return false;
      }
      return true;
    }).toList();

    final postedCount = history
        .where((r) => r.status == SalesReportStatus.posted)
        .length;
    final totalUnitsDeducted = history
        .where((r) => r.status == SalesReportStatus.posted)
        .fold<int>(0, (sum, r) => sum + r.totalLooseUnitsDeducted);

    final filteredPayments = _udhaarPayments.where((p) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final cname = (p['customer_name'] ?? '').toString().toLowerCase();
      final note = (p['note'] ?? '').toString().toLowerCase();
      final mode = (p['payment_mode'] ?? '').toString().toLowerCase();
      return cname.contains(q) || note.contains(q) || mode.contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            _ocrAdapter.syncReportsFromBackend(),
            _loadUdhaarCollections(),
          ]);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
          children: [
            // Compact Rule G4 Notice
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.chai.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.chai.withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.verified_user_outlined,
                      color: AppColors.carob, size: 15),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx('Rule G4: Scanning proposes, staff verifies. Stock deducts only upon explicit confirmation.'),
                      style: AppTypography.caption.copyWith(
                        color: AppColors.carob,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Top Metric Cards Row
            Row(
              children: [
                _buildMetricCard(
                  title: '$postedCount',
                  subtitle: tx('Posted'),
                  icon: Icons.check_circle_outline_rounded,
                  accentColor: AppColors.matchaDeep,
                ),
                const SizedBox(width: 6),
                _buildMetricCard(
                  title: '${history.length - postedCount}',
                  subtitle: tx('Pending'),
                  icon: Icons.schedule_rounded,
                  accentColor: AppColors.carob,
                ),
                const SizedBox(width: 6),
                _buildMetricCard(
                  title: '$totalUnitsDeducted',
                  subtitle: tx('Units Sold'),
                  icon: Icons.medication_outlined,
                  accentColor: AppColors.matchaDeep,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                _buildMetricCard(
                  title: '₹${_udhaarCollected.toStringAsFixed(0)}',
                  subtitle: tx('Udhaar Paid'),
                  icon: Icons.account_balance_wallet_outlined,
                  accentColor: AppColors.matchaDeep,
                ),
                const SizedBox(width: 6),
                _buildMetricCard(
                  title: '₹${_totalPaid.toStringAsFixed(0)}',
                  subtitle: tx('Total Paid'),
                  icon: Icons.payments_outlined,
                  accentColor: AppColors.matchaDeep,
                ),
                const SizedBox(width: 6),
                _buildMetricCard(
                  title: '₹${_udhaarOutstanding.toStringAsFixed(0)}',
                  subtitle: tx('Udhaar Due'),
                  icon: Icons.handshake_outlined,
                  accentColor: AppColors.carob,
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Search Bar & Scan Button
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.outline),
                    ),
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: tx('Search report reference, authorizer...'),
                        hintStyle: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                        prefixIcon: Icon(Icons.search_rounded, size: 18, color: AppColors.inkSoft),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                      onChanged: (val) {
                        setState(() => _searchQuery = val.trim());
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.matchaDeep,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    minimumSize: const Size(0, 40),
                  ),
                  icon: const Icon(Icons.document_scanner_rounded, size: 16),
                  label: Text(
                    tx('+ Scan'),
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SalesReportScanScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Filter Chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterChip(
                    tx('All (${history.length})'),
                    _statusFilter == null,
                    () => setState(() => _statusFilter = null),
                  ),
                  _buildFilterChip(
                    tx('Posted ($postedCount)'),
                    _statusFilter == SalesReportStatus.posted,
                    () => setState(() => _statusFilter = SalesReportStatus.posted),
                  ),
                  _buildFilterChip(
                    'Pending Review',
                    _statusFilter == SalesReportStatus.pendingReview,
                    () => setState(() => _statusFilter = SalesReportStatus.pendingReview),
                  ),
                  _buildFilterChip(
                    'Drafts',
                    _statusFilter == SalesReportStatus.draft,
                    () => setState(() => _statusFilter = SalesReportStatus.draft),
                  ),
                  if (_statusFilter != null || _searchQuery.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _statusFilter = null;
                          _searchQuery = '';
                        });
                      },
                      child: Text(
                        tx(strings.clearFilters),
                        style: const TextStyle(fontSize: 11, color: AppColors.matchaDeep),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Udhaar Payments & Sales Reports History
            if (filtered.isEmpty && filteredPayments.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 42,
                        color: AppColors.inkSoft,
                      ),
                      SizedBox(height: 10),
                      Text(
                        tx('No sales reports match your search or filters.'),
                        style: AppTypography.bodyStrong,
                        textAlign: TextAlign.center,
                      ),
                      SizedBox(height: 4),
                      Text(
                        tx('Pull down to refresh or register a new counter sale.'),
                        style: AppTypography.caption,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              if (filteredPayments.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    tx('Udhaar Payments Received (${filteredPayments.length})'),
                    style: AppTypography.bodyStrong.copyWith(fontSize: 13),
                  ),
                ),
                ...filteredPayments.map((p) {
                  final amount = (p['amount'] as num?)?.toDouble() ?? 0;
                  final isFull = p['payment_kind'] == 'FULL_PAYMENT';
                  final mode = (p['payment_mode'] ?? 'cash').toString().toUpperCase();
                  final dateStr = (p['date'] ?? '').toString();
                  final cname = (p['customer_name'] ?? p['customer_id'] ?? 'Customer').toString();
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.payments_outlined,
                        color: isFull ? AppColors.matchaDeep : AppColors.carob,
                      ),
                      title: Text(
                        '$cname · ₹${amount.toStringAsFixed(2)}',
                        style: AppTypography.bodyStrong.copyWith(fontSize: 13),
                      ),
                      subtitle: Text(
                        '$dateStr · $mode · ${isFull ? 'Full Payment' : 'Part Payment'}',
                        style: AppTypography.caption,
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
              ],
              for (final report in filtered) _buildReportHistoryCard(report),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accentColor,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.outline),
        ),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: accentColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: accentColor, size: 14),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx(title),
                    style: AppTypography.tabularNumbers.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppColors.carob,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    tx(subtitle),
                    style: AppTypography.caption.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkSoft,
                      height: 1.15,
                    ),
                    maxLines: 2,
                    softWrap: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String label, bool isSelected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(tx(label)),
        selected: isSelected,
        onSelected: (_) => onTap(),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        selectedColor: AppColors.matcha.withOpacity(0.35),
        checkmarkColor: AppColors.matchaDeep,
        labelStyle: TextStyle(
          fontSize: 11,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? AppColors.matchaDeep : AppColors.inkSoft,
        ),
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isSelected ? AppColors.matchaDeep : AppColors.outline,
          ),
        ),
      ),
    );
  }

  Widget _buildReportHistoryCard(SalesReport report) {
    final bool isPosted = report.status == SalesReportStatus.posted;
    final int units = report.totalLooseUnitsDeducted;
    final dateStr =
        '${report.reportDate.day.toString().padLeft(2, '0')}/${report.reportDate.month.toString().padLeft(2, '0')}/${report.reportDate.year}';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.outline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (isPosted) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SalesReportDetailScreen(report: report),
              ),
            );
          } else {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SalesReportScanScreen(initialDraft: report),
              ),
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Row: Type Pill + Reference + Date + Status
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: report.isCounterSale
                          ? AppColors.matchaDeep.withOpacity(0.12)
                          : AppColors.chai.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      tx(report.isCounterSale ? 'Counter Sale' : 'Register Scan'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: report.isCounterSale ? AppColors.matchaDeep : AppColors.carob,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      tx(report.reportReference),
                      style: AppTypography.bodyStrong.copyWith(
                        color: AppColors.carob,
                        fontSize: 11.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    tx(dateStr),
                    style: AppTypography.caption.copyWith(fontSize: 10.5),
                  ),
                  const SizedBox(width: 6),
                  StatusChip(
                    status: isPosted
                        ? StatusType.posted
                        : (report.status == SalesReportStatus.rejected
                              ? StatusType.inactive
                              : StatusType.pending),
                    customLabel: report.status.label,
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Middle Row: Line summary & Operator
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx('${report.lines.length} items • $units units deducted'),
                      style: AppTypography.bodyStrong.copyWith(fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'By: ${report.authorizer}',
                    style: AppTypography.caption.copyWith(
                      color: AppColors.inkSoft,
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),

              // Only show manual match warning if the report is actually UNRESOLVED and NOT posted
              if (report.unresolvedLinesCount > 0 && !isPosted) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.dangerBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    tx('${report.unresolvedLinesCount} item(s) require manual match'),
                    style: AppTypography.caption.copyWith(
                      color: AppColors.dangerFg,
                      fontWeight: FontWeight.w700,
                      fontSize: 10.5,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 8),
              const Divider(height: 1, color: AppColors.outline),
              const SizedBox(height: 8),

              // Bottom Row: Txn Reference & View Details action
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          isPosted ? Icons.check_circle_rounded : Icons.pending_outlined,
                          size: 13,
                          color: isPosted ? AppColors.matchaDeep : AppColors.inkSoft,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            tx(isPosted
                                ? (report.transactionReference != null
                                    ? tx('Txn: ${report.transactionReference}')
                                    : 'Stock Deducted • Posted')
                                : 'Draft (No stock deducted yet)'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: isPosted ? FontWeight.w700 : FontWeight.w500,
                              color: isPosted ? AppColors.matchaDeep : AppColors.inkSoft,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tx(isPosted ? 'View Details' : 'Resume Review'),
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AppColors.matchaDeep,
                          fontSize: 11,
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 14,
                        color: AppColors.matchaDeep,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
