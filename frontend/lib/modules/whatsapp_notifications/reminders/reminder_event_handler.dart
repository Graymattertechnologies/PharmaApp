import '../../../reminders/reminder_engine.dart';
import '../../../l10n/app_strings.dart';

typedef CycleStateCallback = void Function(String cycleId, String state);
typedef CustomerOptOutCallback = void Function(String customerId);

class ReminderEventHandler {
  ReminderEventHandler({required this.onCycleStateChanged, required this.onCustomerOptOut,
    required this.strings});
  final CycleStateCallback onCycleStateChanged;
  final CustomerOptOutCallback onCustomerOptOut;
  final AppStrings strings;
  final Map<String, String> _statuses = {};
  final Set<String> _processed = {};
  final Set<String> autoStoppedCycles = {};

  bool onRefillMessageEvent({required String cycleId, required String type,
      required Map<String, Object?> payload, String? customerId}) {
    final normalized = (payload['text'] ?? payload['reply'] ?? '').toString().trim().toLowerCase();
    final eventKey = '${payload['eventId'] ?? '$cycleId-$type-$normalized'}';
    if (!_processed.add(eventKey)) return false;
    switch (type) {
      case 'delivered':
      case 'read':
        final current = _statuses[cycleId];
        final rank = {'sent_manual': 0, 'sent': 0, 'delivered': 1, 'read': 2};
        if ((rank[type] ?? 0) > (rank[current] ?? -1)) _statuses[cycleId] = type;
        break;
      case 'failed':
        if (!{'delivered', 'read'}.contains(_statuses[cycleId])) _statuses[cycleId] = 'failed';
        ReminderNotificationCenter.instance.add(ReminderAlert(
          id: 'failed-$eventKey', refId: cycleId, title: strings.reminderFailed,
          body: strings.tapToRetryCall, createdAt: DateTime.now(), kind: 'send_failed'));
        break;
      case 'reply':
        autoStoppedCycles.add(cycleId);
        if (normalized == 'pickup_today') onCycleStateChanged(cycleId, 'pickup_today');
        if (normalized == 'deliver') onCycleStateChanged(cycleId, 'delivery_requested');
        if (normalized == 'stop' || normalized == 'ఆపండి') {
          if (customerId != null) onCustomerOptOut(customerId);
        }
        ReminderNotificationCenter.instance.add(ReminderAlert(
          id: 'reply-$eventKey', refId: cycleId, title: strings.replyReceived,
          body: strings.tapToReviewRefill, createdAt: DateTime.now(), kind: 'reply_received'));
        break;
    }
    return true;
  }

  String? statusFor(String cycleId) => _statuses[cycleId];
}
