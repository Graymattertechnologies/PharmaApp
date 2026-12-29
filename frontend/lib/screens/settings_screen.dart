import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api_session.dart';
import '../core/theme/brand_colors.dart';
import '../core/widgets/module_drawer.dart';
import '../core/alerts/alert_center.dart';
import '../l10n/strings.dart';
import '../utils/payments.dart';
import '../utils/plans.dart';
import '../utils/toast.dart';
import '../widgets/action_required_banner.dart';
import '../widgets/app_shell.dart';
import 'plans_screen.dart';
import 'reminder_settings_screen.dart';
import '../l10n/catalog.dart';

/// A sign-in time as "21 Dec, 5:11 pm" in the phone's own time, with the year
/// only when it is not this year. Empty when [value] is not a date.
String formatSessionTime(Object? value, {DateTime? now}) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) return '';
  final local = parsed.toLocal();
  final sameYear = local.year == (now ?? DateTime.now()).year;
  final day = DateFormat(sameYear ? 'd MMM' : 'd MMM yyyy').format(local);
  final time = DateFormat('h:mm a').format(local).toLowerCase();
  return '$day, $time';
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.passwordUpdated = false,
    this.embedded = false,
  });

  final bool passwordUpdated;
  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  final _formKey = GlobalKey<FormState>();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _error;
  List<dynamic> _sessions = [];
  String _selectedLanguage = AppLanguage.current;
  bool _isSavingLanguage = false;
  List<Map<String, dynamic>> _plans = [];
  Map<String, dynamic>? _currentPlan;
  bool _plansFailed = false;

  // Owner payment setup (UPI + QR) and profile photo.
  final _upiIdController = TextEditingController();
  final _payeeNameController = TextEditingController();
  bool _cashEnabled = true;
  bool _onlineEnabled = true;
  String? _staticQrImage;
  String? _profileImage;
  String? _shopId;
  bool _isSavingPayments = false;
  bool _isSavingPhoto = false;

  bool get _isAdmin => ApiSession.user['role'] == 'SUPER_ADMIN';
  bool get _isOwner => ApiSession.user['role'] == 'SHOP_OWNER';

  @override
  void initState() {
    super.initState();
    _profileImage = ApiSession.user['profileImage'] as String?;
    _loadSessions();
    if (!_isAdmin) _loadPlans();
    if (_isOwner) _loadShopPaymentSettings();
  }

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    _upiIdController.dispose();
    _payeeNameController.dispose();
    super.dispose();
  }

  Future<void> _loadShopPaymentSettings() async {
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/shops/me'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 || !mounted) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final shop = data['shop'] as Map<String, dynamic>?;
      final settings = shop?['paymentSettings'] as Map<String, dynamic>?;
      setState(() {
        _shopId = shop?['_id']?.toString();
        _upiIdController.text = settings?['upiId']?.toString() ?? '';
        _payeeNameController.text = settings?['payeeName']?.toString() ?? '';
        _staticQrImage = settings?['qrImage']?.toString();
        _cashEnabled = settings?['cashEnabled'] as bool? ?? true;
        _onlineEnabled = settings?['onlineEnabled'] as bool? ?? true;
      });
    } catch (error) {
      debugPrint('Could not load payment settings: $error');
    }
  }

  // base64 grows ~33%, so 800 KB stays under the API's 1.5 MB data-URL cap.
  Future<String?> _pickImageDataUrl({int maxBytes = 800000}) async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      if (picked.isEmpty) return null;
      final file = picked.single;
      final Uint8List bytes = await file.xFile.readAsBytes();
      if (bytes.length > maxBytes) {
        if (mounted) {
          AppToast.show(
            context,
            tx('Image is too large. Use one under ${maxBytes ~/ 1000} KB.'),
            success: false,
          );
        }
        return null;
      }
      final extension = (file.extension ?? 'png').toLowerCase();
      final mime = extension == 'jpg' || extension == 'jpeg'
          ? 'jpeg'
          : extension == 'webp'
          ? 'webp'
          : 'png';
      return 'data:image/$mime;base64,${base64Encode(bytes)}';
    } catch (error) {
      debugPrint('Image pick failed: $error');
      if (mounted) {
        AppToast.show(context, tx('Could not read that image'), success: false);
      }
      return null;
    }
  }

  Future<void> _savePaymentSettings() async {
    if (_shopId == null) {
      AppToast.show(context, tx('No shop linked to this account'), success: false);
      return;
    }
    final upiId = _upiIdController.text.trim();
    if (upiId.isNotEmpty && !isValidUpiId(upiId)) {
      AppToast.show(
        context,
        tx('Enter a valid UPI ID, for example shop@okhdfcbank'),
        success: false,
      );
      return;
    }
    if (!_cashEnabled && !_onlineEnabled) {
      AppToast.show(
        context,
        tx('Keep cash or online payment turned on'),
        success: false,
      );
      return;
    }
    setState(() => _isSavingPayments = true);
    try {
      final response = await http
          .patch(
            Uri.parse('$_apiBaseUrl/api/shops/$_shopId'),
            headers: ApiSession.headers,
            body: jsonEncode({
              'paymentSettings': {
                'upiId': upiId.isEmpty ? null : upiId,
                'payeeName': _payeeNameController.text.trim().isEmpty
                    ? null
                    : _payeeNameController.text.trim(),
                'qrImage': _staticQrImage,
                'cashEnabled': _cashEnabled,
                'onlineEnabled': _onlineEnabled,
              },
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      if (response.statusCode == 200) {
        AppToast.show(context, tr('paymentSettingsSaved'));
      } else {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        throw Exception(data['message'] ?? 'Could not save payment settings');
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          error.toString().replaceFirst('Exception: ', ''),
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingPayments = false);
    }
  }

  Future<void> _saveProfilePhoto() async {
    setState(() => _isSavingPhoto = true);
    try {
      final response = await http
          .patch(
            Uri.parse('$_apiBaseUrl/api/users/me'),
            headers: ApiSession.headers,
            body: jsonEncode({'profileImage': _profileImage ?? ''}),
          )
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final user = data['user'] as Map<String, dynamic>?;
        if (user != null) setState(() => ApiSession.user = user);
        AppToast.show(context, tr('profilePhotoSaved'));
      } else {
        throw Exception('Could not save photo');
      }
    } catch (error) {
      debugPrint('Profile photo save failed: $error');
      if (mounted) {
        setState(
          () => _profileImage = ApiSession.user['profileImage'] as String?,
        );
        AppToast.show(context, tr('couldNotUpdateProfile'), success: false);
      }
    } finally {
      if (mounted) setState(() => _isSavingPhoto = false);
    }
  }

  Future<void> _loadPlans() async {
    try {
      final response = await http
          .get(Uri.parse('$_apiBaseUrl/api/plans'), headers: ApiSession.headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('plans ${response.statusCode}');
      }
      if (!mounted) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      setState(() {
        _plans = (data['plans'] as List).cast<Map<String, dynamic>>();
        _currentPlan = data['current'] as Map<String, dynamic>?;
        _plansFailed = _currentPlan == null;
      });
    } catch (error) {
      debugPrint('Could not load plan: $error');
      if (mounted) setState(() => _plansFailed = true);
    }
  }

  /// Owners see their plan here; only the Super Admin changes it.
  Widget _buildPlanCard() {
    const icon = Icon(Icons.workspace_premium_outlined);
    if (_isAdmin) {
      return Card(
        child: ListTile(
          key: const Key('settings_plans'),
          leading: icon,
          title: Text(tx('Plans')),
          subtitle: Text(tx('Prices, limits and features for pharmacy owners')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const PlansScreen()),
          ),
        ),
      );
    }
    final current = _currentPlan;
    if (current == null) {
      return Card(
        child: ListTile(
          leading: icon,
          title: Text(tx(tr('plan'))),
          subtitle: Text(
            tx(_plansFailed ? 'Could not load your plan' : 'Loading plan...'),
          ),
          trailing: _plansFailed ? const Icon(Icons.refresh) : null,
          onTap: _plansFailed ? _loadPlans : null,
        ),
      );
    }
    final plan = current['plan'] as Map<String, dynamic>;
    final ends = planDate(current['expiresAt']);
    final others = [
      for (final other in _plans)
        if (other['id'] != plan['id']) other,
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const Key('settings_my_plan'),
        shape: const Border(),
        leading: icon,
        title: Text('${tx(tr('plan'))}: ${tx(plan['name'].toString())}'),
        subtitle: Text(
          ends.isEmpty
              ? planPrice(plan)
              : tx(current['expired'] == true ? 'Ended on $ends' : 'Valid until $ends'),
          style: current['expired'] == true
              ? const TextStyle(color: Color(0xFFB91C1C))
              : null,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            planPrice(plan),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          PlanPoints(plan: plan),
          if (plan['maxMedicines'] != null)
            Text(
              tx('Medicines used: ${current['medicinesUsed']} of ${plan['maxMedicines']}'),
            ),
          if (others.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              tx('Other plans'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final other in others)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${tx(other['name'].toString())} · ${planPrice(other)} · ${planLimit(other)}',
                ),
              ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pushNamed('/support'),
            icon: const Icon(Icons.support_agent_outlined),
            label: Text(tx('Contact support to change plan')),
          ),
        ],
      ),
    );
  }

  Future<void> _loadSessions() async {
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/users/me/sessions'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (mounted) {
          setState(() => _sessions = data['items'] as List<dynamic>? ?? []);
        }
      }
    } catch (error) {
      debugPrint('Could not load sessions: $error');
    }
  }

  Future<void> _signOutOtherSessions() async {
    final others = _sessions
        .where((session) => (session as Map)['current'] != true)
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx('Sign out other devices?')),
        content: Text(
          tx('{} other sign-in(s) will be signed out. '
                  'They will need to sign in again.')
              .replaceFirst('{}', '$others'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tx(tr('cancel'))),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tx('Sign out')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final response = await http
          .post(
            Uri.parse('$_apiBaseUrl/api/users/me/sessions/sign-out-others'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      if (response.statusCode == 200) {
        AppToast.show(context, tx('Signed out of all other devices'));
        await _loadSessions();
      } else {
        AppToast.show(
          context,
          tx('Could not sign out other devices'),
          success: false,
        );
      }
    } catch (_) {
      if (mounted) {
        AppToast.show(
          context,
          tx('Could not sign out other devices'),
          success: false,
        );
      }
    }
  }

  Future<void> _editProfile() async {
    final controller = TextEditingController(
      text: ApiSession.user['fullName'] as String? ?? '',
    );
    var dialogPhoto = _profileImage;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(tx(tr('editProfile'))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.bottomRight,
                children: [
                  _profileAvatar(size: 84, image: decodeDataImage(dialogPhoto)),
                  IconButton.filled(
                    tooltip: tr('changePhoto'),
                    icon: const Icon(Icons.photo_camera_outlined, size: 18),
                    onPressed: () async {
                      final picked = await _pickImageDataUrl(maxBytes: 800000);
                      if (picked != null) {
                        setDialogState(() => dialogPhoto = picked);
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(labelText: tr('fullName')),
              ),
            ],
          ),
          actions: [
            if (dialogPhoto != null)
              TextButton.icon(
                onPressed: () => setDialogState(() => dialogPhoto = null),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(tx(tr('removePhoto'))),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(tx(tr('cancel'))),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(tx(tr('save'))),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final newName = controller.text.trim();
    if (newName.length < 2) {
      if (mounted) {
        AppToast.show(
          context,
          tx('Name must be at least 2 characters'),
          success: false,
        );
      }
      return;
    }
    try {
      final response = await http
          .patch(
            Uri.parse('$_apiBaseUrl/api/users/me'),
            headers: ApiSession.headers,
            body: jsonEncode({
              'fullName': newName,
              'profileImage': dialogPhoto ?? '',
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final user = data['user'] as Map<String, dynamic>?;
        if (user != null && mounted) {
          setState(() {
            ApiSession.user = user;
            _profileImage = user['profileImage'] as String?;
          });
          AppToast.show(context, trf('profileUpdated', {'name': newName}));
        }
      } else {
        throw Exception('Update failed (${response.statusCode})');
      }
    } catch (error) {
      debugPrint('Profile update failed: $error');
      if (mounted) {
        AppToast.show(context, tr('couldNotUpdateProfile'), success: false);
      }
    }
  }

  Widget _profileAvatar({double size = 52, Uint8List? image}) {
    if (image != null) {
      return ClipOval(
        child: Image.memory(
          image,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: const Color(0xFFE2ECE7),
      child: Icon(
        Icons.person_outline,
        size: size * 0.5,
        color: const Color(0xFF0B4F3A),
      ),
    );
  }

  Widget _buildPaymentSettingsCard() {
    final previewUri = buildUpiUri(
      upiId: _upiIdController.text,
      payeeName: _payeeNameController.text,
      amount: null,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_2_rounded, color: Color(0xFF0B4F3A)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tx(tr('paymentSettings')),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tx(tr('paymentSettingsHint')),
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _upiIdController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr('upiId'),
                hintText: tx('shop@okhdfcbank'),
                prefixIcon: const Icon(Icons.account_balance_outlined),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _payeeNameController,
              decoration: InputDecoration(
                labelText: tr('payeeName'),
                border: const OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.payments_outlined),
              title: Text(tx(tr('acceptCash'))),
              value: _cashEnabled,
              onChanged: (value) => setState(() => _cashEnabled = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.qr_code_scanner_rounded),
              title: Text(tx(tr('acceptOnline'))),
              value: _onlineEnabled,
              onChanged: (value) => setState(() => _onlineEnabled = value),
            ),
            if (_onlineEnabled && previewUri != null) ...[
              const Divider(height: 24),
              Center(
                child: Column(
                  children: [
                    QrImageView(
                      data: previewUri,
                      size: 150,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: Color(0xFF0B4F3A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tx(tr('paymentQrPreview')),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await _pickImageDataUrl();
                      if (picked != null) {
                        setState(() => _staticQrImage = picked);
                      }
                    },
                    icon: const Icon(Icons.upload_rounded, size: 18),
                    label: Text(
                      tx(_staticQrImage == null ? tr('uploadQr') : tr('replaceQr')),
                    ),
                  ),
                ),
                if (_staticQrImage != null) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: tr('removePhoto'),
                    onPressed: () => setState(() => _staticQrImage = null),
                    icon: const Icon(Icons.delete_outline),
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      decodeDataImage(_staticQrImage) ?? Uint8List(0),
                      width: 46,
                      height: 46,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _isSavingPayments ? null : _savePaymentSettings,
                icon: _isSavingPayments
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined, size: 18),
                label: Text(tx(tr('savePaymentSettings'))),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Applies the selected language across the whole app after Save is pressed.
  Future<void> _saveLanguage() async {
    setState(() => _isSavingLanguage = true);
    AppLanguage.set(_selectedLanguage);
    ApiSession.userLanguage = _selectedLanguage;
    // Persist on the account when the API supports it; local state always wins.
    try {
      await http
          .patch(
            Uri.parse('$_apiBaseUrl/api/users/me'),
            headers: ApiSession.headers,
            body: jsonEncode({'language': _selectedLanguage}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      // Language still applies locally even when the backend is offline.
    }
    if (mounted) {
      setState(() => _isSavingLanguage = false);
      AppToast.show(
        context,
        trf('languageSaved', {'lang': AppLanguage.labelFor(_selectedLanguage)}),
      );
    }
  }

  Future<void> _changePassword() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await http
          .post(
            Uri.parse('$_apiBaseUrl/api/auth/change-password'),
            headers: ApiSession.headers,
            body: jsonEncode({
              'currentPassword': _currentPasswordController.text,
              'newPassword': _newPasswordController.text,
              'confirmPassword': _confirmPasswordController.text,
            }),
          )
          .timeout(const Duration(seconds: 10));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        final message = data['message'];
        throw Exception(
          message is String ? message : tx('Could not update password'),
        );
      }
      _currentPasswordController.clear();
      _newPasswordController.clear();
      _confirmPasswordController.clear();
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            icon: const Icon(Icons.check_circle_outline),
            title: Text(tx(tr('passwordUpdated'))),
            content: Text(tx(tr('passwordUpdatedMsg'))),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(tx(tr('done'))),
              ),
            ],
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error.toString().replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _signOut() async {
    // Leave at once; telling the server can finish in the background, so a
    // slow or unreachable server never makes Log out look stuck.
    final headers = Map<String, String>.from(ApiSession.headers);
    final hadSession = ApiSession.accessToken != null;
    ApiSession.clear();
    AppFlash.set(tr('loggedOut'));
    if (mounted) {
      Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
    }
    if (hadSession) {
      try {
        await http
            .post(Uri.parse('$_apiBaseUrl/api/auth/logout'), headers: headers)
            .timeout(const Duration(seconds: 5));
      } catch (error) {
        debugPrint('Sign out request failed: $error');
      }
    }
  }

  String? _passwordValidator(String? value) {
    if (value == null || value.length < 12) return 'Use at least 12 characters';
    if (!RegExp(r'[A-Za-z]').hasMatch(value) ||
        !RegExp(r'[0-9]').hasMatch(value)) {
      return 'Include at least one letter and one number';
    }
    return null;
  }

  /// Kinds of alerts that can be turned off one by one.
  static const Map<String, String> _alertKinds = {
    'bills': 'Bills',
    'payments': 'Payments',
    'udhaar': 'Udhaar',
    'stock': 'Stock updates',
    'lowStock': 'Low stock',
    'expiry': 'Expiry',
    'refills': 'Refills',
    'support': 'Support tickets',
  };

  /// Shows the switch at its new place at once; it goes back, with a message,
  /// when the account could not be updated.
  Future<void> _changeAlerts(Future<bool> change) async {
    setState(() {});
    final saved = await change;
    if (!mounted) return;
    setState(() {});
    if (!saved) AppToast.show(context, 'Could not save. Please try again.', success: false);
  }

  Future<void> _changePopups(bool on) async {
    final allowed = await AlertCenter.instance.setPopups(on);
    if (!mounted) return;
    setState(() {});
    if (!allowed) {
      AppToast.show(
        context,
        'The browser is blocking pop-ups from this app. Allow notifications in its site settings.',
        success: false,
      );
    }
  }

  List<Widget> _alertSwitches() {
    final on = ApiSession.notificationsEnabled;
    return [
      SwitchListTile(
        key: const Key('settings_alerts'),
        secondary: const Icon(Icons.notifications_outlined),
        title: Text(tx(tr('notifications'))),
        subtitle: Text(tx('Show in-app activity notifications')),
        value: on,
        onChanged: (v) => _changeAlerts(ApiSession.changeAlertSettings(enabled: v)),
      ),
      SwitchListTile(
        key: const Key('settings_alert_sounds'),
        secondary: const Icon(Icons.volume_up_outlined),
        title: Text(tx(tr('notificationSounds'))),
        value: ApiSession.notificationSoundsEnabled,
        onChanged: on ? (v) => _changeAlerts(ApiSession.changeAlertSettings(sounds: v)) : null,
      ),
      if (AlertCenter.instance.canShowPopups)
        SwitchListTile(
          key: const Key('settings_alert_popups'),
          secondary: const Icon(Icons.desktop_windows_outlined),
          title: Text(tx('Pop-ups on this device')),
          subtitle: Text(tx('While the app is open in another tab or behind other windows')),
          value: AlertCenter.instance.popupsOn,
          onChanged: on ? _changePopups : null,
        ),
      if (on)
        ExpansionTile(
          key: const Key('settings_alert_kinds'),
          leading: const Icon(Icons.tune_outlined),
          title: Text(tx('Choose what to be notified about')),
          children: [
            for (final kind in _alertKinds.entries)
              // A Super Admin gets no shop alerts.
              if (!_isAdmin || kind.key == 'support')
                SwitchListTile(
                  key: Key('settings_alert_${kind.key}'),
                  title: Text(tx(kind.value)),
                  value: ApiSession.alertTypeOn(kind.key),
                  onChanged: (v) =>
                      _changeAlerts(ApiSession.changeAlertSettings(kind: kind.key, kindOn: v)),
                ),
          ],
        ),
    ];
  }

  Widget _buildLanguageCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.language, color: Color(0xFF0B4F3A)),
                const SizedBox(width: 10),
                Text(
                  tx(tr('appLanguage')),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tx(tr('chooseLanguage')),
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (code, label, native) in kSupportedLanguages)
                  ChoiceChip(
                    label: Text(tx(code == 'en' ? label : '$native  ·  $label')),
                    selected: _selectedLanguage == code,
                    selectedColor: const Color(0xFF0B4F3A)
                        .withValues(alpha: 0.18),
                    labelStyle: TextStyle(
                      color: _selectedLanguage == code
                          ? const Color(0xFF0B4F3A)
                          : const Color(0xFF334155),
                      fontWeight: _selectedLanguage == code
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                    side: BorderSide(
                      color: _selectedLanguage == code
                          ? const Color(0xFF0B4F3A)
                          : const Color(0xFFCBD5E1),
                    ),
                    onSelected: (_) => setState(() => _selectedLanguage = code),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed:
                    _isSavingLanguage ||
                        _selectedLanguage == AppLanguage.current
                    ? null
                    : _saveLanguage,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: _isSavingLanguage
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(tx(tr('save'))),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A titled group of rows in one white card, as in most phone settings.
  Widget _group(String title, List<Widget> rows) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: BrandColors.muted,
              ),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0) const Divider(height: 1, indent: 56),
                  row,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// White cards, green icons, buttons and switches: the app's own look.
  ThemeData _settingsTheme(ThemeData base) {
    if (base.brightness == Brightness.dark) return base;
    final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return base.copyWith(
      cardTheme: CardThemeData(
        color: BrandColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: BrandColors.outline),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: BrandColors.header,
        titleTextStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: BrandColors.ink,
        ),
        subtitleTextStyle: TextStyle(fontSize: 12.5, color: BrandColors.muted),
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
        iconColor: BrandColors.header,
        collapsedIconColor: BrandColors.muted,
        textColor: BrandColors.ink,
        collapsedTextColor: BrandColors.ink,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? BrandColors.header : null,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: BrandColors.header,
          foregroundColor: BrandColors.onHeader,
          shape: rounded,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BrandColors.header,
          side: const BorderSide(color: BrandColors.outlineStrong),
          shape: rounded,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: BrandColors.header),
      ),
      dividerTheme: const DividerThemeData(color: BrandColors.outline),
    );
  }

  @override
  Widget build(BuildContext context) {
    final userName = ApiSession.user['fullName'] as String? ?? 'Account';
    final identifier =
        ApiSession.user['emailNormalized'] as String? ??
        ApiSession.user['phoneE164'] as String? ??
        '';

    final showOwnerControls = _isOwner || (widget.embedded && !_isAdmin);
    final settingsBody = Theme(
      data: _settingsTheme(Theme.of(context)),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Pending account steps; the Settings tab shows their count as a badge.
          const ActionRequiredBanner(),
          if (widget.passwordUpdated)
            Card(
              color: const Color(0xFFE6F4F1),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(tr('passwordUpdatedMsg')),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => Navigator.of(
                        context,
                      ).pushNamedAndRemoveUntil('/dashboard', (route) => false),
                      icon: const Icon(Icons.dashboard_outlined),
                      label: Text(tx(tr('goToDashboard'))),
                    ),
                  ],
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  _profileAvatar(
                    size: 56,
                    image: decodeDataImage(_profileImage),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx(ApiSession.user['fullName'] as String? ?? userName),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          tx(identifier.isEmpty ? tr('tapToEditName') : identifier),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton.icon(
                              onPressed: _editProfile,
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              label: Text(tx(tr('editProfile'))),
                            ),
                            TextButton.icon(
                              onPressed: _isSavingPhoto
                                  ? null
                                  : () async {
                                      final picked = await _pickImageDataUrl(
                                        maxBytes: 800000,
                                      );
                                      if (picked == null) return;
                                      setState(() => _profileImage = picked);
                                      await _saveProfilePhoto();
                                    },
                              icon: _isSavingPhoto
                                  ? const SizedBox.square(
                                      dimension: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.add_a_photo_outlined,
                                      size: 16,
                                    ),
                              label: Text(tx(tr('changePhoto'))),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showOwnerControls) ...[
            const SizedBox(height: 8),
            _buildPaymentSettingsCard(),
          ],
          const SizedBox(height: 8),
          _buildPlanCard(),
          const SizedBox(height: 8),
          _buildLanguageCard(),
          const SizedBox(height: 8),
          const SizedBox(height: 8),
          _group(tx('Account & security'), [
          ExpansionTile(
            leading: const Icon(Icons.devices_outlined),
            title: Text(tx(tr('activeSessions'))),
            subtitle: Text(
              tx(trf('activeSessionCount', {'n': '${_sessions.length}'})),
            ),
            children: [
              if (_sessions.isEmpty)
                ListTile(
                  leading: const Icon(Icons.hourglass_empty_outlined),
                  title: Text(tx(tr('noActiveSessions'))),
                )
              else ...[
                if (_sessions.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        key: const Key('sign_out_other_sessions'),
                        onPressed: _signOutOtherSessions,
                        icon: const Icon(Icons.logout, size: 18),
                        label: Text(tx('Sign out other devices')),
                      ),
                    ),
                  ),
                for (final session in _sessions.cast<Map<String, dynamic>>())
                  ListTile(
                    leading: Icon(
                      session['current'] == true
                          ? Icons.smartphone
                          : Icons.devices_other,
                    ),
                    title: Text(
                      (session['deviceLabel'] as String?)?.trim().isNotEmpty ==
                              true
                          ? tx(session['deviceLabel'] as String)
                          : tx('Unknown device'),
                    ),
                    subtitle: Text(
                      session['current'] == true
                          ? '${tx(tr('thisDevice'))} · ${tx('Signed in {}').replaceFirst(
                              '{}',
                              formatSessionTime(
                                session['signedInAt'] ?? session['lastUsedAt'],
                              ),
                            )}'
                          : tx('Last active {}').replaceFirst(
                              '{}',
                              formatSessionTime(session['lastUsedAt']),
                            ),
                    ),
                  ),
              ],
            ],
          ),
          ListTile(
            leading: const Icon(Icons.assignment_turned_in_outlined),
            title: Text(tx('Account setup')),
            subtitle: Text(
              tx('Finish the steps still required for your account'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).pushNamed('/account-setup'),
          ),
          if (_isAdmin)
            ListTile(
              leading: const Icon(Icons.history_rounded),
              title: Text(tx('Activity history')),
              subtitle: Text(tx('Sign-ins, shop changes, bills and stock actions')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pushNamed('/admin-history'),
            ),
          ExpansionTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(tx(tr('changePassword'))),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Form(
                key: _formKey,
                child: Column(
                  children: [
                    if (_error != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            tx(_error!),
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                      ),
                    TextFormField(
                      controller: _currentPasswordController,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: tr('currentPassword'),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword
                              ? 'Show passwords'
                              : 'Hide passwords',
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off
                                : Icons.visibility,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                      validator: (value) =>
                          value == null || value.isEmpty ? 'Required' : null,
                    ),
                    TextFormField(
                      controller: _newPasswordController,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(labelText: tr('newPassword')),
                      validator: _passwordValidator,
                    ),
                    TextFormField(
                      controller: _confirmPasswordController,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: tr('confirmNewPassword'),
                      ),
                      validator: (value) => value != _newPasswordController.text
                          ? 'Passwords do not match'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: _isLoading ? null : _changePassword,
                        child: _isLoading
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(tx(tr('updatePassword'))),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ]),
          // Shop-level settings that used to sit in the dashboard module list.
          if (!_isAdmin)
            _group(tx('Shop'), [
            ListTile(
              key: const Key('settings_shop_details'),
              leading: const Icon(Icons.storefront_outlined),
              title: Text(tx('Shop details')),
              subtitle: Text(tx('Name, address, licence and staff')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pushNamed('/shop'),
            ),
            ListTile(
              key: const Key('settings_reminders'),
              leading: const Icon(Icons.chat_outlined),
              title: Text(tx('Reminder & WhatsApp settings')),
              subtitle: Text(tx('When and how customers are reminded')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ReminderSettingsScreen(),
                ),
              ),
            ),
            ]),
          _group(tx(tr('notifications')), [
          ..._alertSwitches(),
          // Every email the app sent, with the template that triggered it.
          ListTile(
            leading: const Icon(Icons.outbox_outlined),
            title: Text(tx('Email history')),
            subtitle: Text(
              tx('Credentials, welcome and issue emails sent to you'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).pushNamed('/email-history'),
          ),
          ]),
          _group(tx('About'), [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(tx('Terms of Use')),
            onTap: () => Navigator.of(context).pushNamed('/terms'),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(tx('Privacy Policy')),
            onTap: () => Navigator.of(context).pushNamed('/privacy'),
          ),
          ]),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              key: const Key('settings_log_out'),
              leading: const Icon(Icons.logout, color: BrandColors.dangerFg),
              title: Text(
                tx(tr('logOut')),
                style: const TextStyle(
                  color: BrandColors.dangerFg,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onTap: _signOut,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );

    if (!widget.embedded) {
      return AppShell(
        selectedTab: _isAdmin ? AppTab.settings : AppTab.none,
        showProfileButton: false,
        body: settingsBody,
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      drawer: const ModuleDrawer(activeModuleNumber: 0),
      body: Column(
        children: [
          Material(
            color: const Color(0xFF0B4F3A),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Row(
                  children: [
                    Builder(
                      builder: (ctx) => IconButton(
                        tooltip: tx('All Modules'),
                        icon: const Icon(Icons.apps_rounded, color: Colors.white),
                        onPressed: () => Scaffold.of(ctx).openDrawer(),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.local_pharmacy_rounded, color: Colors.white),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tx(tr('appTitle')),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('notifications'),
                      icon: const Icon(
                        Icons.notifications_outlined,
                        color: Colors.white,
                      ),
                      onPressed: () =>
                          Navigator.of(context).pushNamed('/notifications'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: settingsBody),
        ],
      ),
      bottomNavigationBar: showOwnerControls
          ? Container(
              color: Theme.of(context).cardColor,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pushNamed('/new-bill'),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tx('New Bill')),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0B4F3A),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}
