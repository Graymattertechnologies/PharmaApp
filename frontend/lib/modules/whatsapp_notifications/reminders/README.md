# Reminder messaging contracts

- `PhoneNormalizer`, `ReminderMessageBuilder`, and `WhatsAppLink` hold the shared contact and message rules.
- `MessagingProvider` supports click-to-chat and deterministic test events. Only WhatsApp opening leaves the app; the staff member presses Send.
- `BulkReminderPlanner`, `BulkQueue`, and `GuidedBulkSender` plan and guide grouped refill reminders.
- `ReminderEventHandler` accepts delivery, read, failed, and reply events and reports refill-state changes through callbacks. It does not write into refill or customer tables.
- `UdhaarReminderSender` and `GenericMessageSender` expose click-to-chat contracts for screens that are not present yet.
- `NotificationSummary` reports unread replies and failed messages to the Today dashboard.

Manual send confirmation is saved by the refill API as `sent_manual`; no WhatsApp Business API is called.
