import '../../../api/api_client.dart';
import '../../../app_config.dart';
import '../../../reminders/reminder_engine.dart';
import '../../../reminders/reminder_helpers.dart';

class UdhaarReminderRequest {
  const UdhaarReminderRequest({required this.customerId, required this.amount,
    required this.sinceDate, required this.language});
  final String customerId, sinceDate, language;
  final num amount;
}

enum UdhaarReminderStatus { opened, invalidPhone, failed, confirmationRequired }

class UdhaarReminderOutcome {
  const UdhaarReminderOutcome({required this.status, this.daysSinceLastReminder});
  final UdhaarReminderStatus status;
  final int? daysSinceLastReminder;
}

class UdhaarReminderSender {
  UdhaarReminderSender({required this.api, required this.shopName});
  final ApiClient api;
  final String shopName;
  final Map<String, DateTime> _lastConfirmed = {};
  final Set<String> _pending = {};

  Future<UdhaarReminderOutcome> sendUdhaarReminder({required String customerId,
    required num amount, required String sinceDate, required String language,
    bool allowRepeat = false}) async {
    final last = _lastConfirmed[customerId];
    if (last != null && DateTime.now().difference(last).inDays < 7 && !allowRepeat) {
      return UdhaarReminderOutcome(status: UdhaarReminderStatus.confirmationRequired,
        daysSinceLastReminder: DateTime.now().difference(last).inDays);
    }
    final customer = await api.getCustomer(AppConfig.storeId, customerId);
    final message = ReminderMessageBuilder.buildUdhaar(language, customer.name,
      amount, sinceDate, shopName);
    final result = await openWhatsAppReminder(customer.mobile, message);
    if (result == WhatsAppOpenResult.invalidPhone) {
      return const UdhaarReminderOutcome(status: UdhaarReminderStatus.invalidPhone);
    }
    if (result == WhatsAppOpenResult.failed) {
      return const UdhaarReminderOutcome(status: UdhaarReminderStatus.failed);
    }
    _pending.add('customer:$customerId');
    return const UdhaarReminderOutcome(status: UdhaarReminderStatus.opened);
  }

  Future<List<UdhaarReminderOutcome>> sendBulkUdhaarReminders(
      List<UdhaarReminderRequest> list) async => [
    for (final request in list)
      await sendUdhaarReminder(customerId: request.customerId, amount: request.amount,
        sinceDate: request.sinceDate, language: request.language),
  ];

  void recordConfirmed(String customerId, DateTime now) {
    _lastConfirmed[customerId] = now;
    _pending.remove('customer:$customerId');
  }

  void cancelPendingFor(String refType, String refId) => _pending.remove('$refType:$refId');
}

class GenericRecipient {
  const GenericRecipient({required this.name, required this.phone, required this.language});
  final String name, language;
  final String? phone;
}

class GenericMessageSender {
  GenericMessageSender({required this.templates, required this.shopName});
  final Map<String, String> templates;
  final String shopName;

  Future<WhatsAppOpenResult> sendNotice({required GenericRecipient recipient,
      required String templateKey, required Map<String, String> variables}) {
    var text = templates[templateKey] ?? variables['message'] ?? '';
    for (final entry in variables.entries) {
      text = text.replaceAll('{${entry.key}}', entry.value);
    }
    text = text.replaceAll('{name}', recipient.name).replaceAll('{shopName}', shopName);
    return openWhatsAppReminder(recipient.phone, text);
  }
}

class NotificationSummary {
  const NotificationSummary(this.unreadReplies, this.failedMessages, this.accountProblem);
  final int unreadReplies, failedMessages;
  final bool accountProblem;

  static NotificationSummary getSummary(String storeId) {
    final unread = ReminderNotificationCenter.instance.alerts.where((alert) => alert.readAt == null);
    return NotificationSummary(unread.where((alert) => alert.kind == 'reply_received').length,
      unread.where((alert) => alert.kind == 'send_failed').length, false);
  }
}
