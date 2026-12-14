import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';

import '../../../api/api_client.dart';
import '../../../api/models.dart';
import '../../../app_config.dart';
import '../../../app_scope.dart';
import '../../../reminders/reminder_helpers.dart';
import '../../../screens/customer_profile_screen.dart';

class ReminderNotificationActions {
  const ReminderNotificationActions._();

  static Future<void> retry(BuildContext context, ApiClient api, String? refillId) async {
    if (refillId == null) return;
    final strings = AppScope.of(context).strings;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final target = await api.getRefill(AppConfig.storeId, refillId);
      final customer = await api.getCustomer(AppConfig.storeId, target.customerId);
      if (!customer.whatsappConsent) {
        messenger.showSnackBar(SnackBar(content: Text(tx(strings.optedOutReminder))));
        return;
      }
      if (PhoneNormalizer.normalize(customer.mobile) == null) {
        messenger.showSnackBar(SnackBar(content: Text(tx(strings.invalidPhoneReason))));
        return;
      }
      final saved = await api.listCustomerRefills(AppConfig.storeId, customer.id);
      final reminderData = ReminderCustomerData(
        id: customer.id,
        name: customer.name,
        phone: customer.mobile,
        language: customer.reminderLanguage,
        optedOut: !customer.whatsappConsent,
        refills: saved.map(_toReminderRefill).toList(growable: false),
      );
      final dueGroup = dueRefills(reminderData, DateTime.now()).map((refill) => refill.id).toSet();
      final group = saved.where((refill) => dueGroup.contains(refill.id)).toList(growable: true);
      if (!group.any((refill) => refill.id == target.id)) group.add(target);
      await ReminderSettingsStore.instance.load();
      final settings = ReminderSettingsStore.instance.current;
      final reminderCustomer = ReminderCustomerData(
        id: customer.id,
        name: customer.name,
        phone: customer.mobile,
        language: customer.reminderLanguage,
        optedOut: false,
        refills: const [],
      );
      final message = buildMessage(
        reminderCustomer,
        group.map(_toReminderRefill).toList(growable: false),
        settings.shopName.isEmpty ? AppConfig.storeName : settings.shopName,
      );
      final result = await openWhatsAppReminder(customer.mobile, message);
      if (!context.mounted) return;
      if (result != WhatsAppOpenResult.opened) {
        messenger.showSnackBar(SnackBar(content: Text(
          tx(result == WhatsAppOpenResult.invalidPhone ? strings.invalidPhoneReason : strings.couldNotOpenWhatsApp),
        )));
        return;
      }
      final sent = await showModalBottomSheet<bool>(
        context: context,
        builder: (sheet) => SafeArea(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tx(strings.didYouSendIt)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: FilledButton(onPressed: () => Navigator.pop(sheet, true), child: Text(tx(strings.yesSent)))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(sheet, false), child: Text(tx(strings.notYet)))),
            ]),
          ]),
        )),
      );
      if (sent != true || !context.mounted) return;
      final nextCount = group.map((refill) => refill.reminderSendCount).fold<int>(0, (a, b) => a > b ? a : b) + 1;
      await api.recordManualCustomerReminder(
        AppConfig.storeId,
        customer.id,
        group.map((refill) => refill.id).toList(growable: false),
        customer.reminderLanguage,
        'notification-${group.map((refill) => refill.id).join('-')}-$nextCount',
        settings.reminderTime,
      );
      if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(tx(strings.remindersRecorded(1)))));
    } catch (_) {
      if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(tx(strings.couldNotSaveReminder))));
    }
  }

  static Future<void> call(BuildContext context, ApiClient api, String? refillId) async {
    if (refillId == null) return;
    final strings = AppScope.of(context).strings;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final refill = await api.getRefill(AppConfig.storeId, refillId);
      final customer = await api.getCustomer(AppConfig.storeId, refill.customerId);
      if (!await openPhoneDialer(customer.mobile)) {
        if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(tx(strings.invalidPhoneReason))));
        return;
      }
      await api.logCall(AppConfig.storeId, refill.id);
    } catch (_) {
      if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(tx(strings.retry))));
    }
  }

  static Future<void> openCustomerProfile(BuildContext context, ApiClient api, String? refillId, {bool editPhone = false}) async {
    if (refillId == null) return;
    try {
      final refill = await api.getRefill(AppConfig.storeId, refillId);
      if (!context.mounted) return;
      final customer = await api.getCustomer(AppConfig.storeId, refill.customerId);
      if (!context.mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CustomerProfileScreen(customerId: customer.id, initialName: customer.name, startPhoneEdit: editPhone),
      ));
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(AppScope.of(context).strings.retry))),
      );
    }
  }

  static ReminderRefillData _toReminderRefill(Refill refill) => ReminderRefillData(
    id: refill.id,
    medicineName: refill.medicineName,
    quantity: refill.quantity,
    unit: refill.unit,
    repeatDays: refill.repeatDays,
    nextDueDate: DateTime.tryParse(refill.nextDueDate) ?? DateTime.now(),
    reminderOffsetDays: refill.remindOffset,
    status: refill.status,
  );
}
