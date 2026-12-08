import 'package:flutter/material.dart';

import '../../widgets/app_shell.dart';
import 'hub_widgets.dart';

/// Opened from Home: today's sales, scanned end-of-day registers and reports.
class SalesReportsHubScreen extends StatelessWidget {
  const SalesReportsHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void open(String route) => Navigator.of(context).pushNamed(route);
    return AppShell(
      selectedTab: AppTab.home,
      showBack: true,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const HubHeading(
            title: 'Sales & Reports',
            subtitle: 'How much you sold and where the money went',
          ),
          HubTile(
            key: const Key('sales_today'),
            icon: Icons.receipt_long_rounded,
            title: "Today's sales",
            subtitle: 'Bills, cash, online and udhaar collected today',
            color: const Color(0xFF0B4F3A),
            onTap: () => open('/sales-report'),
          ),
          HubTile(
            key: const Key('sales_registers'),
            icon: Icons.point_of_sale_rounded,
            title: 'Sales registers',
            subtitle: 'Scanned end-of-day sales registers',
            color: const Color(0xFFB45309),
            onTap: () => open('/outward-sales'),
          ),
          HubTile(
            key: const Key('sales_reports'),
            icon: Icons.analytics_outlined,
            title: 'Business reports',
            subtitle: 'Sales, purchase and stock summaries',
            color: const Color(0xFF1D4ED8),
            onTap: () => open('/today-dashboard'),
          ),
        ],
      ),
    );
  }
}
