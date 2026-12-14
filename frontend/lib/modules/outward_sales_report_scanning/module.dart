import 'package:flutter/material.dart';

import 'screens/sales_hub_screen.dart';
import '../../l10n/catalog.dart';

export 'outward_sales_report_scanning.dart';

class OutwardSalesReportScanningScreen extends StatelessWidget {
  const OutwardSalesReportScanningScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Navigator.of(context).canPop()) {
      return const SalesHubScreen();
    }
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B4F3A),
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: tx('Back'),
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          tx('Outward Sales Scanning'),
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
      body: const SalesHubScreen(),
    );
  }
}
