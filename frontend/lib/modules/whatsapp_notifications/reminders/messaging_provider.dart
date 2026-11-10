import '../../../api/models.dart';
import '../../../reminders/reminder_helpers.dart';
import '../../../reminders/reminder_event_handler.dart';

class RefillReminderContext {
  const RefillReminderContext({required this.cycleId, required this.medicineName,
    required this.language, required this.shopName});
  final String cycleId, medicineName, language, shopName;
}

abstract interface class MessagingProvider {
  Future<WhatsAppOpenResult> sendRefillReminder({required Customer customer,
    required RefillReminderContext refillCycle, required String language,
    Map<String, Object?> templateData = const {}});
  Future<WhatsAppOpenResult> openChat(Customer customer);
}

class ClickToChatProvider implements MessagingProvider {
  @override
  Future<WhatsAppOpenResult> sendRefillReminder({required Customer customer,
    required RefillReminderContext refillCycle, required String language,
    Map<String, Object?> templateData = const {}}) {
    final message = ReminderMessageBuilder.build(language, customer.name,
      [refillCycle.medicineName], refillCycle.shopName);
    return openWhatsAppReminder(customer.mobile, message);
  }

  @override
  Future<WhatsAppOpenResult> openChat(Customer customer) =>
      openWhatsAppReminder(customer.mobile, '');
}

enum FakeMessageEventType { sent, delivered, read, failed, reply }

class FakeMessageEvent {
  const FakeMessageEvent(this.type, {this.reply});
  final FakeMessageEventType type;
  final String? reply;
}

class FakeProvider implements MessagingProvider {
  FakeProvider({this.events = const [FakeMessageEvent(FakeMessageEventType.sent)]});
  final List<FakeMessageEvent> events;

  void simulateEvents(String cycleId, ReminderEventHandler handler, {String? customerId}) {
    for (final event in events) {
      handler.onRefillMessageEvent(cycleId: cycleId, type: event.type.name,
        payload: {'reply': event.reply}, customerId: customerId);
    }
  }

  @override
  Future<WhatsAppOpenResult> sendRefillReminder({required Customer customer,
    required RefillReminderContext refillCycle, required String language,
    Map<String, Object?> templateData = const {}}) async => WhatsAppOpenResult.opened;

  @override
  Future<WhatsAppOpenResult> openChat(Customer customer) async => WhatsAppOpenResult.opened;
}
