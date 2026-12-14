import 'package:flutter/material.dart';
import '../l10n/catalog.dart';
import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../l10n/app_strings.dart';
import '../reminders/reminder_helpers.dart';
import '../widgets/app_back_header.dart';

class MessagesLogScreen extends StatefulWidget {
  const MessagesLogScreen({super.key, required this.refill, required this.customerId});
  final Refill refill;
  final String customerId;
  @override
  State<MessagesLogScreen> createState() => _MessagesLogScreenState();
}

class _MessagesLogScreenState extends State<MessagesLogScreen> {
  String _filter = 'all';
  List<ReminderEvent> _events = const [];
  Customer? _customer;
  Object? _error;
  bool _loading = true;
  bool _started = false;

  @override
  void didChangeDependencies() { super.didChangeDependencies(); if (!_started) { _started = true; _load(); } }

  Future<void> _load() async {
    try {
      final api = AppScope.of(context).api;
      final values = await Future.wait([
        api.listReminders(AppConfig.storeId, widget.refill.id),
        api.getCustomer(AppConfig.storeId, widget.customerId),
      ]);
      if (!mounted) return;
      setState(() { _events = values[0] as List<ReminderEvent>; _customer = values[1] as Customer; _loading = false; });
    } catch (error) { if (mounted) setState(() { _error = error; _loading = false; }); }
  }

  Future<void> _retry() async {
    final customer = _customer;
    if (customer == null) return;
    final message = ReminderMessageBuilder.build(customer.reminderLanguage,
      customer.name, [widget.refill.medicineName], AppConfig.storeName);
    final result = await openWhatsAppReminder(customer.mobile, message);
    if (!mounted || result == WhatsAppOpenResult.opened) return;
    final strings = AppScope.of(context).strings;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      tx(result == WhatsAppOpenResult.invalidPhone ? strings.invalidPhone : strings.couldNotOpenWhatsApp))));
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final rows = _events.where((event) => _filter == 'all' ||
      (_filter == 'failed' && event.status == 'failed') ||
      (_filter == 'replies' && event.status == 'reply')).toList()
      ..sort((a, b) => b.sentAt.compareTo(a.sentAt));
    return Scaffold(appBar: AppBackHeader(title: Text(tx(strings.messagesLog))),
      body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null
        ? Center(child: Text(tx(strings.retry)))
        : Column(children: [
          Padding(padding: const EdgeInsets.all(12), child: SegmentedButton<String>(
            segments: [ButtonSegment(value: 'all', label: Text(tx(strings.filterAll))),
              ButtonSegment(value: 'failed', label: Text(tx(strings.filterFailed))),
              ButtonSegment(value: 'replies', label: Text(tx(strings.filterReplies)))],
            selected: {_filter}, onSelectionChanged: (value) => setState(() => _filter = value.first))),
          Expanded(child: rows.isEmpty ? Center(child: Text(tx(strings.noNotifications)))
            : ListView(children: rows.map((event) => ListTile(
              title: Text('${widget.refill.customerName} · ${widget.refill.medicineName}'),
              subtitle: Text('${_status(event.status, strings)} · ${_format(event.sentAt)}'
                '${_customer?.mobileMasked == null ? '' : ' · ${_customer!.mobileMasked}'}'),
              trailing: event.status == 'failed' ? Wrap(children: [
                IconButton(tooltip: strings.retry, onPressed: _retry, icon: const Icon(Icons.refresh)),
                IconButton(tooltip: strings.call, onPressed: () => openPhoneDialer(_customer?.mobile),
                  icon: const Icon(Icons.call_outlined)),
              ]) : null,
            )).toList())),
        ]));
  }

  String _status(String status, AppStrings strings) => switch (status) {
    'sent_manual' => strings.sentByStaff, 'delivered' => strings.deliveredStatus,
    'read' => strings.readStatus, 'failed' => strings.failedStatus, _ => strings.sentStatus,
  };

  String _format(String value) {
    final date = DateTime.tryParse(value)?.toLocal();
    return date == null ? '' : '${date.day}/${date.month} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
}
