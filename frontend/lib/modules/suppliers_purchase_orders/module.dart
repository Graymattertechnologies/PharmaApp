import 'package:flutter/material.dart';

import '../../features/transactions/screens/transactions_hub_screen.dart';
import '../../widgets/app_shell.dart';

export '../../features/dashboard/screens/purchases_screen.dart';
export 'models/goods_receipt.dart';
export 'models/purchase_order.dart';
export 'models/supplier.dart';
export 'providers/supplier_po_provider.dart';
export 'screens/create_po_screen.dart';
export 'screens/goods_receipt_flow_screen.dart';
export 'screens/order_tracking_timeline_screen.dart';
export 'screens/po_detail_screen.dart';
export 'screens/po_list_screen.dart';
export 'screens/supplier_detail_screen.dart';
export 'screens/supplier_form_screen.dart';
export 'screens/supplier_list_screen.dart';
export 'services/supplier_po_service.dart';
export 'widgets/add_item_dialog.dart';
export 'widgets/po_line_item_card.dart';
export 'widgets/po_status_badge.dart';
export 'widgets/supplier_picker_sheet.dart';

class SuppliersPurchaseOrdersScreen extends StatelessWidget {
  const SuppliersPurchaseOrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppShell(
      selectedTab: AppTab.purchases,
      body: TransactionsHubScreen(showTopBar: false),
    );
  }
}
