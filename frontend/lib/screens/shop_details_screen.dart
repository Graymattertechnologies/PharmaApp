import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/theme/brand_colors.dart';
import '../utils/responsive.dart';
import '../l10n/catalog.dart';
import '../l10n/strings.dart';
import '../utils/plans.dart';

class ShopDetailsScreen extends StatefulWidget {
  const ShopDetailsScreen({super.key, required this.storeId});

  final String storeId;

  @override
  State<ShopDetailsScreen> createState() => _ShopDetailsScreenState();
}

class _ShopDetailsScreenState extends State<ShopDetailsScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _shop;
  Map<String, dynamic>? _owner;
  Map<String, dynamic>? _plan;

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/admin/shops/${widget.storeId}'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('Could not load shop details (${response.statusCode})');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _shop = data['shop'] as Map<String, dynamic>?;
          _owner = data['owner'] as Map<String, dynamic>?;
          _plan = data['plan'] as Map<String, dynamic>?;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not load shop details. Try again.');
      }
      debugPrint('Failed to load shop details: $error');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _editShop() async {
    final shop = _shop;
    if (shop == null) return;
    final address = shop['address'] as Map<String, dynamic>? ?? {};
    final nameController = TextEditingController(
      text: shop['shopName']?.toString(),
    );
    final line1Controller = TextEditingController(
      text: address['line1']?.toString(),
    );
    final line2Controller = TextEditingController(
      text: address['line2']?.toString(),
    );
    final cityController = TextEditingController(
      text: address['city']?.toString(),
    );
    final stateController = TextEditingController(
      text: address['state']?.toString(),
    );
    final postalController = TextEditingController(
      text: address['postalCode']?.toString(),
    );
    final phoneController = TextEditingController(
      text: shop['phoneE164']?.toString(),
    );
    final emailController = TextEditingController(
      text: shop['emailNormalized']?.toString(),
    );
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx('Edit shop')),
        content: SizedBox(
          width: dialogWidth(dialogContext, 440),
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _editField(nameController, 'Shop name'),
                  _editField(line1Controller, 'Address line 1'),
                  _editField(
                    line2Controller,
                    'Address line 2',
                    required: false,
                  ),
                  _editField(cityController, 'City'),
                  _editField(stateController, 'State'),
                  _editField(postalController, 'PIN code'),
                  _editField(phoneController, 'Shop phone'),
                  _editField(emailController, 'Shop email', required: false),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: Text(tx('Save changes')),
          ),
        ],
      ),
    );

    if (saved == true) {
      try {
        final response = await http
            .patch(
              Uri.parse('$_apiBaseUrl/api/admin/shops/${widget.storeId}'),
              headers: ApiSession.headers,
              body: jsonEncode({
                'shopName': nameController.text.trim(),
                'addressLine1': line1Controller.text.trim(),
                'addressLine2': line2Controller.text.trim().isEmpty
                    ? null
                    : line2Controller.text.trim(),
                'city': cityController.text.trim(),
                'state': stateController.text.trim(),
                'postalCode': postalController.text.trim(),
                'phone': phoneController.text.trim(),
                'email': emailController.text.trim().isEmpty
                    ? null
                    : emailController.text.trim(),
              }),
            )
            .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200) {
          throw Exception(
            tx('Could not save shop changes (${response.statusCode})'),
          );
        }
        await _loadDetails();
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tx('Shop details updated'))));
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tx('Update failed: $error'))));
        }
      }
    }

    nameController.dispose();
    line1Controller.dispose();
    line2Controller.dispose();
    cityController.dispose();
    stateController.dispose();
    postalController.dispose();
    phoneController.dispose();
    emailController.dispose();
  }

  Widget _editField(
    TextEditingController controller,
    String label, {
    bool required = true,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label),
        validator: required
            ? (value) =>
                  value == null || value.trim().isEmpty ? 'Required' : null
            : null,
      ),
    );
  }

  Future<void> _reissueAccess() async {
    try {
      final response = await http
          .post(
            Uri.parse(
              '$_apiBaseUrl/api/admin/shops/${widget.storeId}/reissue-access',
            ),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 12));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        throw Exception(data['message'] ?? 'Could not reissue access');
      }
      final password = data['devTempPassword']?.toString();
      final destination = data['destination']?.toString() ?? 'owner';
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.key_rounded, color: Color(0xFF0B4F3A)),
          title: Text(tx('Owner login reissued')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tx('A temporary password was issued for $destination.')),
              if (password != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    tx(password),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tx('The owner must change it after signing in. It is only shown in development mode.'),
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ],
          ),
          actions: [
            if (password != null)
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: password));
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(
                        content: Text(tx('Temporary password copied')),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(tx('Copy')),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(tx('Close')),
            ),
          ],
        ),
      );
      await _loadDetails();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tx('Reissue failed: $error'))));
      }
    }
  }

  Future<void> _changePlan() async {
    final done = await showDialog<String>(
      context: context,
      builder: (_) => _ChangePlanDialog(
        storeId: widget.storeId,
        currentPlan: _plan!['plan'] as Map<String, dynamic>,
        currentEnd: DateTime.tryParse('${_plan!['expiresAt']}')?.toLocal(),
      ),
    );
    if (done == null || !mounted) return;
    await _loadDetails();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tx(done))));
    }
  }

  List<Widget> _planDetails() {
    final current = _plan!;
    final plan = current['plan'] as Map<String, dynamic>;
    final ends = planDate(current['expiresAt']);
    final used = current['medicinesUsed'];
    final limit = plan['maxMedicines'];
    return [
      _detail('Plan', '${tx(plan['name'].toString())} (${planPrice(plan)})'),
      _detail(
        current['expired'] == true ? 'Ended on' : 'Valid until',
        ends.isEmpty ? 'No end date' : ends,
      ),
      _detail('Medicines', limit == null ? '$used' : '$used / $limit'),
      OutlinedButton.icon(
        key: const Key('change_shop_plan'),
        style: _outlined(),
        onPressed: _changePlan,
        icon: const Icon(Icons.edit_outlined),
        label: Text(tx('Change or renew plan')),
      ),
    ];
  }

  Future<void> _toggleShopStatus() async {
    final currentStatus = _shop?['status']?.toString();
    final nextStatus = currentStatus == 'ACTIVE' ? 'SUSPENDED' : 'ACTIVE';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          tx(nextStatus == 'ACTIVE' ? 'Activate shop?' : 'Suspend shop?'),
        ),
        content: Text(
          tx(nextStatus == 'ACTIVE'
              ? 'The owner will be able to use this shop again.'
              : 'The shop record will remain saved, but the account will be suspended.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tx(nextStatus == 'ACTIVE' ? 'Activate' : 'Suspend')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final response = await http
          .patch(
            Uri.parse('$_apiBaseUrl/api/admin/shops/${widget.storeId}/status'),
            headers: ApiSession.headers,
            body: jsonEncode({'status': nextStatus}),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw Exception(
          tx('Could not change shop status (${response.statusCode})'),
        );
      }
      await _loadDetails();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Shop ${nextStatus.toLowerCase()}'))),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tx('Status update failed: $error'))));
      }
    }
  }

  Widget _detail(String label, String? value) {
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tx(label),
            style: const TextStyle(
              color: BrandColors.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 2),
          SelectableText(
            tx(value),
            style: const TextStyle(fontSize: 15, color: BrandColors.ink),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: BrandColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BrandColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: BrandColors.primaryTint,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 18, color: BrandColors.header),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tx(title),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: BrandColors.heading,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 24, color: BrandColors.outline),
            ...children,
          ],
        ),
      ),
    );
  }

  String _formatDate(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed == null) return raw;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${parsed.day} ${months[parsed.month - 1]} ${parsed.year}, '
        '${parsed.hour.toString().padLeft(2, '0')}:'
        '${parsed.minute.toString().padLeft(2, '0')}';
  }

  /// Soft status pill colours and words, as on the Shops list.
  (Color, Color, String) _statusPill(String status) => switch (status) {
    'ACTIVE' => (BrandColors.successBg, BrandColors.successFg, 'Active'),
    'SUSPENDED' => (BrandColors.dangerBg, BrandColors.dangerFg, 'Suspended'),
    'PENDING' => (BrandColors.warningBg, BrandColors.warningFg, 'Pending'),
    _ => (BrandColors.neutralBg, BrandColors.neutralFg, status),
  };

  ButtonStyle _outlined({Color color = BrandColors.header}) =>
      OutlinedButton.styleFrom(
        backgroundColor: BrandColors.surface,
        foregroundColor: color,
        minimumSize: const Size(0, 44),
        side: const BorderSide(color: BrandColors.outlineStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      );

  /// One of the owner actions: icon over a short label, in a white tile.
  Widget _actionTile({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = BrandColors.header,
  }) {
    return Material(
      key: key,
      color: BrandColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: BrandColors.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 6),
              Text(
                tx(label),
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shop = _shop;
    final owner = _owner;
    final address = shop?['address'] as Map<String, dynamic>? ?? {};
    final licence = shop?['licenceDetails'] as Map<String, dynamic>? ?? {};
    final String status = shop?['status']?.toString() ?? 'UNKNOWN';

    final (pillBg, pillFg, pillText) = _statusPill(status);
    final where = [address['city'], address['state']]
        .where((part) => part != null && part.toString().trim().isNotEmpty)
        .join(', ');

    return Scaffold(
      backgroundColor: BrandColors.canvas,
      appBar: AppBar(
        backgroundColor: BrandColors.header,
        foregroundColor: BrandColors.onHeader,
        toolbarHeight: BrandColors.headerHeight,
        title: Text(
          tx('Shop details'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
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
                    style: FilledButton.styleFrom(
                      backgroundColor: BrandColors.header,
                    ),
                    onPressed: _loadDetails,
                    icon: const Icon(Icons.refresh),
                    label: Text(tx('Retry')),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // ---- Summary: who and where, with the status ------------
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: BrandColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: BrandColors.outline),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: BrandColors.primaryTint,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.storefront_rounded,
                          size: 26,
                          color: BrandColors.header,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tx(shop?['shopName']?.toString() ?? 'Medical shop'),
                              style: const TextStyle(
                                color: BrandColors.ink,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (where.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                where,
                                style: const TextStyle(
                                  color: BrandColors.muted,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Container(
                              key: const Key('shop_status_pill'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: pillBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                tx(pillText),
                                style: TextStyle(
                                  color: pillFg,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // ---- Owner actions -------------------------------------
                if (ApiSession.user['role'] == 'SUPER_ADMIN') ...[
                  FilledButton.icon(
                    key: const Key('work_in_shop'),
                    style: FilledButton.styleFrom(
                      backgroundColor: BrandColors.header,
                      foregroundColor: BrandColors.onHeader,
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () {
                      ApiSession.openShop(widget.storeId, shop?['shopName']?.toString() ?? '');
                      Navigator.of(context).pushNamedAndRemoveUntil('/dashboard', (_) => false);
                    },
                    icon: const Icon(Icons.login_rounded),
                    label: Text(tx('Work in this shop')),
                  ),
                  const SizedBox(height: 10),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _actionTile(
                            icon: Icons.edit_outlined,
                            label: 'Edit shop',
                            onTap: _editShop,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _actionTile(
                            icon: shop?['status'] == 'ACTIVE'
                                ? Icons.pause_circle_outline
                                : Icons.play_circle_outline,
                            label: shop?['status'] == 'ACTIVE' ? 'Suspend' : 'Activate',
                            color: shop?['status'] == 'ACTIVE'
                                ? BrandColors.dangerFg
                                : BrandColors.successFg,
                            onTap: _toggleShopStatus,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _actionTile(
                            icon: Icons.key_rounded,
                            label: 'Reissue owner login',
                            onTap: _reissueAccess,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // ---- Owner section -------------------------------------
                _sectionCard(
                  title: tx('Owner & access'),
                  icon: Icons.person_outline,
                  children: [
                    _detail('Owner', owner?['fullName']?.toString()),
                    _detail(
                      'Owner login',
                      owner?['emailNormalized']?.toString() ??
                          owner?['phoneE164']?.toString(),
                    ),
                    _detail('Owner status', owner?['status']?.toString()),
                    _detail(
                      'Preferred language',
                      owner?['language'] == null
                          ? null
                          : languageDisplayName(owner!['language'].toString()),
                    ),
                    _detail(
                      'Password setup',
                      owner?['mustChangePassword'] == true
                          ? 'Temporary password pending'
                          : 'Owner password set',
                    ),
                    _detail('Shop ID', shop?['_id']?.toString()),
                  ],
                ),
                if (_plan != null)
                  _sectionCard(
                    title: tx('Plan'),
                    icon: Icons.workspace_premium_outlined,
                    children: _planDetails(),
                  ),
                // ---- Contact & address section --------------------------
                _sectionCard(
                  title: tx('Contact & address'),
                  icon: Icons.location_on_outlined,
                  children: [
                    _detail('Shop phone', shop?['phoneE164']?.toString()),
                    _detail('Shop email', shop?['emailNormalized']?.toString()),
                    _detail(
                      'Address',
                      [
                            address['line1'],
                            address['line2'],
                            address['city'],
                            address['state'],
                            address['postalCode'],
                            address['country'],
                          ]
                          .where(
                            (part) =>
                                part != null && part.toString().isNotEmpty,
                          )
                          .join(', '),
                    ),
                  ],
                ),
                // ---- Licence & meta section -------------------------------
                _sectionCard(
                  title: tx('Licence & registration'),
                  icon: Icons.verified_outlined,
                  children: [
                    _detail('Drug licence', licence['number']?.toString()),
                    _detail(
                      'Created',
                      _formatDate(shop?['createdAt']?.toString()),
                    ),
                    _detail(
                      'Last updated',
                      _formatDate(shop?['updatedAt']?.toString()),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// Puts the shop's owner on a plan until a chosen day.
class _ChangePlanDialog extends StatefulWidget {
  const _ChangePlanDialog({
    required this.storeId,
    required this.currentPlan,
    this.currentEnd,
  });

  final String storeId;
  final Map<String, dynamic> currentPlan;
  final DateTime? currentEnd;

  @override
  State<_ChangePlanDialog> createState() => _ChangePlanDialogState();
}

class _ChangePlanDialogState extends State<_ChangePlanDialog> {
  static const _apiBaseUrl = _ShopDetailsScreenState._apiBaseUrl;

  List<Map<String, dynamic>>? _plans;
  late String _planId = widget.currentPlan['id'] as String;
  late DateTime _lastDay = _endOf(widget.currentPlan);
  bool _saving = false;
  String? _error;

  /// A new plan runs from today. Renewing the same one adds to the days left.
  DateTime _endOf(Map<String, dynamic> plan) {
    var start = DateUtils.dateOnly(DateTime.now());
    final end = widget.currentEnd;
    if (plan['id'] == widget.currentPlan['id'] &&
        end != null &&
        end.isAfter(start)) {
      start = DateUtils.dateOnly(end);
    }
    return DateUtils.addDaysToDate(start, plan['durationDays'] as int);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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
      final all = (jsonDecode(response.body)['plans'] as List)
          .cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(
        () => _plans = [
          for (final plan in all)
            if (plan['active'] == true || plan['id'] == _planId) plan,
        ],
      );
    } catch (error) {
      debugPrint('Could not load plans: $error');
      if (mounted) setState(() => _error = 'Could not load plans');
    }
  }

  Future<void> _pickDay() async {
    final day = await showDatePicker(
      context: context,
      initialDate: _lastDay,
      firstDate: DateUtils.dateOnly(DateTime.now()),
      lastDate: DateUtils.addDaysToDate(_lastDay, 3650),
    );
    if (day != null && mounted) setState(() => _lastDay = day);
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    String error;
    try {
      final response = await http
          .put(
            Uri.parse('$_apiBaseUrl/api/admin/shops/${widget.storeId}/plan'),
            headers: ApiSession.headers,
            body: jsonEncode({
              'plan': _planId,
              'lastDay': _lastDay.toIso8601String().substring(0, 10),
            }),
          )
          .timeout(const Duration(seconds: 10));
      final message = jsonDecode(response.body)['message'];
      if (response.statusCode == 200 || response.statusCode == 202) {
        if (mounted) {
          Navigator.of(context).pop(
            response.statusCode == 202 ? '$message' : 'Plan updated',
          );
        }
        return;
      }
      error = message is String ? message : 'Could not change the plan';
    } catch (e) {
      debugPrint('Plan change failed: $e');
      error = 'Connection error. Please try again.';
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plans = _plans;
    return AlertDialog(
      title: Text(tx('Change or renew plan')),
      content: SizedBox(
        width: dialogWidth(context, 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (plans == null && _error == null)
              const Center(child: CircularProgressIndicator()),
            if (plans != null) ...[
              DropdownButtonFormField<String>(
                key: const Key('shop_plan_choice'),
                initialValue: _planId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tx('Plan'),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final plan in plans)
                    DropdownMenuItem(
                      value: plan['id'] as String,
                      child: Text(
                        '${tx(plan['name'].toString())} (${planPrice(plan)})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(() {
                  _planId = id!;
                  _lastDay = _endOf(plans.firstWhere((p) => p['id'] == id));
                }),
              ),
              const SizedBox(height: 16),
              InkWell(
                onTap: _pickDay,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: tx('Valid until'),
                    suffixIcon: const Icon(Icons.calendar_today_outlined),
                    border: const OutlineInputBorder(),
                  ),
                  child: Text(planDate(_lastDay)),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                tx(_error!),
                style: const TextStyle(color: Color(0xFFB91C1C)),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tx('Cancel')),
        ),
        FilledButton(
          key: const Key('save_shop_plan'),
          onPressed: plans == null || _saving ? null : _save,
          child: Text(tx('Save')),
        ),
      ],
    );
  }
}
