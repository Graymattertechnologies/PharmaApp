import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../reminders/reminder_engine.dart';
import '../screens/notifications_screen.dart';

class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key, required this.strings, this.onOpenRefill, this.onOpenDue, this.onOpenCustomer, this.onFixNumber, this.onRetry, this.onCall});
  final AppStrings strings;
  final ValueChanged<String?>? onOpenRefill;
  final ValueChanged<String?>? onOpenDue;
  final ValueChanged<String?>? onOpenCustomer;
  final ValueChanged<String?>? onFixNumber;
  final ValueChanged<String?>? onRetry;
  final ValueChanged<String?>? onCall;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ReminderNotificationCenter.instance,
      builder: (context, _) {
        final count = ReminderNotificationCenter.instance.unreadCount;
        return IconButton(
          tooltip: strings.notifications,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NotificationsScreen(
                strings: strings,
                onOpen: onOpenRefill,
                onOpenDue: onOpenDue,
                onOpenCustomer: onOpenCustomer,
                onFixNumber: onFixNumber,
                onRetry: onRetry,
                onCall: onCall,
              ),
            ),
          ),
          icon: Badge(
            isLabelVisible: count > 0,
            backgroundColor: Theme.of(context).colorScheme.error,
            label: Text('$count'),
            child: const Icon(Icons.notifications_outlined, size: 18),
          ),
        );
      },
    );
  }
}
