import 'package:flutter/material.dart';
import 'package:pharmacy_app/app_config.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

import 'customer_order_scope.dart';
import 'data/special_orders_api.dart';
import 'screens/special_orders_list_screen.dart';
import 'theme.dart';

export 'customer_order_scope.dart' show CustomerOrderScope, WhatsAppOpener;
export 'screens/create_special_order_screen.dart' show CreateSpecialOrderScreen;
export 'screens/special_order_detail_screen.dart' show SpecialOrderDetailScreen;
export 'screens/special_orders_list_screen.dart' show SpecialOrdersListScreen;

/// Entry point for the Customer Order Notification module, like the other
/// `lib/modules/<module>/module.dart` wrappers. Needs the app's `AppScope`
/// above it (it is, for every route in `main.dart`).
///
/// Route to add in `main.dart`: `'/customer-orders': (_) => const CustomerOrderNotificationsScreen()`.
class CustomerOrderNotificationsScreen extends StatefulWidget {
  const CustomerOrderNotificationsScreen({super.key});

  @override
  State<CustomerOrderNotificationsScreen> createState() => _CustomerOrderNotificationsScreenState();
}

class _CustomerOrderNotificationsScreenState extends State<CustomerOrderNotificationsScreen> {
  SpecialOrdersApi? _orders;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Built once from the app's Group 3 client (same base URL and X-* headers).
    _orders ??= SpecialOrdersApi.fromApiClient(AppScope.of(context).api);
  }

  @override
  Widget build(BuildContext context) => CustomerOrderScope(
    orders: _orders!,
    storeId: AppConfig.storeId,
    openWhatsApp: openUdhaarWhatsAppReminder,
    child: const OrderThemed(child: SpecialOrdersListScreen()),
  );
}
