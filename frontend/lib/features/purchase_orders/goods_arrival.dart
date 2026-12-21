import 'package:flutter/material.dart';

import '../../core/localization/app_localizations.dart';
import '../../core/models/purchase_order.dart';
import '../../core/ui/confirm_sheet.dart';
import '../../l10n/catalog.dart';
import 'screens/goods_receipt_flow_screen.dart';

/// Button that opens the check-in of a delivery.
const String goodsArrivedLabel = 'Goods arrived – check in';

/// What an order with the supplier is waiting for, or null when it is not.
String? awaitingDeliveryText(PurchaseOrder po) {
  if (po.status == POStatus.partiallyReceived) {
    return tx('Awaiting remaining deliveries');
  }
  if (po.status != POStatus.sent) return null;
  final d = po.expectedDeliveryDate;
  return d == null
      ? tx('Awaiting delivery')
      : tx('Awaiting delivery, expected ${d.day}/${d.month}/${d.year}');
}

/// True while the first delivery is not due yet.
bool isBeforeExpectedDelivery(PurchaseOrder po, {DateTime? now}) {
  final due = po.expectedDeliveryDate;
  if (due == null || po.status != POStatus.sent) return false;
  final today = now ?? DateTime.now();
  return DateTime(today.year, today.month, today.day)
      .isBefore(DateTime(due.year, due.month, due.day));
}

/// Opens the check-in, first asking whether the goods are really here when
/// the delivery is not due yet.
Future<void> openGoodsArrival(BuildContext context, PurchaseOrder po) async {
  if (isBeforeExpectedDelivery(po)) {
    final d = po.expectedDeliveryDate!;
    final arrived = await ConfirmSheet.show(
      context,
      title: tx('Has the delivery actually arrived?'),
      message: tx(
        'This order is expected on ${d.day}/${d.month}/${d.year}. Check it in only when the goods are at your shop.',
      ),
      confirmLabel: tx('Yes, goods are here'),
      cancelLabel: AppStrings.of(context).cancel,
    );
    if (arrived != true || !context.mounted) return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => GoodsReceiptFlowScreen(purchaseOrder: po),
    ),
  );
}
