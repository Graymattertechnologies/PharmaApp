import 'package:flutter/material.dart';
import '../l10n/catalog.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../core/theme/brand_buttons.dart';
import '../core/theme/brand_colors.dart';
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

  ReminderSettings _withMax(int maxReminders) => ReminderSettings(
    reminderTime: _settings.reminderTime,
    quietHoursStart: _settings.quietHoursStart,
    quietHoursEnd: _settings.quietHoursEnd,
    maxRemindersPerCycle: maxReminders,
    minHoursBetweenReminders: _settings.minHoursBetweenReminders,
    defaultLanguage: _settings.defaultLanguage,
    shopName: _settings.shopName,
    sendingMode: _settings.sendingMode,
  );

  static const _heading = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w700,
    color: BrandColors.ink,
  );

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: BrandColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: BrandColors.outline),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  InputDecoration _field(String label) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: color),
    );
    return InputDecoration(
      labelText: tx(label),
      filled: true,
      fillColor: BrandColors.surface,
      border: border(BrandColors.outlineStrong),
      enabledBorder: border(BrandColors.outlineStrong),
      focusedBorder: border(BrandColors.primary),
    );
  }

  /// A box that shows a time and opens the clock when tapped.
  Widget _timeBox(String label, String value, String field) => InkWell(
    key: Key('reminder_time_$field'),
    borderRadius: BorderRadius.circular(12),
    onTap: () => _pickTime(field),
    child: InputDecorator(
      decoration: _field(label).copyWith(
        suffixIcon: const Icon(Icons.schedule, color: BrandColors.primary),
      ),
      child: Text(value, style: const TextStyle(fontSize: 16)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBackHeader(
        backgroundColor: BrandColors.header,
        foregroundColor: BrandColors.onHeader,
        title: Text(
          tx(strings.settings),
          style: BrandColors.appBar.titleTextStyle,
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Column(
                children: [
                  _card([
                    _timeBox(
                      strings.reminderTime,
                      _settings.reminderTime,
                      'reminder',
                    ),
                    const SizedBox(height: 16),
                    Text(tx(strings.quietHours), style: _heading),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _timeBox(
                            strings.quietStart,
                            _settings.quietHoursStart,
                            'start',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _timeBox(
                            strings.quietEnd,
                            _settings.quietHoursEnd,
                            'end',
                          ),
                        ),
                      ],
                    ),
                  ]),
                  _card([
                    Row(
                      children: [
                        Expanded(
                          child: Text(tx(strings.maxPerCycle), style: _heading),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${_settings.maxRemindersPerCycle}',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: BrandColors.header,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: _settings.maxRemindersPerCycle.toDouble(),
                      min: 1,
                      max: 10,
                      divisions: 9,
                      activeColor: BrandColors.header,
                      label: '${_settings.maxRemindersPerCycle}',
                      onChanged: (value) => setState(
                        () => _settings = _withMax(value.round()),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _gap,
                      keyboardType: TextInputType.number,
                      decoration: _field(strings.minimumGapHours),
                    ),
                  ]),
                  _card([
                    TextField(
                      controller: _shop,
                      decoration: _field(strings.shopName),
                    ),
                  ]),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: const BoxDecoration(
              color: BrandColors.surface,
              border: Border(top: BorderSide(color: BrandColors.outline)),
            ),
            child: SafeArea(
              top: false,
              child: FilledButton(
                style: BrandButtons.main(height: 50),
                onPressed: _saving ? null : _save,
                child: Text(tx(strings.saveSettings)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
