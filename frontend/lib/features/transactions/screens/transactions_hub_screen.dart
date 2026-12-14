import 'package:flutter/material.dart';

import '../../../core/theme/brand_colors.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/ui/app_top_bar.dart';
import '../../purchase_orders/screens/po_list_screen.dart';
import '../../suppliers/screens/supplier_list_screen.dart';
import '../../invoices/screens/inward_bills_register_screen.dart';
import '../../sales/screens/sales_hub_screen.dart';
import '../../../l10n/catalog.dart';

/// TransactionsHubScreen per Section 4.2:
/// Combines Purchasing and Sales into a single Transactions destination
/// with 4 clear sub-sections/tabs:
/// 1. Orders (POListScreen)
/// 2. Suppliers (SupplierListScreen)
/// 3. Inward Bills (InvoiceScanScreen history)
/// 4. Sales Reports (SalesHubScreen history)
class TransactionsHubScreen extends StatefulWidget {
  final int initialTabIndex;
  final bool showTopBar;

  /// False for the Purchases tab: buying only (orders, suppliers, inward
  /// bills). Sales registers live under Home → Sales & Reports.
  final bool includeSalesTab;

  const TransactionsHubScreen({
    super.key,
    this.initialTabIndex = 0,
    this.showTopBar = true,
    this.includeSalesTab = true,
  });

  @override
  State<TransactionsHubScreen> createState() => _TransactionsHubScreenState();
}

class _TransactionsHubScreenState extends State<TransactionsHubScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: widget.includeSalesTab ? 4 : 3,
      vsync: this,
      initialIndex: widget.initialTabIndex,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);

    final tabBarContainer = Container(
      color: AppColors.surface,
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        labelColor: AppColors.matchaDeep,
        unselectedLabelColor: AppColors.inkSoft,
        labelStyle: AppTypography.caption.copyWith(
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: AppTypography.caption,
        indicatorColor: AppColors.matchaDeep,
        indicatorWeight: 3,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: AppColors.outline,
        tabs: [
          Tab(
            icon: const Icon(Icons.shopping_bag_outlined, size: 18),
            text: strings.orders,
          ),
          Tab(
            icon: const Icon(Icons.people_alt_outlined, size: 18),
            text: strings.suppliers,
          ),
          Tab(
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            text: strings.inwardBills,
          ),
          if (widget.includeSalesTab)
            Tab(
              icon: const Icon(Icons.point_of_sale_outlined, size: 18),
              text: strings.salesReports,
            ),
        ],
      ),
    );

    final body = Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(widget.showTopBar ? BrandColors.headerHeight + 58 : 58),
        child: widget.showTopBar
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppTopBar(
                    title: strings.navTransactions,
                    subtitle: tx('Sri Balaji Medical Store'),
                    showLanguageToggle: true,
                    automaticallyImplyLeading: false,
                  ),
                  tabBarContainer,
                ],
              )
            : tabBarContainer,
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          const POListScreen(),
          const SupplierListScreen(),
          const InwardBillsRegisterScreen(),
          if (widget.includeSalesTab) const SalesHubScreen(),
        ],
      ),
    );

    return body;
  }
}
