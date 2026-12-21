import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../../modules/catalogue_search_units/module.dart';
import '../../modules/suppliers_purchase_orders/module.dart';
import '../../modules/purchase_invoice_scanning/module.dart';
import '../../modules/outward_sales_report_scanning/module.dart';
import '../../modules/customers_refills_prescriptions/module.dart';
import '../../modules/udhaar_credit_payments/module.dart';
import '../../modules/whatsapp_notifications/module.dart';
import '../../screens/sync_status_screen.dart';
import '../../widgets/shop_in_use.dart';
import '../../screens/expiry_dashboard_screen.dart';
import '../../screens/low_stock_screen.dart';
import '../../screens/reconciliation_screen.dart';
import '../../screens/sales_report_screen.dart';
import '../../screens/prescriptions_screen.dart';
import '../../screens/new_bill_screen.dart';
import '../../api_session.dart';
import '../../main.dart' show Module5InventoryScreen;
import '../../l10n/catalog.dart';

class ModuleDrawer extends StatelessWidget {
  final int activeModuleNumber;

  const ModuleDrawer({super.key, this.activeModuleNumber = 0});

  @override
  Widget build(BuildContext context) {
    final role = ApiSession.user['role']?.toString() ?? '';

    return Drawer(
      backgroundColor: Colors.white,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              color: AppTheme.primaryTeal,
              child: Row(
                children: [
                  Icon(Icons.local_pharmacy, color: Colors.white, size: 32),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx('Pharmacy Store'),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          tx('All 12 Modules Navigation'),
                          style: TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Text(
                      tx('ALL PHARMACY MODULES'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppTheme.primaryTealDark,
                      ),
                    ),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 1,
                    title: tx('Dashboard & Store Setup'),
                    member: 'M1 • Auth, Shops & Profile',
                    icon: Icons.admin_panel_settings_outlined,
                    isActive: activeModuleNumber == 1,
                    onTap: () {
                      Navigator.of(context).pushNamedAndRemoveUntil('/dashboard', (_) => false);
                    },
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 2,
                    title: tx('Catalogue, Search & Units'),
                    member: 'M2 • Medicine Catalogue & Packs',
                    icon: Icons.search_rounded,
                    isActive: activeModuleNumber == 2,
                    onTap: () {
                      if (activeModuleNumber == 2) {
                        Navigator.of(context).pop();
                      } else {
                        _navigateTo(context, const CatalogueModuleScreen());
                      }
                    },
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 3,
                    title: tx('Suppliers & Purchase Orders'),
                    member: 'M3 • Vendors, POs & Receipts',
                    icon: Icons.local_shipping_outlined,
                    isActive: activeModuleNumber == 3,
                    onTap: () => _navigateTo(context, const SuppliersPurchaseOrdersScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 4,
                    title: tx('Purchase Invoice Scanning (OCR)'),
                    member: 'M4 • Inward Bill Upload & Review',
                    icon: Icons.document_scanner_outlined,
                    isActive: activeModuleNumber == 4,
                    onTap: () => _navigateTo(context, const PurchaseInvoiceScanningScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 5,
                    title: tx('Inventory, Batches & Stock Ledger'),
                    member: 'M5 • Batches & Stock Movements',
                    icon: Icons.inventory_2_rounded,
                    isActive: activeModuleNumber == 5,
                    onTap: () {
                      if (activeModuleNumber == 5) {
                        Navigator.of(context).pop();
                      } else {
                        _navigateTo(context, const Module5InventoryScreen());
                      }
                    },
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 6,
                    title: tx('Expiry Alerts'),
                    member: 'M6 • Near-Expiry Batch Tracking',
                    icon: Icons.event_busy_rounded,
                    isActive: activeModuleNumber == 6,
                    onTap: () => _navigateTo(context, const ExpiryDashboardScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 6,
                    title: tx('Low Stock & Reconciliation'),
                    member: 'M6 • Thresholds & Stock Audits',
                    icon: Icons.warning_amber_rounded,
                    isActive: false,
                    onTap: () => _navigateTo(context, const LowStockScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 6,
                    title: tx('Stock Reconciliation Counts'),
                    member: 'M6 • Physical Audit Sessions',
                    icon: Icons.fact_check_outlined,
                    isActive: false,
                    onTap: () => _navigateTo(context, const ReconciliationScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 7,
                    title: tx('Outward Sales Scanning (OCR)'),
                    member: 'M7 • Sales Register & Stock Out',
                    icon: Icons.point_of_sale_rounded,
                    isActive: activeModuleNumber == 7,
                    onTap: () => _navigateTo(context, const OutwardSalesReportScanningScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 7,
                    title: tx('Create Customer Bill'),
                    member: 'M7 • Fast POS Billing',
                    icon: Icons.receipt_rounded,
                    isActive: false,
                    onTap: () => _navigateTo(context, const NewBillScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 8,
                    title: tx('Customers & Refills'),
                    member: 'M8 • Patient Profiles & Refills',
                    icon: Icons.people_outline_rounded,
                    isActive: activeModuleNumber == 8,
                    onTap: () => _navigateTo(context, const CustomersRefillsPrescriptionsScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 8,
                    title: tx('Prescriptions Register'),
                    member: 'M8 • Prescription Tracking',
                    icon: Icons.medical_services_outlined,
                    isActive: false,
                    onTap: () => _navigateTo(
                      context,
                      // Built after the shop is picked, so it gets that shop.
                      Builder(
                        builder: (_) => PrescriptionsScreen(
                          userRole: role,
                          shopId: ApiSession.user['ownerStoreId']?.toString(),
                        ),
                      ),
                    ),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 9,
                    title: tx('Udhaar / Credit & Payments'),
                    member: 'M9 • Customer Credit Ledger',
                    icon: Icons.account_balance_wallet_outlined,
                    isActive: activeModuleNumber == 9,
                    onTap: () => _navigateTo(context, const UdhaarCreditPaymentsScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 10,
                    title: tx('WhatsApp & Notifications'),
                    member: 'M10 • Reminders & Alerts',
                    icon: Icons.chat_bubble_outline_rounded,
                    isActive: activeModuleNumber == 10,
                    onTap: () => _navigateTo(context, const WhatsappNotificationsScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 11,
                    title: tx('Sales & Today Reports'),
                    member: 'M11 • Daily KPIs & Revenue',
                    icon: Icons.analytics_outlined,
                    isActive: activeModuleNumber == 11,
                    onTap: () => _navigateTo(context, const SalesReportScreen()),
                  ),
                  _buildModuleItem(
                    context: context,
                    moduleNumber: 12,
                    title: tx('Offline Sync & Reliability'),
                    member: 'M12 • Outbox Sync & Health',
                    icon: Icons.sync_rounded,
                    isActive: activeModuleNumber == 12,
                    onTap: () => _navigateTo(context, const SyncStatusScreen()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Every module below works on one shop, so a Super Admin picks it first.
  Future<void> _navigateTo(BuildContext context, Widget screen) async {
    final navigator = Navigator.of(context);
    if (!await ensureShopOpen(context)) return;
    navigator.pop(); // Close drawer
    navigator.push(MaterialPageRoute(builder: (_) => screen));
  }

  Widget _buildModuleItem({
    required BuildContext context,
    required int moduleNumber,
    required String title,
    required String member,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: isActive ? AppTheme.tealSurface.withValues(alpha: 0.5) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListTile(
        leading: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: isActive ? AppTheme.primaryTeal : AppTheme.slateBorder.withValues(alpha: 0.5),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 16,
            color: isActive ? Colors.white : AppTheme.slateMuted,
          ),
        ),
        title: Text(
          'M$moduleNumber: $title',
          style: TextStyle(
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            color: isActive ? AppTheme.primaryTealDark : AppTheme.slateDark,
          ),
        ),
        subtitle: Text(
          tx(member),
          style: TextStyle(
            fontSize: 10,
            color: isActive ? AppTheme.primaryTeal : AppTheme.slateMuted,
          ),
        ),
        trailing: isActive
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.primaryTeal,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'ACTIVE',
                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              )
            : null,
        onTap: onTap,
        dense: true,
      ),
    );
  }
}
