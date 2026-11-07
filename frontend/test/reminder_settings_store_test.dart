import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('settings retain time, limits, language, shop, and mode', () async {
    String? stored;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('pharmacy_app/reminder_queue'), (call) async {
          if (call.method == 'saveSettings') stored = call.arguments as String;
          if (call.method == 'loadSettings') return stored;
          return null;
        });
    const settings = ReminderSettings(reminderTime: '09:30', quietHoursStart: '22:00',
      quietHoursEnd: '07:00', maxRemindersPerCycle: 7,
      minHoursBetweenReminders: 24, defaultLanguage: 'en', shopName: 'Test Shop',
      sendingMode: 'test');
    await ReminderSettingsStore.instance.save(settings);
    final loaded = await ReminderSettingsStore.instance.load();
    expect(loaded.toJson(), settings.toJson());
  });
}
