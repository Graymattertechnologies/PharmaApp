import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/theme/brand_colors.dart';
import '../screens/bills/bills_screen.dart';
import '../utils/money.dart';
import '../l10n/catalog.dart';

/// Home's billing card: the counter's most used action, first on the page.
///
/// A big "New bill" button, today's sales / collected / still due, and one
/// tap to every bill. "To collect" opens the bills that still have money due.
class BillingCard extends StatefulWidget {
  const BillingCard({super.key});

  @override
  State<BillingCard> createState() => BillingCardState();
}

class BillingCardState extends State<BillingCard> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  Map<String, dynamic>? _today;

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Refreshes today's numbers (Home calls this on pull-to-refresh).
  Future<void> reload() async {
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/bills').replace(queryParameters: {
              'date': _BillsScreenDates.today(),
              'limit': '1',
            }),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200 || !mounted) return;
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      setState(() => _today = (data['totals'] as Map?)?.cast<String, dynamic>());
    } catch (error) {
      debugPrint('Could not load today\'s bills: $error');
    }
  }

  Future<void> _open(String route, {String? status}) async {
    if (status != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => BillsScreen(initialStatus: status)),
      );
    } else {
      await Navigator.of(context).pushNamed(route);
    }
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext context) {
    num value(String key) => (_today?[key] as num?) ?? 0;
    final count = value('count').toInt();
    return Container(
      key: const Key('home_billing'),
      decoration: BoxDecoration(
        color: BrandColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BrandColors.outline),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: BrandColors.header.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.point_of_sale_rounded, color: BrandColors.header),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx('Billing'),
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tx(_today == null
                          ? 'Sell to a customer and print the bill'
                          : count == 0
                              ? 'No bills yet today'
                              : '$count bill${count == 1 ? '' : 's'} today'),
                      style: const TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _glance('Sales today', rupees(value('sales'), paise: false), null),
              const SizedBox(width: 8),
              _glance('Collected', rupees(value('collected'), paise: false), null),
              const SizedBox(width: 8),
              _glance(
                'To collect',
                rupees(value('due'), paise: false),
                value('due') > 0 ? () => _open('/bills', status: 'CREDIT,PARTIAL') : null,
                warn: value('due') > 0,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    key: const Key('home_new_bill'),
                    onPressed: () => _open('/new-bill'),
                    style: FilledButton.styleFrom(
                      backgroundColor: BrandColors.header,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(
                      tx('New bill'),
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    key: const Key('home_all_bills'),
                    onPressed: () => _open('/bills'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BrandColors.header,
                      side: const BorderSide(color: Color(0xFFB9CEC4)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.receipt_long_outlined, size: 20),
                    label: Text(tx('All bills'), style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _glance(String label, String value, VoidCallback? onTap, {bool warn = false}) =>
      Expanded(
        child: Material(
          color: warn ? BrandColors.warningBg : const Color(0xFFF4F7F5),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      tx(value),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: warn ? BrandColors.warningFg : BrandColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tx(label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.black54),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

abstract final class _BillsScreenDates {
  static String today() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)}';
  }
}
