import '../../../reminders/reminder_helpers.dart';

class BulkCustomer {
  const BulkCustomer({required this.id, required this.name, required this.phone,
    required this.language, this.optedOut = false, this.deleted = false});
  final String id, name, language;
  final String? phone;
  final bool optedOut, deleted;
}

class BulkRefillCycle {
  const BulkRefillCycle({required this.id, required this.customerId,
    required this.medicineName, required this.dueDate, this.remindOffset = 0,
    this.status = 'active', this.reminderCount = 0, this.lastReminderAt,
    this.quantity = 1, this.unit = 'strip'});
  final String id, customerId, medicineName, status;
  final DateTime dueDate;
  final int remindOffset, reminderCount;
  final DateTime? lastReminderAt;
  final num quantity;
  final String unit;

  String get medicineWithQuantity {
    final amount = quantity == quantity.roundToDouble()
        ? quantity.toInt().toString()
        : quantity.toString();
    return medicineName + ' (' + amount + ' ' + unit + ')';
  }
}

class RecipientEntry {
  const RecipientEntry({required this.customer, required this.cycles,
    required this.medicines, required this.dueDate});
  final BulkCustomer customer;
  final List<BulkRefillCycle> cycles;
  final List<String> medicines;
  final DateTime dueDate;
  String message(ReminderSettings settings) => buildMessage(
    ReminderCustomerData(
      id: customer.id,
      name: customer.name,
      phone: customer.phone,
      language: customer.language,
      optedOut: customer.optedOut,
      refills: const [],
    ),
    cycles
        .map(
          (cycle) => ReminderRefillData(
            id: cycle.id,
            medicineName: cycle.medicineName,
            quantity: cycle.quantity,
            unit: cycle.unit,
            repeatDays: 30,
            nextDueDate: cycle.dueDate,
            reminderOffsetDays: cycle.remindOffset,
            status: cycle.status,
          ),
        )
        .toList(growable: false),
    settings.shopName,
  );
}

class SkippedEntry {
  const SkippedEntry({required this.customer, required this.cycle, required this.reason});
  final BulkCustomer customer;
  final BulkRefillCycle cycle;
  final String reason;
}

class BulkReminderPlan {
  const BulkReminderPlan({required this.recipients, required this.skipped});
  final List<RecipientEntry> recipients;
  final List<SkippedEntry> skipped;
}

class BulkReminderPlanner {
  static BulkReminderPlan plan(List<BulkRefillCycle> cycles,
      Map<String, BulkCustomer> customers, ReminderSettings settings, DateTime now) {
    final eligible = <String, List<BulkRefillCycle>>{};
    final skipped = <SkippedEntry>[];
    final today = DateTime(now.year, now.month, now.day);
    final gap = Duration(hours: settings.minHoursBetweenReminders);
    for (final cycle in cycles) {
      final customer = customers[cycle.customerId];
      if (customer == null || customer.deleted) continue;
      String? reason;
      if (PhoneNormalizer.normalize(customer.phone) == null) {
        reason = 'invalidPhone';
      } else if (customer.optedOut) {
        reason = 'optedOut';
      } else if (cycle.lastReminderAt != null && now.difference(cycle.lastReminderAt!) < gap) {
        reason = 'recentlyReminded';
      } else if (cycle.reminderCount >= settings.maxRemindersPerCycle) {
        reason = 'maxReached';
      } else if (cycle.status == 'delivered') {
        reason = 'delivered';
      } else if (cycle.status == 'paused' || cycle.status == 'stopped') {
        reason = 'paused';
      } else {
        final due = DateTime(cycle.dueDate.year, cycle.dueDate.month, cycle.dueDate.day);
        if (today.isBefore(due.subtract(Duration(days: cycle.remindOffset)))) continue;
        eligible.putIfAbsent(customer.id, () => []).add(cycle);
      }
      if (reason != null) skipped.add(SkippedEntry(customer: customer, cycle: cycle, reason: reason));
    }

    final recipients = eligible.entries.map((entry) {
      final customer = customers[entry.key]!;
      final dueCycles = entry.value..sort((a, b) => a.dueDate.compareTo(b.dueDate));
      return RecipientEntry(customer: customer, cycles: List.unmodifiable(dueCycles),
        medicines: List.unmodifiable(
          dueCycles.map((cycle) => cycle.medicineWithQuantity).toSet(),
        ),
        dueDate: dueCycles.first.dueDate);
    }).toList();
    recipients.sort((a, b) {
      final aDay = DateTime(a.dueDate.year, a.dueDate.month, a.dueDate.day);
      final bDay = DateTime(b.dueDate.year, b.dueDate.month, b.dueDate.day);
      final byDue = aDay.compareTo(bDay);
      return byDue != 0 ? byDue : a.customer.name.compareTo(b.customer.name);
    });
    return BulkReminderPlan(recipients: List.unmodifiable(recipients), skipped: List.unmodifiable(skipped));
  }
}
