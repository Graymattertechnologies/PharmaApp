import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../reminders/reminder_helpers.dart';
import '../widgets/app_back_header.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import 'customer_profile_screen.dart';
import 'udhaar_screen.dart';
import '../l10n/strings.dart';
import '../l10n/catalog.dart';

class AddCustomerScreen extends StatefulWidget {
  const AddCustomerScreen({super.key, this.customerId});
  final String? customerId;
  @override
  State<AddCustomerScreen> createState() => _AddCustomerScreenState();
}

class _AddCustomerScreenState extends State<AddCustomerScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _notes = TextEditingController();
  final _nameFocus = FocusNode();
  final _phoneFocus = FocusNode();
  String _language = 'en';
  bool _agrees = true;
  bool _saving = false;
  bool _phoneTouched = false;
  bool _nameTouched = false;
  bool _checkingPhone = false;
  bool _phoneAvailable = false;
  bool _duplicatePhone = false;
  bool _attemptedSave = false;
  bool _saved = false;
  bool _allowPop = false;
  bool _started = false;
  bool _loadingCustomer = false;
  String? _originalName;
  String? _originalPhone;
  String? _originalAddress;
  String? _originalNotes;
  String? _originalLanguage;
  bool? _originalAgrees;
  String _digits = '';

  bool get _phoneValid => RegExp(r'^[6-9]\d{9}$').hasMatch(_digits);
  bool get _valid => _name.text.trim().isNotEmpty && _phoneValid &&
      !_checkingPhone && !_duplicatePhone;
  bool get _dirty => _name.text != (_originalName ?? '') ||
      _phone.text != (_originalPhone ?? '') || _address.text != (_originalAddress ?? '') ||
      _notes.text != (_originalNotes ?? '') || _language != (_originalLanguage ?? 'en') ||
      _agrees != (_originalAgrees ?? true);

  @override
  void initState() {
    super.initState();
    _phoneFocus.addListener(_onPhoneFocusChanged);
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus && mounted) setState(() => _nameTouched = true);
    });
    _resetForm();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      final customerId = widget.customerId;
      if (customerId != null) _loadForEdit(customerId);
    }
  }

  @override
  void didUpdateWidget(covariant AddCustomerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId) {
      _resetForm();
      _nameTouched = false;
      _attemptedSave = false;
      _phoneTouched = false;
      _started = widget.customerId == null;
      _loadingCustomer = false;
      final customerId = widget.customerId;
      if (customerId != null) _loadForEdit(customerId);
    }
  }

  Future<void> _loadForEdit(String customerId) async {
    setState(() => _loadingCustomer = true);
    try {
      final customer = await AppScope.of(context).api.getCustomer(AppConfig.storeId, customerId);
      if (!mounted) return;
      setState(() {
        _name.text = customer.name;
        _phone.text = customer.mobile ?? '';
        _digits = (customer.mobile ?? '').replaceAll(RegExp(r'\D'), '');
        _address.text = customer.address ?? '';
        _notes.text = customer.notes ?? '';
        _language = customer.reminderLanguage;
        _agrees = customer.whatsappConsent;
        _originalName = _name.text;
        _originalPhone = _phone.text;
        _originalAddress = _address.text;
        _originalNotes = _notes.text;
        _originalLanguage = _language;
        _originalAgrees = _agrees;
        _phoneAvailable = true;
        _loadingCustomer = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _loadingCustomer = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(error.toString()))));
      }
    }
  }

  void _resetForm() {
    _name.clear();
    _phone.clear();
    _address.clear();
    _notes.clear();
    _digits = '';
    _language = 'en';
    _agrees = true;
    _phoneTouched = false;
    _phoneAvailable = false;
    _duplicatePhone = false;
    _originalName = null;
    _originalPhone = null;
    _originalAddress = null;
    _originalNotes = null;
    _originalLanguage = null;
    _originalAgrees = null;
  }

  @override
  void dispose() {
    _phoneFocus.removeListener(_onPhoneFocusChanged);
    _nameFocus.dispose();
    _phoneFocus.dispose();
    _resetForm();
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _onPhoneFocusChanged() {
    if (!_phoneFocus.hasFocus) {
      _phoneTouched = true;
      if (_phoneValid) _checkPhone();
      if (mounted) setState(() {});
    }
  }

  Future<void> _checkPhone() async {
    if (!_phoneValid || _checkingPhone) return;
    final value = _digits;
    setState(() {
      _checkingPhone = true;
      _phoneAvailable = false;
      _duplicatePhone = false;
    });
    try {
      final matches = await AppScope.of(context).api.listCustomers(
        AppConfig.storeId,
        search: value,
        filter: 'all',
      );
      var found = false;
      for (final item in matches.items) {
        final customer = await AppScope.of(context).api.getCustomer(
          AppConfig.storeId,
          item.id,
        );
        if (customer.mobile?.replaceAll(RegExp(r'\D'), '') == value && customer.id != widget.customerId) {
          found = true;
          break;
        }
      }
      if (!mounted || value != _digits) return;
      setState(() {
        _duplicatePhone = found;
        _phoneAvailable = !found;
      });
    } catch (_) {
      if (mounted && value == _digits) {
        setState(() {
          _phoneAvailable = false;
          _duplicatePhone = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Could not check this number. Try again.'))),
        );
      }
    } finally {
      if (mounted && value == _digits) setState(() => _checkingPhone = false);
    }
  }

  Future<void> _openDuplicate() async {
    try {
      final result = await AppScope.of(context).api.listCustomers(
        AppConfig.storeId,
        search: _digits,
        filter: 'all',
      );
      for (final item in result.items) {
        final customer = await AppScope.of(context).api.getCustomer(AppConfig.storeId, item.id);
        if (customer.mobile?.replaceAll(RegExp(r'\D'), '') == _digits && mounted) {
          await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => CustomerProfileScreen(customerId: item.id, initialName: item.name),
          ));
          return;
        }
      }
    } catch (_) {}
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty || _saved) return true;
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(tx('Discard changes?')),
            content: Text(tx('Your customer details have not been saved.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tx('Stay'))),
              FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(tx('Discard'))),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _leave() async {
    if (await _confirmDiscard() && mounted) {
      setState(() => _allowPop = true);
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _testWhatsApp() async {
    if (!_phoneValid) return;
    final result = await openWhatsAppReminder(_digits, '');
    if (!mounted || result == WhatsAppOpenResult.opened) return;
    final strings = AppScope.of(context).strings;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      tx(result == WhatsAppOpenResult.invalidPhone ? strings.invalidPhone : strings.couldNotOpenWhatsApp),
    )));
  }

  Future<void> _save() async {
    setState(() {
      _attemptedSave = true;
      _phoneTouched = true;
    });
    if (!_valid || !_phoneAvailable || _saving || _loadingCustomer) return;
    final strings = AppScope.of(context).strings;
    setState(() => _saving = true);
    try {
      final payload = <String, dynamic>{
        'name': _name.text.trim(),
        'honorific': true,
        'mobile': _digits,
        'whatsapp_same': true,
        'reminder_language': _language,
        'whatsapp_consent': _agrees,
        'address': _address.text.trim().isEmpty ? null : _address.text.trim(),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      };
      final customer = widget.customerId == null
          ? await AppScope.of(context).api.createCustomer(AppConfig.storeId, payload)
          : await AppScope.of(context).api.updateCustomer(AppConfig.storeId, widget.customerId!, payload);
      if (!mounted) return;
      _saved = true;
      if (widget.customerId != null) {
        Navigator.of(context).pop(true);
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => CustomerProfileScreen(customerId: customer.id, initialName: customer.name),
      ));
      messenger.showSnackBar(SnackBar(content: Text(tx(strings.customerSavedAddRefill))));
    } on ApiException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(error.message))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final phoneColor = _duplicatePhone
        ? Colors.amber.shade800
        : (_phoneTouched && !_phoneValid)
            ? Theme.of(context).colorScheme.error
            : _phoneAvailable
                ? Colors.green.shade700
                : Theme.of(context).colorScheme.outline;
    return PopScope(
      canPop: !_dirty || _saved || _allowPop,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && await _confirmDiscard() && mounted) {
          setState(() => _allowPop = true);
          Navigator.of(context).maybePop();
        }
      },
      child: Scaffold(
        appBar: AppBackHeader(title: Text(tx(widget.customerId == null ? strings.addCustomer : strings.editCustomer), style: const TextStyle(fontSize: 14))),
        body: _loadingCustomer ? const Center(child: CircularProgressIndicator()) : ListView(padding: const EdgeInsets.all(12), children: [
          _label('${strings.name} *'),
          TextField(
            key: const Key('customer-name'),
            controller: _name,
            focusNode: _nameFocus,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: tx('Enter customer name'), isDense: true, border: const OutlineInputBorder(),
              errorText: (_nameTouched || _attemptedSave) && _name.text.trim().isEmpty ? 'Name is required' : null,
            ),
          ),
          const SizedBox(height: 10),
          _label('${strings.whatsappNumber} *'),
          Row(children: [
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(border: Border.all(color: phoneColor), borderRadius: BorderRadius.circular(4)),
              child: const Text('+91', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Expanded(child: TextField(
              key: const Key('customer-phone'),
              controller: _phone,
              focusNode: _phoneFocus,
              keyboardType: TextInputType.phone,
              autofillHints: const <String>[],
              maxLength: 10,
              inputFormatters: [
                TextInputFormatter.withFunction((oldValue, newValue) {
                  var text = newValue.text.replaceFirst(RegExp(r'^\+91'), '');
                  text = text.replaceAll(RegExp(r'[\s-]'), '');
                  return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
                }),
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(10),
              ],
              onChanged: (value) {
                setState(() {
                  _digits = value;
                  _phoneTouched = true;
                  _checkingPhone = false;
                  _phoneAvailable = false;
                  _duplicatePhone = false;
                });
                if (_phoneValid) _checkPhone();
              },
              decoration: InputDecoration(
                counterText: '', hintText: tx('Enter your mobile number'), isDense: true,
                border: const OutlineInputBorder(),
                enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: phoneColor)),
                focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: phoneColor, width: 2)),
                errorText: (_phoneTouched || _attemptedSave) && !_phoneValid ? 'Enter a 10-digit mobile number' : null,
              ),
            )),
          ]),
          if (_checkingPhone) const LinearProgressIndicator(),
          if (_duplicatePhone) _phoneBanner(Colors.amber.shade800, 'This number already exists', link: true),
          if (_phoneAvailable) _phoneBanner(Colors.green.shade700, 'Number is available'),
          OutlinedButton(onPressed: _phoneValid ? _testWhatsApp : null, child: Text(tx(strings.testOnWhatsApp))),
          const SizedBox(height: 8),
          _label('Address'),
          TextField(controller: _address, maxLines: 2, decoration: InputDecoration(hintText: tx('Street, area, city'), border: OutlineInputBorder())),
          const SizedBox(height: 10),
          _label('Allergies / notes'),
          TextField(controller: _notes, maxLines: 2, decoration: InputDecoration(hintText: tx('Penicillin allergy'), border: OutlineInputBorder())),
          const SizedBox(height: 10),
          _label(strings.reminderLanguage),
          // Every language offered in Settings; reminders go out in this one.
          DropdownButtonFormField<String>(
            key: const Key('reminder-language'),
            initialValue: kSupportedLanguages.any((l) => l.$1 == _language) ? _language : 'en',
            isExpanded: true,
            decoration: const InputDecoration(border: OutlineInputBorder()),
            items: [
              for (final (code, _, _) in kSupportedLanguages)
                DropdownMenuItem(value: code, child: Text(tx(languageDisplayName(code)))),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _language = value);
            },
          ),
          const SizedBox(height: 4),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tx(strings.customerAgreesToWhatsApp)), value: _agrees, onChanged: (value) => setState(() => _agrees = value)),
        ]),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          SafeArea(top: false, child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(children: [
              Expanded(child: OutlinedButton(onPressed: _saving ? null : _leave, child: Text(tx('Cancel')))),
              const SizedBox(width: 10),
              Expanded(child: SizedBox(height: 48, child: FilledButton(
                key: const Key('save-customer'),
                onPressed: _valid && _phoneAvailable && !_saving && !_loadingCustomer ? _save : null,
                child: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tx('Save customer')),
              ))),
            ]),
          )),
          PharmacyBottomNavigation(strings: strings, selectedIndex: 2, onSelected: (index) async {
            if (!await _confirmDiscard() || !context.mounted) return;
            if (_dirty) _resetForm();
            setState(() => _allowPop = true);
            if (index == 0) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            } else if (index == 2) {
              Navigator.of(context).pop();
            } else if (index == 3) {
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()));
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(strings.openBookNextRelease))));
            }
          }),
        ]),
      ),
    );
  }

  Widget _label(String text) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(tx(text), style: const TextStyle(fontSize: 12)));

  Widget _phoneBanner(Color color, String text, {bool link = false}) => Container(
    margin: const EdgeInsets.only(top: 6, bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
    child: Row(children: [Expanded(child: Text(tx(text), style: TextStyle(color: color))), if (link) TextButton(onPressed: _openDuplicate, child: Text(tx('Open profile')))]),
  );

}
