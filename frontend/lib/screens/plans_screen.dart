import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../l10n/catalog.dart';
import '../utils/plans.dart';
import '../utils/toast.dart';

const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8000',
);
const _green = Color(0xFF0B4F3A);
const _muted = Color(0xFF475569);

/// Super Admin: the plans pharmacy owners can be on.
class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key});

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  List<Map<String, dynamic>>? _plans;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/admin/plans'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('plans ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(
        () => _plans = (data['plans'] as List).cast<Map<String, dynamic>>(),
      );
    } catch (error) {
      debugPrint('Could not load plans: $error');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _edit([Map<String, dynamic>? plan]) async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => PlanEditScreen(plan: plan)),
    );
    if (message == null || !mounted) return;
    AppToast.show(context, tx(message));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final plans = _plans;
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(title: Text(tx('Plans'))),
      body: _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tx('Could not load plans')),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: Text(tx('Retry')),
                  ),
                ],
              ),
            )
          : plans == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    tx('Set what pharmacy owners pay and what they get. To move a shop to another plan, open it from Shops.'),
                    style: const TextStyle(color: _muted),
                  ),
                  const SizedBox(height: 12),
                  for (final plan in plans)
                    _PlanCard(plan: plan, onTap: () => _edit(plan)),
                  const SizedBox(height: 4),
                  FilledButton.icon(
                    key: const Key('add_plan'),
                    onPressed: _edit,
                    icon: const Icon(Icons.add),
                    label: Text(tx('Add plan')),
                  ),
                ],
              ),
            ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.onTap});

  final Map<String, dynamic> plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shops = plan['shopCount'] as int? ?? 0;
    return Card(
      key: Key('plan_${plan['id']}'),
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx(plan['name'].toString()),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Icon(Icons.edit_outlined, size: 20, color: _green),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                planPrice(plan),
                style: const TextStyle(
                  color: _green,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              PlanPoints(plan: plan),
              const Divider(height: 24),
              Text(
                [
                  tx(
                    shops == 1 ? 'Used by 1 shop' : 'Used by $shops shops',
                  ),
                  if (plan['active'] != true) tx('Not offered to new shops'),
                ].join(' · '),
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The medicine limit and the plan's features as a ticked list.
class PlanPoints extends StatelessWidget {
  const PlanPoints({super.key, required this.plan});

  final Map<String, dynamic> plan;

  @override
  Widget build(BuildContext context) {
    final points = [
      planLimit(plan),
      for (final feature in plan['features'] as List? ?? const [])
        tx(feature.toString()),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final point in points)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.check, size: 16, color: Color(0xFF1F7A45)),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(point)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Add or change one plan. Closes with a message once saved.
class PlanEditScreen extends StatefulWidget {
  const PlanEditScreen({super.key, this.plan});

  final Map<String, dynamic>? plan;

  @override
  State<PlanEditScreen> createState() => _PlanEditScreenState();
}

class _PlanEditScreenState extends State<PlanEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _plan = widget.plan;
  late final _name = TextEditingController(text: _plan?['name']?.toString());
  late final _price = TextEditingController(
    text: _plan?['priceInr']?.toString(),
  );
  late final _days = TextEditingController(
    text: (_plan?['durationDays'] ?? 30).toString(),
  );
  late final _limit = TextEditingController(
    text: _plan?['maxMedicines']?.toString(),
  );
  late final _features = TextEditingController(
    text: (_plan?['features'] as List? ?? const []).join('\n'),
  );
  late bool _unlimited = _plan == null || _plan['maxMedicines'] == null;
  late bool _active = _plan?['active'] as bool? ?? true;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _price, _days, _limit, _features]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _featureLines => [
    for (final line in _features.text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  Future<void> _send(
    Future<http.Response> Function(Uri url) request,
    String path,
    String done,
  ) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    try {
      final response = await request(
        Uri.parse('$_apiBaseUrl/api/admin/plans$path'),
      ).timeout(const Duration(seconds: 10));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      // 202: saved on this device, sent once the connection is back.
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (mounted) {
          Navigator.of(context).pop(
            response.statusCode == 202 ? data['message']?.toString() : done,
          );
        }
        return;
      }
      error = data['message'] is String
          ? data['message'] as String
          : 'Could not save the plan';
    } catch (e) {
      debugPrint('Plan save failed: $e');
      error = 'Connection error. Please try again.';
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final body = jsonEncode({
      'name': _name.text.trim(),
      'priceInr': int.parse(_price.text),
      'durationDays': int.parse(_days.text),
      'maxMedicines': _unlimited ? null : int.parse(_limit.text),
      'features': _featureLines,
      'active': _active,
    });
    final id = _plan?['id'];
    await _send(
      (url) => id == null
          ? http.post(url, headers: ApiSession.headers, body: body)
          : http.put(url, headers: ApiSession.headers, body: body),
      id == null ? '' : '/$id',
      'Plan saved',
    );
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx('Delete this plan?')),
        content: Text(tx('No shop uses it. This cannot be undone.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tx('Delete')),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _send(
      (url) => http.delete(url, headers: ApiSession.headers),
      '/${_plan!['id']}',
      'Plan deleted',
    );
  }

  /// A whole number from [min] to [max].
  FormFieldValidator<String> _number(int min, int max) => (value) {
    final number = int.tryParse(value ?? '');
    return number == null || number < min || number > max
        ? tx('Enter a number from $min to $max')
        : null;
  };

  Widget _numberField(
    TextEditingController controller,
    String label,
    FormFieldValidator<String> validator, {
    required String key,
    String? prefix,
    String? helper,
  }) => TextFormField(
    key: Key(key),
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(
      labelText: tx(label),
      prefixText: prefix,
      helperText: helper == null ? null : tx(helper),
      helperMaxLines: 3,
      border: const OutlineInputBorder(),
    ),
    validator: validator,
  );

  @override
  Widget build(BuildContext context) {
    final shops = _plan?['shopCount'] as int? ?? 0;
    const gap = SizedBox(height: 16);
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      appBar: AppBar(title: Text(tx(_plan == null ? 'Add plan' : 'Edit plan'))),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (shops > 0) ...[
                Text(
                  tx(
                    shops == 1
                        ? '1 shop is on this plan. It gets these changes straight away, but keeps its end date.'
                        : '$shops shops are on this plan. They get these changes straight away, but keep their end dates.',
                  ),
                  style: const TextStyle(color: _muted),
                ),
                gap,
              ],
              TextFormField(
                key: const Key('plan_name'),
                controller: _name,
                inputFormatters: [LengthLimitingTextInputFormatter(40)],
                decoration: InputDecoration(
                  labelText: tx('Plan name'),
                  border: const OutlineInputBorder(),
                ),
                validator: (value) => (value ?? '').trim().length < 2
                    ? tx('Enter a plan name')
                    : null,
              ),
              gap,
              _numberField(
                _price,
                'Price',
                _number(0, 1000000),
                key: 'plan_price',
                prefix: '₹ ',
                helper: 'Enter 0 for a free plan',
              ),
              gap,
              _numberField(
                _days,
                'Length in days',
                _number(1, 3650),
                key: 'plan_days',
                helper: '30 for a month, 365 for a year',
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tx('Unlimited medicines')),
                value: _unlimited,
                onChanged: (value) => setState(() => _unlimited = value),
              ),
              if (!_unlimited) ...[
                _numberField(
                  _limit,
                  'Most medicines a shop can have',
                  _number(1, 1000000),
                  key: 'plan_limit',
                  helper:
                      'At the limit, a shop cannot add new medicines. It can still sell and restock the ones it has.',
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('plan_features'),
                controller: _features,
                minLines: 3,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: tx('What the owner gets'),
                  helperText: tx(
                    'One per line. Owners see this list in Settings.',
                  ),
                  helperMaxLines: 2,
                  alignLabelWithHint: true,
                  border: const OutlineInputBorder(),
                ),
                validator: (_) {
                  final lines = _featureLines;
                  if (lines.length > 12) return tx('Use 12 lines or fewer');
                  return lines.any((line) => line.length > 120)
                      ? tx('Keep each line under 120 letters')
                      : null;
                },
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tx('Offer to new shops')),
                value: _active,
                onChanged: (value) => setState(() => _active = value),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  tx(_error!),
                  style: const TextStyle(color: Color(0xFFB91C1C)),
                ),
              ],
              gap,
              FilledButton(
                key: const Key('save_plan'),
                onPressed: _saving ? null : _save,
                child: Text(tx(_saving ? 'Saving...' : 'Save plan')),
              ),
              if (_plan != null && shops == 0 && _plan['id'] != 'TRIAL') ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _saving ? null : _delete,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFB91C1C),
                  ),
                  child: Text(tx('Delete plan')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
