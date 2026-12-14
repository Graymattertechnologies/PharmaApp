import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/app_scaffold.dart';
import '../../../core/ui/app_top_bar.dart';
import '../../../core/ui/bottom_nav_bar.dart';
import '../../../core/ui/scan_selection_sheet.dart';
import '../../dashboard/screens/dashboard_screen.dart';
import '../../catalogue/screens/medicine_list_screen.dart';
import '../../transactions/screens/transactions_hub_screen.dart';
import '../../../screens/settings_screen.dart';
import '../../../l10n/catalog.dart';

/// Main navigation shell preserving tab states per Section 4.1.
/// 5 navigation destinations with central prominent Scan action.
class MainShellScreen extends StatefulWidget {
  final int initialIndex;
  final VoidCallback? onLogout;
  final bool passwordUpdated;
  final bool openScanOnInit;

  const MainShellScreen({
    super.key,
    this.initialIndex = 0,
    this.onLogout,
    this.passwordUpdated = false,
    this.openScanOnInit = false,
  });

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, 3);
    if (widget.openScanOnInit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScanSelectionSheet.show(context);
        }
      });
    }
  }

  void _navigateToTab(int index) {
    setState(() => _currentIndex = index);
  }

  void _openScanSheet() {
    ScanSelectionSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);

    final titles = [
      strings.navHome,
      strings.navMyShop,
      strings.navTransactions,
      strings.navSettings,
    ];

    return AppScaffold(
      appBar: (_currentIndex == 2 || _currentIndex == 3)
          ? null // TransactionsHubScreen and SettingsScreen manage their own top bars
          : AppTopBar(
              title: titles[_currentIndex],
              subtitle: tx('Sri Balaji Medical Store'),
              showLanguageToggle: true,
              automaticallyImplyLeading: false,
            ),
      bottomNavigationBar: BottomNavBar(
        currentIndex: _currentIndex,
        onTap: _navigateToTab,
        onScanTap: _openScanSheet,
      ),
      body: IndexedStack(
        index: _currentIndex,
        children: [
          DashboardScreen(
            onNavigateToPurchasing: () => _navigateToTab(2),
            onNavigateToMedicines: () => _navigateToTab(1),
          ),
          const MedicineListScreen(),
          const TransactionsHubScreen(),
          SettingsScreen(
            embedded: true,
            passwordUpdated: widget.passwordUpdated,
          ),
        ],
      ),
    );
  }
}
