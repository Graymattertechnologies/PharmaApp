import 'package:flutter/foundation.dart';

import '../../../reminders/bulk_reminder_planner.dart';
import '../../../reminders/reminder_helpers.dart';

class ReminderAlert {
  const ReminderAlert({
    required this.id,
    required this.refId,
    required this.title,
    required this.body,
    required this.createdAt,
    this.kind = 'reminder_due',
    this.readAt,
  });
  final String id, refId, title, body;
  final DateTime createdAt;
  final String kind;
  final DateTime? readAt;
  ReminderAlert markRead(DateTime time) => ReminderAlert(
    id: id,
    refId: refId,
    title: title,
    body: body,
    createdAt: createdAt,
    kind: kind,
    readAt: time,
  );
}

class ReminderNotificationCenter extends ChangeNotifier {
  ReminderNotificationCenter._();
  static final instance = ReminderNotificationCenter._();
  final Map<String, ReminderAlert> _alerts = {};
  List<ReminderAlert> get alerts =>
      _alerts.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  int get unreadCount =>
      _alerts.values.where((alert) => alert.readAt == null).length;

  bool add(ReminderAlert alert) {
    if (_alerts.containsKey(alert.id)) return false;
    _alerts[alert.id] = alert;
    notifyListeners();
    return true;
  }

  void markRead(String id, DateTime now) {
    final alert = _alerts[id];
    if (alert != null && alert.readAt == null) {
      _alerts[id] = alert.markRead(now);
      notifyListeners();
    }
  }

  void markAllRead(DateTime now) {
    var changed = false;
    for (final entry in _alerts.entries.toList()) {
      if (entry.value.readAt == null) {
        _alerts[entry.key] = entry.value.markRead(now);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }
}

class ReminderEngine {
  static List<ReminderAlert> findDue({
    required DateTime now,
    required List<BulkRefillCycle> cycles,
    required Map<String, BulkCustomer> customers,
    required ReminderSettings settings,
    Map<String, String> consents = const {},
  }) {
    // In click-to-chat mode this engine can raise an alert, but cannot send in the background.
    if (_isQuiet(now, settings)) return const [];
    final people = {
      for (final entry in customers.entries)
        entry.key: BulkCustomer(
          id: entry.value.id,
          name: entry.value.name,
          phone: entry.value.phone,
          language: entry.value.language,
          deleted: entry.value.deleted,
          optedOut: entry.value.optedOut || consents[entry.key] == 'opted_out',
        ),
    };
    final plan = BulkReminderPlanner.plan(cycles, people, settings, now);
    return [
      for (final recipient in plan.recipients)
        for (final cycle in recipient.cycles)
          ReminderAlert(
            id: '${cycle.id}-${cycle.reminderCount + 1}',
            refId: cycle.id,
            title: recipient.customer.language == 'te'
                ? 'రిమైండర్ గడువు: ${recipient.customer.name} గారు'
                : 'Reminder due for ${recipient.customer.name} garu',
            body: recipient.customer.language == 'te'
                ? 'పంపడానికి తాకండి'
                : 'Tap to send',
            createdAt: now,
          ),
    ];
  }

  static bool _isQuiet(DateTime now, ReminderSettings settings) {
    final local = now.toUtc().add(const Duration(hours: 5, minutes: 30));
    int minutes(String value) {
      final parts = value.split(':');
      return int.parse(parts[0]) * 60 + int.parse(parts[1]);
    }

    final minute = local.hour * 60 + local.minute;
    final start = minutes(settings.quietHoursStart);
    final end = minutes(settings.quietHoursEnd);
    return start <= end
        ? minute >= start && minute < end
        : minute >= start || minute < end;
  }
}
