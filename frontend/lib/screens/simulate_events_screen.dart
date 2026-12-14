import 'package:flutter/material.dart';
import '../l10n/catalog.dart';
import '../app_scope.dart';
import '../reminders/reminder_event_handler.dart';
import '../widgets/app_back_header.dart';

class SimulateEventsScreen extends StatefulWidget {
  const SimulateEventsScreen({super.key});
  @override
  State<SimulateEventsScreen> createState() => _SimulateEventsScreenState();
}

class _SimulateEventsScreenState extends State<SimulateEventsScreen> {
  final _cycle = TextEditingController(text: 'test-cycle');
  final _customer = TextEditingController(text: 'test-customer');
  final _reply = TextEditingController(text: 'pickup_today');
  String _type = 'delivered';
  String? _state;
  bool _optedOut = false;
  late final ReminderEventHandler _handler = ReminderEventHandler(
    strings: AppScope.of(context).strings,
    onCycleStateChanged: (_, state) => setState(() => _state = state),
    onCustomerOptOut: (_) => setState(() => _optedOut = true),
  );

  @override
  void dispose() {
    _cycle.dispose(); _customer.dispose(); _reply.dispose(); super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    return Scaffold(appBar: AppBackHeader(title: Text(tx(strings.simulateEvents))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _cycle, decoration: InputDecoration(labelText: strings.testCycleId)),
        TextField(controller: _customer, decoration: InputDecoration(labelText: strings.customer)),
        DropdownButtonFormField<String>(initialValue: _type,
          decoration: InputDecoration(labelText: strings.eventType),
          items: [
            DropdownMenuItem(value: 'delivered', child: Text(tx(strings.eventDelivered))),
            DropdownMenuItem(value: 'read', child: Text(tx(strings.eventRead))),
            DropdownMenuItem(value: 'failed', child: Text(tx(strings.eventFailed))),
            DropdownMenuItem(value: 'reply', child: Text(tx(strings.eventReply))),
          ],
          onChanged: (value) => setState(() => _type = value ?? _type)),
        if (_type == 'reply') TextField(controller: _reply,
          decoration: InputDecoration(labelText: strings.eventPayload)),
        const SizedBox(height: 16),
        FilledButton(onPressed: () {
          final applied = _handler.onRefillMessageEvent(cycleId: _cycle.text,
            type: _type, customerId: _customer.text, payload: {'reply': _reply.text});
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
            tx(strings.eventApplied(applied ? _type : strings.duplicateEvent)))));
        }, child: Text(tx(strings.simulate))),
        if (_state != null) Text(tx(_state!)),
        if (_optedOut) Text(tx(strings.optedOutReminder)),
      ]));
  }
}
