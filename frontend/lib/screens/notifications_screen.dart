import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../l10n/app_strings.dart';
import '../reminders/reminder_engine.dart';
import '../utils/app_sounds.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import '../widgets/state_views.dart';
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
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  bool _isLoading = true;
  bool _markingAll = false;
  List<dynamic> _items = [];
  Map<String, bool> _unread = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.strings == null) {
      _load();
    }
  }

  void _markReminderRead(String id) {
    ReminderNotificationCenter.instance.markRead(id, DateTime.now());
    setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/notifications'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('Could not load notifications (${response.statusCode})');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final items = data['items'] as List<dynamic>? ?? [];
      if (mounted) {
        setState(() {
          _items = items;
          _unread = {
            for (final item in items)
              (item as Map<String, dynamic>)['_id'].toString():
                  item['isRead'] == false,
          };
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not load notifications. Try again.');
      }
      debugPrint('Failed to load notifications: $error');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool get _hasUnread => _unread.values.any((v) => v);

  Future<void> _markRead(String id) async {
    try {
      final response = await http
          .post(
            Uri.parse('$_apiBaseUrl/api/notifications/$id/read'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        debugPrint('Mark-read returned ${response.statusCode}');
      }
      if (mounted) {
        setState(() => _unread[id] = false);
        AppSounds.playAlert();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Marked as read'))),
        );
      }
    } catch (error) {
      debugPrint('Mark-read failed: $error');
      if (mounted) {
        AppSounds.playAlert();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Could not update notification'))),
        );
      }
    }
  }

  Future<void> _markAllRead() async {
    if (!_hasUnread) return;
    setState(() => _markingAll = true);
    try {
      await http
          .post(
            Uri.parse('$_apiBaseUrl/api/notifications/read-all'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (mounted) {
        setState(() {
          for (final key in _unread.keys.toList()) {
            _unread[key] = false;
          }
        });
        AppSounds.playAlert();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tx('All notifications marked as read (${_items.length}).'),
            ),
          ),
        );
      }
    } catch (error) {
      debugPrint('Mark-all-read failed: $error');
      if (mounted) {
        AppSounds.playAlert();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Could not mark notifications read'))),
        );
      }
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  IconData _iconFor(String? type) {
    switch (type) {
      case 'SHOP':
        return Icons.storefront_rounded;
      case 'INVENTORY':
        return Icons.inventory_2_rounded;
      case 'BILL':
        return Icons.receipt_long_rounded;
      case 'UDHAAR':
        return Icons.handshake_outlined;
      case 'PAYMENT':
        return Icons.currency_rupee_rounded;
      case 'PROFILE':
        return Icons.person_rounded;
      case 'OWNER':
        return Icons.person_add_alt_rounded;
      case 'SUPPORT':
        return Icons.support_agent_rounded;
      default:
        return Icons.notifications_rounded;
    }
  }

  String _timeLabel(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final DateTime? parsed = DateTime.tryParse(iso);
    if (parsed == null) return '';
    final diff = DateTime.now().difference(parsed);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return tx('${diff.inMinutes} min ago');
    if (diff.inHours < 24) return tx('${diff.inHours} hr ago');
    return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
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

    return Scaffold(
      appBar: AppBar(
        title: Text(tx('Notifications')),
        actions: [
          if (_markingAll)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            TextButton(
              onPressed: _hasUnread ? _markAllRead : null,
              child: Text(
                tx('Mark all as read'),
                style: TextStyle(color: Colors.white),
              ),
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tx(_error!), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: Text(tx('Retry')),
                  ),
                ],
              ),
            )
          : _items.isEmpty
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.notifications_none, size: 48),
                    SizedBox(height: 12),
                    Text(tx('No notifications yet')),
                    Text(tx('Activity from your shop will appear here.')),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                itemCount: _items.length,
                padding: const EdgeInsets.all(12),
                itemBuilder: (context, index) {
                  final item = _items[index] as Map<String, dynamic>;
                  final id = item['_id'].toString();
                  final bool isUnread = _unread[id] ?? false;
                  return Card(
                    elevation: isUnread ? 2 : 0,
                    color: isUnread
                        ? const Color(0xFFF0FDFA)
                        : Theme.of(context).cardColor,
                    child: ListTile(
                      leading: Icon(
                        _iconFor(item['type'] as String?),
                        color: isUnread
                            ? const Color(0xFF0B4F3A)
                            : Colors.grey,
                      ),
                      title: Text(
                        tx(item['title']?.toString() ?? 'Notification'),
                        style: TextStyle(
                          fontWeight: isUnread
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tx(item['message']?.toString() ?? '')),
                          const SizedBox(height: 4),
                          Text(
                            tx(_timeLabel(item['createdAt'] as String?)),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.grey,
                            ),
                          ),
                        ],
                      ),
                      trailing: isUnread
                          ? IconButton(
                              tooltip: tx('Mark as read'),
                              icon: const Icon(
                                Icons.mark_email_read_outlined,
                              ),
                              onPressed: () => _markRead(id),
                            )
                          : const Icon(
                              Icons.done_all_rounded,
                              color: Colors.grey,
                            ),
                      onTap: () {
                        if (isUnread) _markRead(id);
                        // A ticket alert opens the tickets of whoever is signed in.
                        if (item['type'] == 'SUPPORT') {
                          Navigator.of(context).pushNamed(
                            ApiSession.user['role'] == 'SUPER_ADMIN'
                                ? '/admin-issues'
                                : '/support',
                          );
                        }
                      },
                    ),
                  );
                },
              ),
            ),
    );
  }
}
