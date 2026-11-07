import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../reminders/reminder_engine.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import 'customers_list_screen.dart';
import 'udhaar_screen.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.strings, this.onOpen, this.onOpenDue, this.onOpenCustomer, this.onFixNumber, this.onRetry, this.onCall});
  final AppStrings strings;
  final ValueChanged<String?>? onOpen;
  final ValueChanged<String?>? onOpenDue;
  final ValueChanged<String?>? onOpenCustomer;
  final ValueChanged<String?>? onFixNumber;
  final ValueChanged<String?>? onRetry;
  final ValueChanged<String?>? onCall;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  Widget build(BuildContext context) {
    final alerts = ReminderNotificationCenter.instance.alerts;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        titleSpacing: 12,
        title: Row(
          children: [
            const BackButton(),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                widget.strings.notifications,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(fontSize: 11),
              ),
              onPressed: () {
                ReminderNotificationCenter.instance.markAllRead(DateTime.now());
                setState(() {});
              },
              child: Text(widget.strings.markAllRead),
            ),
          ],
        ),
        automaticallyImplyLeading: false,
      ),
      body: alerts.isEmpty
          ? Center(child: Text(widget.strings.noNotifications))
          : ListView.builder(
              padding: const EdgeInsets.all(10),
              itemCount: alerts.length,
              itemBuilder: (context, index) {
                final alert = alerts[index];
                final unread = alert.readAt == null;
                final failed = alert.kind == 'send_failed';
                final due = alert.kind == 'reminder_due';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: failed
                        ? colors.errorContainer
                        : unread
                        ? colors.primaryContainer
                        : colors.surface,
                    shape: RoundedRectangleBorder(
                      side: BorderSide(color: colors.outlineVariant),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                    title: Text(
                      alert.title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: unread
                            ? FontWeight.w700
                            : FontWeight.normal,
                      ),
                    ),
                    subtitle: Text(
                      alert.body,
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: failed
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  _markRead(alert.id);
                                  widget.onFixNumber?.call(alert.refId);
                                },
                                child: Text(widget.strings.fixNumber),
                              ),
                              const SizedBox(width: 4),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  _markRead(alert.id);
                                  widget.onCall?.call(alert.refId);
                                },
                                child: Text(widget.strings.call),
                              ),
                            ],
                          )
                        : due
                        ? TextButton(onPressed: () {
                            _markRead(alert.id);
                            widget.onOpenDue?.call(alert.refId);
                          }, child: Text(widget.strings.openRefillsDue))
                        : const Icon(Icons.chevron_right),
                    onTap: () {
                      _markRead(alert.id);
                      if (alert.kind == 'reminder_due') {
                        widget.onOpenDue?.call(alert.refId);
                      } else if (alert.kind == 'reply_received' || failed) {
                        widget.onOpenCustomer?.call(alert.refId);
                      } else {
                        widget.onOpen?.call(alert.refId);
                      }
                    },
                    ),
                  ),
                );
              },
            ),
      bottomNavigationBar: PharmacyBottomNavigation(
        strings: widget.strings,
        selectedIndex: 0,
        onSelected: (index) {
          final navigator = Navigator.of(context);
          if (index == 0) {
            navigator.popUntil((route) => route.isFirst);
          } else if (index == 2) {
            navigator.popUntil((route) => route.isFirst);
            navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => const CustomersListScreen(),
              ),
            );
          } else if (index == 3) {
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()));
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(widget.strings.openBookNextRelease),
              ),
            );
          }
        },
      ),
    );
  }

  void _markRead(String id) {
    ReminderNotificationCenter.instance.markRead(id, DateTime.now());
    setState(() {});
  }
}
