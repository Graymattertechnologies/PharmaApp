import 'package:flutter/material.dart';
import '../l10n/catalog.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../reminders/reminder_helpers.dart';
import '../widgets/app_back_header.dart';

class ReminderSettingsScreen extends StatefulWidget {
  const ReminderSettingsScreen({super.key});
  @override
  State<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends State<ReminderSettingsScreen> {
  final _gap = TextEditingController();
  final _shop = TextEditingController();
  ReminderSettings _settings = ReminderSettingsStore.instance.current;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _fill(_settings);
    ReminderSettingsStore.instance.load().then((value) {
      if (mounted) setState(() { _settings = value; _fill(value); });
    });
  }

  void _fill(ReminderSettings settings) {
    _gap.text = '${settings.minHoursBetweenReminders}';
    _shop.text = settings.shopName;
    if (_shop.text.isEmpty) _shop.text = AppConfig.storeName;
  }

  @override
  void dispose() { _gap.dispose(); _shop.dispose(); super.dispose(); }

  Future<void> _pickTime(String field) async {
    final value = field == 'reminder'
        ? _settings.reminderTime : field == 'start' ? _settings.quietHoursStart : _settings.quietHoursEnd;
    final parts = value.split(':');
    final selected = await showTimePicker(context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])));
    if (selected == null) return;
    final formatted = '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
    setState(() => _settings = ReminderSettings(
      reminderTime: field == 'reminder' ? formatted : _settings.reminderTime,
      quietHoursStart: field == 'start' ? formatted : _settings.quietHoursStart,
      quietHoursEnd: field == 'end' ? formatted : _settings.quietHoursEnd,
      maxRemindersPerCycle: _settings.maxRemindersPerCycle,
      minHoursBetweenReminders: _settings.minHoursBetweenReminders,
      defaultLanguage: _settings.defaultLanguage, shopName: _settings.shopName,
      sendingMode: _settings.sendingMode));
  }

  Future<void> _save() async {
    final gap = int.tryParse(_gap.text);
    if (gap == null || gap < 1 || gap > 168 || _shop.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(AppScope.of(context).strings.settingsError))));
      return;
    }
    setState(() => _saving = true);
    final next = ReminderSettings(reminderTime: _settings.reminderTime,
      quietHoursStart: _settings.quietHoursStart, quietHoursEnd: _settings.quietHoursEnd,
      maxRemindersPerCycle: _settings.maxRemindersPerCycle,
      minHoursBetweenReminders: gap, defaultLanguage: _settings.defaultLanguage,
      shopName: _shop.text.trim(), sendingMode: _settings.sendingMode);
    await ReminderSettingsStore.instance.save(next);
    if (!mounted) return;
    setState(() { _settings = next; _saving = false; });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(AppScope.of(context).strings.settingsSaved))));
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    return Scaffold(appBar: AppBackHeader(title: Text(tx(strings.settings))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        OutlinedButton(onPressed: () => _pickTime('reminder'),
          child: Text('${strings.reminderTime}: ${_settings.reminderTime}')),
        const SizedBox(height: 12),
        Text(tx(strings.quietHours), style: const TextStyle(fontWeight: FontWeight.w600)),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => _pickTime('start'),
            child: Text('${strings.quietStart}: ${_settings.quietHoursStart}'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: () => _pickTime('end'),
            child: Text('${strings.quietEnd}: ${_settings.quietHoursEnd}'))),
        ]),
        const SizedBox(height: 12),
        Text('${strings.maxPerCycle}: ${_settings.maxRemindersPerCycle}'),
        Slider(value: _settings.maxRemindersPerCycle.toDouble(), min: 1, max: 10,
          divisions: 9, label: '${_settings.maxRemindersPerCycle}',
          onChanged: (value) => setState(() => _settings = ReminderSettings(
            reminderTime: _settings.reminderTime, quietHoursStart: _settings.quietHoursStart,
            quietHoursEnd: _settings.quietHoursEnd, maxRemindersPerCycle: value.round(),
            minHoursBetweenReminders: _settings.minHoursBetweenReminders,
            defaultLanguage: _settings.defaultLanguage, shopName: _settings.shopName,
            sendingMode: _settings.sendingMode))),
        TextField(controller: _gap, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: strings.minimumGapHours)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(initialValue: _settings.defaultLanguage,
          decoration: InputDecoration(labelText: strings.defaultLanguage),
          items: [DropdownMenuItem(value: 'te', child: Text(tx(strings.telugu))),
            DropdownMenuItem(value: 'en', child: Text(tx(strings.english)))],
          onChanged: (value) => setState(() => _settings = ReminderSettings(
            reminderTime: _settings.reminderTime, quietHoursStart: _settings.quietHoursStart,
            quietHoursEnd: _settings.quietHoursEnd, maxRemindersPerCycle: _settings.maxRemindersPerCycle,
            minHoursBetweenReminders: _settings.minHoursBetweenReminders,
            defaultLanguage: value ?? _settings.defaultLanguage, shopName: _settings.shopName,
            sendingMode: _settings.sendingMode))),
        TextField(controller: _shop, decoration: InputDecoration(labelText: strings.shopName)),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(initialValue: _settings.sendingMode,
          decoration: InputDecoration(labelText: strings.sendingMode),
          items: [DropdownMenuItem(value: 'click_to_chat', child: Text(tx(strings.clickToChat))),
            DropdownMenuItem(value: 'test', child: Text(tx(strings.testMode)))],
          onChanged: (value) => setState(() => _settings = ReminderSettings(
            reminderTime: _settings.reminderTime, quietHoursStart: _settings.quietHoursStart,
            quietHoursEnd: _settings.quietHoursEnd, maxRemindersPerCycle: _settings.maxRemindersPerCycle,
            minHoursBetweenReminders: _settings.minHoursBetweenReminders,
            defaultLanguage: _settings.defaultLanguage, shopName: _settings.shopName,
            sendingMode: value ?? _settings.sendingMode))),
        const SizedBox(height: 24),
        FilledButton(onPressed: _saving ? null : _save,
          child: Text(tx(strings.saveSettings))),
      ]));
  }
}
