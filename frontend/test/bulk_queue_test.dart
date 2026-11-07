import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/reminders/bulk_queue.dart';
import 'package:pharmacy_app/reminders/bulk_reminder_planner.dart';

RecipientEntry _entry(String id) => RecipientEntry(
  customer: BulkCustomer(id: id, name: id, phone: '9876543210', language: 'en'),
  cycles: [BulkRefillCycle(id: 'cycle-$id', customerId: id, medicineName: 'Medicine',
    dueDate: DateTime(2026, 10, 16))],
  medicines: const ['Medicine'], dueDate: DateTime(2026, 10, 16));

void main() {
  test('next advances through the queue', () {
    final queue = BulkQueue([_entry('a'), _entry('b')]);
    queue.next();
    expect(queue.current?.customer.id, 'b');
  });

  test('skip records a skipped customer and advances', () {
    final queue = BulkQueue([_entry('a'), _entry('b')]);
    queue.skip();
    expect(queue.results['a']?.status, 'skipped');
    expect(queue.current?.customer.id, 'b');
  });

  test('stop ends the active queue', () {
    final queue = BulkQueue([_entry('a')]);
    queue.stop();
    expect(queue.finished, isTrue);
  });

  test('saved queue resumes at the saved customer and outcomes', () {
    final queue = BulkQueue([_entry('a'), _entry('b')]);
    queue.opened();
    final restored = BulkQueue.decode(queue.encode());
    expect(restored.current?.customer.id, 'b');
    expect(restored.results['a']?.status, 'opened');
  });

  test('stopped queue can resume at the first unprocessed recipient', () {
    final queue = BulkQueue([_entry('a'), _entry('b'), _entry('c')]);
    queue.opened();
    queue.stop();
    final restored = BulkQueue.decode(queue.encode());
    expect(restored.finished, isTrue);
    expect(restored.results['b']?.reason, 'stoppedByStaff');
    restored.resume();
    expect(restored.current?.customer.id, 'b');
    expect(restored.results.containsKey('c'), isFalse);
  });
}
