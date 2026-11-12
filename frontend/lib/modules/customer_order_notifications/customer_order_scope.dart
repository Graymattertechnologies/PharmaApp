import 'package:flutter/material.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

import 'data/special_orders_api.dart';
import 'l10n/customer_order_strings.dart';
import 'theme.dart';

typedef WhatsAppOpener = Future<WhatsAppOpenResult> Function(String? phone, String message);

/// Dependencies for this module's screens.
///
/// The app's `AppScope` (Group 3 `ApiClient` + `AppStrings`) is used for
/// customers and shared labels; this scope adds the special-orders API, the
/// store id and the WhatsApp opener (replaceable in tests).
class CustomerOrderScope extends InheritedWidget {
  const CustomerOrderScope({
    super.key,
    required this.orders,
    required this.storeId,
    required this.openWhatsApp,
    required super.child,
  });

  final SpecialOrdersApi orders;
  final String storeId;
  final WhatsAppOpener openWhatsApp;

  static CustomerOrderScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<CustomerOrderScope>();
    assert(scope != null, 'CustomerOrderScope not found in widget tree');
    return scope!;
  }

  @override
  bool updateShouldNotify(CustomerOrderScope oldWidget) =>
      oldWidget.orders != orders || oldWidget.storeId != storeId;
}

/// Shortcuts used by every screen.
extension CustomerOrderContext on BuildContext {
  CustomerOrderScope get orderScope => CustomerOrderScope.of(this);
  ApiClient get appApi => AppScope.of(this).api;
  AppStrings get appStrings => AppScope.of(this).strings;
  CustomerOrderStrings get orderStrings => CustomerOrderStrings(AppScope.of(this).strings.language);
}

/// Pushes a module screen, carrying this module's scope and theme into the new
/// route (routes are built under the app Navigator, above this module's widgets).
Future<T?> pushOrderScreen<T>(BuildContext context, Widget screen) {
  final scope = CustomerOrderScope.of(context);
  return Navigator.of(context).push<T>(
    MaterialPageRoute(
      builder: (_) => CustomerOrderScope(
        orders: scope.orders,
        storeId: scope.storeId,
        openWhatsApp: scope.openWhatsApp,
        child: OrderThemed(child: screen),
      ),
    ),
  );
}
