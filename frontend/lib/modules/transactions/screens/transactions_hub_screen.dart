import 'package:flutter/material.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../../../core/localization/app_localizations.dart';
import '../../suppliers_purchase_orders/screens/po_list_screen.dart';
import '../../suppliers_purchase_orders/screens/supplier_list_screen.dart';

class TransactionsHubScreen extends StatefulWidget {
  final int initialTabIndex;

  const TransactionsHubScreen({super.key, this.initialTabIndex = 0});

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
      length: 4,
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

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(48),
        child: Container(
          color: AppColors.surface,
          child: SafeArea(
            bottom: false,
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
                Tab(
                  icon: const Icon(Icons.point_of_sale_outlined, size: 18),
                  text: strings.salesReports,
                ),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          const POListScreen(),
          const SupplierListScreen(),
          _buildInactiveFeaturePlaceholder(
            title: 'Inward Bills Scanning',
            subtitle: 'This feature is managed in the Inward Invoice module. Kept visually for layout integrity.',
            icon: Icons.receipt_long_outlined,
          ),
          _buildInactiveFeaturePlaceholder(
            title: 'Outward Sales Reports',
            subtitle: 'This feature is managed in Module 8. Kept visually for layout integrity.',
            icon: Icons.point_of_sale_outlined,
          ),
        ],
      ),
    );
  }

  Widget _buildInactiveFeaturePlaceholder({
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.outline.withValues(alpha: 0.3),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 32, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 16),
            Text(title, style: AppTypography.screenTitle.copyWith(fontSize: 18)),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: AppTypography.caption.copyWith(color: AppColors.inkSoft, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

