import 'package:flutter/material.dart';

import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';
import '../l10n/app_strings.dart';
import '../reminders/reminder_engine.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import '../widgets/state_views.dart';
import 'alerts_feed_screen.dart';
import 'customers_list_screen.dart';
import 'udhaar_screen.dart';
import '../l10n/catalog.dart';

/// Full notifications feed: supports both Group 3's local ReminderNotificationCenter
/// (when `strings` is provided) and M1's `/api/notifications` feed (when `strings` is null).
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    this.strings,
    this.onOpen,
    this.onOpenDue,
    this.onOpenCustomer,
    this.onFixNumber,
    this.onRetry,
    this.onCall,
  });

  final AppStrings? strings;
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
  void _markReminderRead(String id) {
    ReminderNotificationCenter.instance.markRead(id, DateTime.now());
    setState(() {});
  }

  Widget _buildReminderNotifications(BuildContext context, AppStrings strings) {
    final alerts = ReminderNotificationCenter.instance.alerts;
    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBar(
        backgroundColor: BrandColors.header,
        foregroundColor: Colors.white,
        titleSpacing: 12,
        title: Row(
          children: [
            const BackButton(),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                tx(strings.notifications),
                style: BrandColors.appBar.titleTextStyle,
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: BrandColors.onHeader,
                textStyle: const TextStyle(fontSize: 12.5),
              ),
              onPressed: () {
                ReminderNotificationCenter.instance.markAllRead(DateTime.now());
                setState(() {});
              },
              child: Text(tx(strings.markAllRead)),
            ),
          ],
        ),
        automaticallyImplyLeading: false,
      ),
      body: alerts.isEmpty
          ? EmptyView(
              message: strings.noNotifications,
              icon: Icons.notifications_none,
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: alerts.length,
              itemBuilder: (context, index) =>
                  _reminderAlertCard(alerts[index], strings),
            ),
      bottomNavigationBar: PharmacyBottomNavigation(
        strings: strings,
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
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(tx(strings.openBookNextRelease)),
              ),
            );
          }
        },
      ),
    );
  }

  Widget _reminderAlertCard(ReminderAlert alert, AppStrings strings) {
    final unread = alert.readAt == null;
    final failed = alert.kind == 'send_failed';
    final due = alert.kind == 'reminder_due';
    final reply = alert.kind == 'reply_received';
    final (icon, iconBg, iconFg) = failed
        ? (Icons.error_outline, BrandColors.dangerBg, BrandColors.dangerFg)
        : due
        ? (
            Icons.medication_outlined,
            BrandColors.warningBg,
            BrandColors.warningFg,
          )
        : reply
        ? (
            Icons.chat_bubble_outline,
            BrandColors.successBg,
            BrandColors.successFg,
          )
        : (
            Icons.notifications_outlined,
            BrandColors.primarySurface,
            BrandColors.primary,
          );
    void open() {
      _markReminderRead(alert.id);
      if (due) {
        widget.onOpenDue?.call(alert.refId);
      } else if (reply || failed) {
        widget.onOpenCustomer?.call(alert.refId);
      } else {
        widget.onOpen?.call(alert.refId);
      }
    }

    return Card(
      color: BrandColors.surface,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: unread ? BrandColors.primary : BrandColors.outline,
        ),
      ),
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: iconBg,
                    child: Icon(icon, size: 20, color: iconFg),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx(alert.title),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: unread
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: BrandColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tx(alert.body),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: BrandColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (unread)
                    const CircleAvatar(
                      radius: 4,
                      backgroundColor: BrandColors.danger,
                    )
                  else if (!due && !failed)
                    const Icon(Icons.chevron_right, color: BrandColors.muted),
                ],
              ),
              if (failed) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        style: BrandButtons.main(height: 42),
                        onPressed: () {
                          _markReminderRead(alert.id);
                          widget.onFixNumber?.call(alert.refId);
                        },
                        child: Text(tx(strings.fixNumber)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        style: BrandButtons.second(height: 42),
                        onPressed: () {
                          _markReminderRead(alert.id);
                          widget.onCall?.call(alert.refId);
                        },
                        child: Text(tx(strings.call)),
                      ),
                    ),
                  ],
                ),
              ] else if (due) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  style: BrandButtons.second(height: 42),
                  onPressed: open,
                  child: Text(tx(strings.openRefillsDue)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    if (strings != null) {
      return _buildReminderNotifications(context, strings);
    }
    return const AlertsFeedScreen();
  }
}
