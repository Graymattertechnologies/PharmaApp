import 'dart:convert';

import '../../../reminders/bulk_reminder_planner.dart';

class QueueResult {
  const QueueResult(this.status, {this.reason});
  final String status;
  final String? reason;
}

class BulkQueue {
  BulkQueue(List<RecipientEntry> recipients)
      : recipients = List.unmodifiable(recipients),
        results = {},
        idempotencyKey = DateTime.now().microsecondsSinceEpoch.toString();
  BulkQueue._(
    this.recipients,
    this.position,
    this.stopped,
    this.results,
    this.idempotencyKey,
  );

  final List<RecipientEntry> recipients;
  final String idempotencyKey;
  int position = 0;
  bool stopped = false;
  final Map<String, QueueResult> results;
  RecipientEntry? get current => position < recipients.length ? recipients[position] : null;
  bool get finished => stopped || current == null;

  void opened() => _completeCurrent(const QueueResult('opened'));
  void skip() => _completeCurrent(const QueueResult('skipped', reason: 'skippedByStaff'));
  void failed(String reason) => _completeCurrent(QueueResult('failed', reason: reason));
  void next() { if (!finished) position++; }
  void stop() {
    for (var index = position; index < recipients.length; index++) {
      final customerId = recipients[index].customer.id;
      results.putIfAbsent(customerId, () => const QueueResult('skipped', reason: 'stoppedByStaff'));
    }
    position = recipients.length;
    stopped = true;
  }
  void resume() {
    if (!stopped) return;
    stopped = false;
    final resumeIndex = recipients.indexWhere((entry) =>
      {'stoppedByStaff', 'Stopped by staff'}.contains(results[entry.customer.id]?.reason));
    if (resumeIndex < 0) return;
    for (var index = resumeIndex; index < recipients.length; index++) {
      final entry = recipients[index];
      if ({'stoppedByStaff', 'Stopped by staff'}.contains(results[entry.customer.id]?.reason)) {
        results.remove(entry.customer.id);
      }
    }
    position = resumeIndex;
  }

  void _completeCurrent(QueueResult result) {
    final item = current;
    if (item == null) return;
    results[item.customer.id] = result;
    position++;
  }

  String encode() => jsonEncode({
    'idempotencyKey': idempotencyKey,
    'position': position,
    'stopped': stopped,
    'results': {for (final entry in results.entries)
      entry.key: {'status': entry.value.status, 'reason': entry.value.reason}},
    'recipients': recipients.map(_recipientToJson).toList(),
  });

  static BulkQueue decode(String value) {
    final data = jsonDecode(value) as Map<String, dynamic>;
    final recipients = (data['recipients'] as List).map((item) =>
        _recipientFromJson(item as Map<String, dynamic>)).toList();
    final resultData = data['results'] as Map<String, dynamic>? ?? {};
    return BulkQueue._(List.unmodifiable(recipients), data['position'] as int? ?? 0,
      data['stopped'] as bool? ?? false, {
        for (final entry in resultData.entries)
          entry.key: QueueResult(entry.value['status'] as String,
            reason: entry.value['reason'] as String?),
      }, data['idempotencyKey'] as String? ??
          DateTime.now().microsecondsSinceEpoch.toString());
  }
}

Map<String, Object?> _recipientToJson(RecipientEntry entry) => {
  'customer': {'id': entry.customer.id, 'name': entry.customer.name,
    'phone': entry.customer.phone, 'language': entry.customer.language,
    'optedOut': entry.customer.optedOut, 'deleted': entry.customer.deleted},
  'medicines': entry.medicines, 'dueDate': entry.dueDate.toIso8601String(),
  'cycles': entry.cycles.map((cycle) => {
    'id': cycle.id, 'customerId': cycle.customerId, 'medicineName': cycle.medicineName,
    'dueDate': cycle.dueDate.toIso8601String(), 'remindOffset': cycle.remindOffset,
    'status': cycle.status, 'reminderCount': cycle.reminderCount,
    'lastReminderAt': cycle.lastReminderAt?.toIso8601String(),
    'quantity': cycle.quantity,
    'unit': cycle.unit,
  }).toList(),
};

RecipientEntry _recipientFromJson(Map<String, dynamic> data) {
  final customerData = data['customer'] as Map<String, dynamic>;
  final cycles = (data['cycles'] as List).map((value) {
    final item = value as Map<String, dynamic>;
    return BulkRefillCycle(id: item['id'] as String, customerId: item['customerId'] as String,
      medicineName: item['medicineName'] as String, dueDate: DateTime.parse(item['dueDate'] as String),
      remindOffset: item['remindOffset'] as int, status: item['status'] as String,
      reminderCount: item['reminderCount'] as int,
      lastReminderAt: item['lastReminderAt'] == null
          ? null
          : DateTime.parse(item['lastReminderAt'] as String),
      quantity: item['quantity'] as num? ?? 1,
      unit: item['unit'] as String? ?? 'strip');
  }).toList();
  return RecipientEntry(
    customer: BulkCustomer(id: customerData['id'] as String, name: customerData['name'] as String,
      phone: customerData['phone'] as String?, language: customerData['language'] as String,
      optedOut: customerData['optedOut'] as bool, deleted: customerData['deleted'] as bool),
    cycles: List.unmodifiable(cycles), medicines: List<String>.from(data['medicines'] as List),
    dueDate: DateTime.parse(data['dueDate'] as String),
  );
}
