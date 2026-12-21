import 'package:flutter/material.dart';

import '../../app_scope.dart';
import '../../reminders/notification_actions.dart';
import '../../screens/notifications_screen.dart';
import '../../screens/refills_due_screen.dart';
import '../../screens/reminder_settings_screen.dart';
import '../../l10n/catalog.dart';

export '../../reminders/bulk_queue.dart';
export '../../reminders/bulk_reminder_planner.dart';
export '../../reminders/bulk_sender.dart';
export '../../reminders/guided_bulk_sender.dart';
export '../../reminders/message_contracts.dart';
export '../../reminders/messaging_provider.dart';
export '../../reminders/notification_actions.dart';
export '../../reminders/reminder_engine.dart';
export '../../reminders/reminder_event_handler.dart';
export '../../reminders/reminder_helpers.dart';
export '../../screens/messages_log_screen.dart';
export '../../screens/notifications_screen.dart';
export '../../screens/reminder_settings_screen.dart';
export '../../screens/simulate_events_screen.dart';

class WhatsappNotificationsScreen extends StatefulWidget {
  const WhatsappNotificationsScreen({super.key});

  @override
  State<WhatsappNotificationsScreen> createState() =>
      _WhatsappNotificationsScreenState();
}

class _WhatsappNotificationsScreenState
    extends State<WhatsappNotificationsScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final api = AppScope.of(context).api;
    void showRefills() => setState(() => _tab = 0);
    final pages = <Widget>[
      const RefillsDueScreen(),
      NotificationsScreen(
        strings: strings,
        onOpen: (_) => showRefills(),
        onOpenDue: (_) => showRefills(),
        onOpenCustomer: (id) =>
            ReminderNotificationActions.openCustomerProfile(context, api, id),
        onFixNumber: (id) => ReminderNotificationActions.openCustomerProfile(
          context,
          api,
          id,
          editPhone: true,
        ),
        onCall: (id) => ReminderNotificationActions.call(context, api, id),
      ),
      const ReminderSettingsScreen(),
    ];
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.medication_liquid_outlined),
            label: tx('Refills Due'),
          ),
          NavigationDestination(
            icon: Icon(Icons.notifications_outlined),
            label: tx('Alerts'),
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            label: tx('Settings'),
          ),
        ],
      ),
    );
  }
}
