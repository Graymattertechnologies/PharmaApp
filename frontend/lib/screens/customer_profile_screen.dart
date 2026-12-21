import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../api/models.dart';
import '../app_config.dart';
import '../app_scope.dart';
import '../l10n/app_strings.dart';
import '../prescriptions/prescription_file_picker.dart';
import '../prescriptions/prescription_image_file.dart';
import '../reminders/notification_actions.dart';
import '../reminders/reminder_helpers.dart';
import '../widgets/notification_bell.dart';
import '../widgets/app_back_header.dart';
import '../widgets/pharmacy_bottom_navigation.dart';
import '../widgets/state_views.dart';
import 'refills_due_screen.dart';
import 'setup_refill_screen.dart';
import 'add_customer_screen.dart';
import 'messages_log_screen.dart';
import 'udhaar_screen.dart';
import '../l10n/strings.dart';
import '../l10n/catalog.dart';

class CustomerProfileScreen extends StatefulWidget {
  const CustomerProfileScreen({
    super.key,
    required this.customerId,
    required this.initialName,
    this.startPhoneEdit = false,
    this.prescriptionPicker,
  });

  final String customerId;
  final String initialName;
  final bool startPhoneEdit;
  @visibleForTesting
  final Future<PrescriptionImageFile?> Function()? prescriptionPicker;

  @override
  State<CustomerProfileScreen> createState() => _CustomerProfileScreenState();
}

class _CustomerProfileScreenState extends State<CustomerProfileScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  Object? _error;
  Customer? _customer;
  List<Refill> _refills = const [];
  List<PrescriptionRecord> _prescriptions = const [];
  String? _prescriptionLoadError;
  bool _uploadingPrescription = false;
  final Map<String, Future<Uint8List>> _prescriptionThumbnails = {};
  bool _started = false;
  List<Refill>? _pendingProfileReminder;
  String _pendingLanguage = 'en';
  bool _openingReminder = false;
  bool _confirmingProfileReminder = false;
  bool _phoneEditStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      WidgetsBinding.instance.addObserver(this);
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CustomerProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId) {
      _prescriptionThumbnails.clear();
      _customer = null;
      _refills = const [];
      _prescriptions = const [];
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _pendingProfileReminder != null &&
        mounted) {
      _confirmProfileReminderGroup(_pendingProfileReminder!);
    }
  }

  Future<void> _callCustomer() async {
    final customer = _customer;
    if (customer == null) return;
    final success = await openPhoneDialer(customer.mobile);
    if (!mounted) return;
    if (!success) _toast(AppScope.of(context).strings.invalidPhone);
  }

  ReminderCustomerData _profileReminderData(Customer customer) =>
      ReminderCustomerData(
        id: customer.id,
        name: customer.name,
        phone: customer.mobile,
        language: customer.reminderLanguage,
        optedOut: !customer.whatsappConsent,
        refills: _refills
            .map(
              (r) => ReminderRefillData(
                id: r.id,
                medicineName: r.medicineName,
                quantity: r.quantity,
                unit: r.unit,
                repeatDays: r.repeatDays,
                nextDueDate: DateTime.tryParse(r.nextDueDate) ?? DateTime.now(),
                reminderOffsetDays: r.remindOffset,
                status: r.status,
              ),
            )
            .toList(growable: false),
      );

  List<Refill> _profileDueRefills() {
    final customer = _customer;
    if (customer == null) return const [];
    final dueIds = dueRefills(
      _profileReminderData(customer),
      DateTime.now(),
    ).map((r) => r.id).toSet();
    return _refills.where((r) => dueIds.contains(r.id)).toList(growable: false);
  }

  Future<void> _sendProfileReminderGroup() async {
    final customer = _customer;
    if (customer == null || _openingReminder) return;
    final strings = AppScope.of(context).strings;
    final data = _profileReminderData(customer);
    final eligibility = isReminderEligible(data, DateTime.now());
    if (eligibility.reason == ReminderIneligibleReason.optedOut) {
      await _showProfileOptedOut(customer);
      return;
    }
    if (eligibility.reason == ReminderIneligibleReason.invalidPhone) {
      await _showProfileInvalidPhone(customer);
      return;
    }
    final due = _profileDueRefills();
    if (due.isEmpty) return;
    await ReminderSettingsStore.instance.load();
    if (!mounted) return;
    final settings = ReminderSettingsStore.instance.current;
    final message = buildMessage(
      data,
      due
          .map(
            (r) => ReminderRefillData(
              id: r.id,
              medicineName: r.medicineName,
              quantity: r.quantity,
              unit: r.unit,
              repeatDays: r.repeatDays,
              nextDueDate: DateTime.tryParse(r.nextDueDate) ?? DateTime.now(),
              reminderOffsetDays: r.remindOffset,
              status: r.status,
            ),
          )
          .toList(growable: false),
      settings.shopName.isEmpty ? AppConfig.storeName : settings.shopName,
    );
    setState(() => _openingReminder = true);
    _pendingProfileReminder = due;
    _pendingLanguage = customer.reminderLanguage;
    final result = await openWhatsAppReminder(customer.mobile, message);
    if (!mounted) return;
    setState(() => _openingReminder = false);
    if (result != WhatsAppOpenResult.opened) {
      _pendingProfileReminder = null;
      if (result == WhatsAppOpenResult.invalidPhone)
        await _showProfileInvalidPhone(customer);
      else
        _toast(strings.couldNotOpenWhatsApp);
    }
  }

  Future<void> _confirmProfileReminderGroup(List<Refill> refills) async {
    if (_confirmingProfileReminder || refills.isEmpty) return;
    _confirmingProfileReminder = true;
    final strings = AppScope.of(context).strings;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tx(strings.didYouSendIt)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheetContext, true),
                      child: Text(tx(strings.yesSent)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheetContext, false),
                      child: Text(tx(strings.notYet)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    _pendingProfileReminder = null;
    _confirmingProfileReminder = false;
    if (sent != true || !mounted) return;
    try {
      final settings = ReminderSettingsStore.instance.current;
      await AppScope.of(context).api.recordManualCustomerReminder(
        AppConfig.storeId,
        widget.customerId,
        refills.map((r) => r.id).toList(),
        _pendingLanguage,
        'profile-${refills.map((r) => r.id).join('-')}-${refills.map((r) => r.reminderSendCount).reduce((a, b) => a > b ? a : b) + 1}',
        settings.reminderTime,
      );
      if (!mounted) return;
      _toast(strings.remindersRecorded(1));
      await _load();
    } catch (_) {
      if (mounted) _toast(strings.couldNotSaveReminder);
    }
  }

  Future<void> _showProfileOptedOut(Customer customer) async {
    final strings = AppScope.of(context).strings;
    final agrees = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tx(strings.optedOutReminder)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheet, true),
                      child: Text(tx(strings.agreesAgain)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheet, false),
                      child: Text(tx(strings.close)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (agrees == true && mounted) {
      await AppScope.of(context).api.updateCustomer(
        AppConfig.storeId,
        customer.id,
        {'whatsapp_consent': true},
      );
      await _load();
    }
  }

  Future<void> _showProfileInvalidPhone(Customer customer) async {
    final strings = AppScope.of(context).strings;
    final controller = TextEditingController(text: customer.mobile ?? '');
    final updated = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            16 + MediaQuery.viewInsetsOf(sheet).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tx(strings.phoneEditHelp)),
              const SizedBox(height: 8),
              TextField(
                controller: controller,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                decoration: InputDecoration(
                  labelText: strings.whatsappNumber,
                  prefixText: '+91 ',
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () =>
                          Navigator.pop(sheet, controller.text.trim()),
                      child: Text(tx(strings.saveChanges)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: Text(tx(strings.close)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    if (updated == null || !mounted) return;
    final digits = updated.replaceAll(RegExp(r'\D'), '');
    if (!isValidPhone(digits)) {
      _toast(strings.invalidIndianPhone);
      return;
    }
    try {
      await AppScope.of(context).api.updateCustomer(
        AppConfig.storeId,
        customer.id,
        {'mobile': digits, 'whatsapp_same': true},
      );
      await _load();
    } catch (_) {
      if (mounted) _toast(strings.retry);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = AppScope.of(context).api;
      final customer = await api.getCustomer(
        AppConfig.storeId,
        widget.customerId,
      );
      final refills = (await api.listCustomerRefills(
        AppConfig.storeId,
        widget.customerId,
      )).where((refill) => refill.status == 'active').toList();
      List<PrescriptionRecord> prescriptions;
      String? prescriptionError;
      try {
        prescriptions = await api.listCustomerPrescriptions(
          AppConfig.storeId,
          widget.customerId,
        );
      } catch (error) {
        prescriptions = const [];
        prescriptionError = error.toString();
      }
      if (!mounted) return;
      setState(() {
        _customer = customer;
        _refills = refills;
        _prescriptions = List<PrescriptionRecord>.of(prescriptions);
        _prescriptionLoadError = prescriptionError;
        _prescriptionThumbnails.clear();
        _loading = false;
      });
      if (widget.startPhoneEdit && !_phoneEditStarted) {
        _phoneEditStarted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showProfileInvalidPhone(customer);
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _selectPrescriptionPhoto() async {
    if (_uploadingPrescription) return;
    setState(() => _uploadingPrescription = true);
    PrescriptionImageFile? selected;
    try {
      selected = await (widget.prescriptionPicker ?? () => pickPrescriptionImage(context))();
    } on FormatException catch (error) {
      if (mounted) {
        setState(() => _uploadingPrescription = false);
        _toast(error.message);
      }
      return;
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _uploadingPrescription = false);
        _toast(error.code.contains('denied')
            ? 'Permission denied. Allow camera or photo access in Settings and try again.'
            : 'Could not open the image picker. Try again.');
      }
      return;
    } catch (error) {
      if (mounted) {
        setState(() => _uploadingPrescription = false);
        _toast(tx('Could not read the selected image. $error'));
      }
      return;
    }
    if (!mounted || selected == null) {
      if (mounted) setState(() => _uploadingPrescription = false);
      return;
    }
    setState(() => _uploadingPrescription = false);
    final imageFile = selected;
    final bytes = Uint8List.fromList(imageFile.bytes);

    final uploaded = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        var uploading = false;
        String? uploadError;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(tx('Add prescription')),
            content: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tx('Selected prescription'),
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tx(imageFile.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (uploadError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      tx(uploadError!),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (uploading) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Text(tx('Uploading prescription…')),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: uploading
                    ? null
                    : () => Navigator.pop(dialogContext, false),
                child: Text(tx('Cancel')),
              ),
              FilledButton(
                onPressed: uploading
                    ? null
                    : () async {
                        setDialogState(() => uploading = true);
                        try {
                          await AppScope.of(this.context).api
                              .uploadCustomerPrescription(
                                AppConfig.storeId,
                                widget.customerId,
                                filename: imageFile.name,
                                bytes: bytes,
                              );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (error) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              uploading = false;
                              uploadError = error.toString();
                            });
                          }
                        }
                      },
                child: Text(tx(uploadError == null ? 'Upload Prescription' : 'Retry')),
              ),
            ],
          ),
        );
      },
    );
    if (mounted) setState(() => _uploadingPrescription = false);
    if (uploaded == true && mounted) {
      await _load();
      if (mounted) _toast(tx('Prescription uploaded successfully'));
    }
  }

  Future<void> _viewPrescription() async {
    try {
      final image = await AppScope.of(context).api
          .getCustomerPrescriptionPhoto(AppConfig.storeId, widget.customerId);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final size = MediaQuery.of(dialogContext).size;
          return Dialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: size.width * 0.05,
              vertical: size.height * 0.05,
            ),
            child: SizedBox(
              width: size.width * 0.9,
              height: size.height * 0.9,
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(24, 20, 24, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(tx('Prescription'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  Expanded(child: _PrescriptionImageViewer(image: image)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 16, 12),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: Text(tx('Close')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (error) {
      if (mounted) _toast(error.toString());
    }
  }

  Future<Uint8List> _prescriptionThumbnail(String prescriptionId) =>
      _prescriptionThumbnails.putIfAbsent(
        prescriptionId,
        () => AppScope.of(context).api.getCustomerPrescriptionPhoto(
          AppConfig.storeId,
          widget.customerId,
        ),
      );

  Future<void> _removePrescription(PrescriptionRecord prescription, {bool confirm = true}) async {
    if (confirm) {
      final remove = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          content: Text(tx('Remove this prescription?')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tx('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(tx('Remove'))),
          ],
        ),
      );
      if (remove != true) return;
    }
    final oldIndex = _prescriptions.indexOf(prescription);
    if (oldIndex < 0) return;
    setState(() {
      _prescriptions.removeAt(oldIndex);
      _prescriptionThumbnails.remove(prescription.id);
    });
    try {
      await AppScope.of(context).api.deleteCustomerPrescription(
        AppConfig.storeId,
        widget.customerId,
        prescription.id,
      );
      if (mounted) _toast(tx('Prescription removed'));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _prescriptions.insert(oldIndex.clamp(0, _prescriptions.length).toInt(), prescription);
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tx('Could not remove prescription. $error')),
        action: SnackBarAction(
          label: tx('Retry'),
          onPressed: () => _removePrescription(prescription, confirm: false),
        ),
      ));
    }
  }

  Future<void> _addRefill() async {
    final customer = _customer;
    if (customer == null) return;
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SetupRefillScreen(
          customerId: customer.id,
          customerName: customer.name,
          honorific: customer.honorific,
        ),
      ),
    );
    if (created == true) {
      _load();
    }
  }

  Future<void> _removeRefill(Refill refill) async {
    final strings = AppScope.of(context).strings;
    try {
      await AppScope.of(context).api.stopRefill(AppConfig.storeId, refill.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tx(strings.remove))));
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tx(strings.retry))));
      }
    }
  }

  Future<void> _archive() async {
    final scope = AppScope.of(context);
    final strings = scope.strings;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx(strings.archiveCustomer)),
        content: Text(tx(strings.archiveConfirmMessage)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tx(strings.cancel)),
          ),
          FilledButton(
            key: const Key('confirm-archive'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tx(strings.archive)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await scope.api.archiveCustomer(AppConfig.storeId, widget.customerId);
      messenger.showSnackBar(SnackBar(content: Text(tx(strings.customerArchived))));
      navigator.pop(true);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tx(strings.couldNotArchive))));
    }
  }

  Future<void> _restore() async {
    final scope = AppScope.of(context);
    final strings = scope.strings;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final restored = await scope.api.restoreCustomer(
        AppConfig.storeId,
        widget.customerId,
      );
      if (!mounted) return;
      setState(() => _customer = restored);
      messenger.showSnackBar(SnackBar(content: Text(tx(strings.customerRestored))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tx(strings.couldNotArchive))));
    }
  }

  Future<void> _openWhatsAppChat() async {
    final customer = _customer;
    if (customer == null) return;
    final result = await openWhatsAppReminder(customer.mobile, '');
    if (!mounted) return;
    final strings = AppScope.of(context).strings;
    if (result != WhatsAppOpenResult.opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tx(result == WhatsAppOpenResult.invalidPhone
                ? strings.invalidPhone
                : strings.couldNotOpenWhatsApp),
          ),
        ),
      );
    }
  }

  Future<void> _editCustomerDetails() async {
    final updated = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AddCustomerScreen(customerId: widget.customerId),
      ),
    );
    if (updated == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppScope.of(context).strings;
    final archived = _customer?.archived ?? false;
    return Scaffold(
      appBar: AppBackHeader(
        title: Text(tx(_customer?.name ?? strings.customers), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          NotificationBell(
            strings: strings,
            onOpenRefill: (_) => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const RefillsDueScreen()),
            ),
            onOpenDue: (_) => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const RefillsDueScreen()),
            ),
            onOpenCustomer: (id) =>
                ReminderNotificationActions.openCustomerProfile(
                  context,
                  AppScope.of(context).api,
                  id,
                ),
            onFixNumber: (id) =>
                ReminderNotificationActions.openCustomerProfile(
                  context,
                  AppScope.of(context).api,
                  id,
                  editPhone: true,
                ),
            onRetry: (id) => ReminderNotificationActions.retry(
              context,
              AppScope.of(context).api,
              id,
            ),
            onCall: (id) => ReminderNotificationActions.call(
              context,
              AppScope.of(context).api,
              id,
            ),
          ),
          PopupMenuButton<String>(
            key: const Key('customer-overflow'),
            onSelected: (value) {
              if (value == 'archive') {
                _archive();
              } else if (value == 'restore') {
                _restore();
              } else if (value == 'edit') {
                _editCustomerDetails();
              } else if (value == 'messages' && _refills.isNotEmpty) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => MessagesLogScreen(
                      refill: _refills.first,
                      customerId: widget.customerId,
                    ),
                  ),
                );
              }
            },
            itemBuilder: (context) => archived
                ? [
                    PopupMenuItem(
                      key: const Key('restore-action'),
                      value: 'restore',
                      child: Text(tx(strings.restoreCustomer)),
                    ),
                    if (_refills.isNotEmpty)
                      PopupMenuItem(
                        value: 'messages',
                        child: Text(tx(strings.messagesLog)),
                      ),
                  ]
                : [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(tx(strings.editCustomer)),
                    ),
                    PopupMenuItem(
                      key: const Key('archive-action'),
                      value: 'archive',
                      child: Text(tx(strings.archiveCustomer)),
                    ),
                    if (_refills.isNotEmpty)
                      PopupMenuItem(
                        value: 'messages',
                        child: Text(tx(strings.messagesLog)),
                      ),
                  ],
          ),
        ],
      ),
      body: _buildBody(strings),
      bottomNavigationBar: PharmacyBottomNavigation(
        strings: strings,
        selectedIndex: 2,
        onSelected: (index) {
          if (index == 0) {
            Navigator.of(context).popUntil((route) => route.isFirst);
          } else if (index == 2) {
            Navigator.of(context).pop();
          } else if (index == 3) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const UdhaarScreen()),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tx(strings.openBookNextRelease))),
            );
          }
        },
      ),
    );
  }

  Widget _buildBody(AppStrings strings) {
    if (_loading) return LoadingView(label: strings.loading);
    if (_error != null) {
      return ErrorRetryView(
        error: _error!,
        retryLabel: strings.retry,
        onRetry: _load,
      );
    }
    final customer = _customer!;
    final since = _formatMonthYear(customer.createdAt);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (customer.archived) ...[
          Card(
            margin: EdgeInsets.zero,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(
                    Icons.inventory_2_outlined,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx(strings.archived),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            InitialsAvatar(name: customer.name, radius: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx(customer.honorific
                        ? '${customer.name} ${strings.garu}'
                        : customer.name),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tx([
                      if (customer.mobileMasked != null) customer.mobileMasked!,
                      if (since != null) '${strings.regularSince} $since',
                    ].join(' · ')),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          tx(strings.reminderLanguage +
              ': ' +
              languageDisplayName(customer.reminderLanguage)),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _callCustomer,
                icon: const Icon(Icons.call_outlined),
                label: Text(tx(strings.call)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _openWhatsAppChat,
                icon: const Icon(Icons.chat_outlined),
                label: Text(tx(strings.whatsapp)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                tx(strings.regularMedicines),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: customer.archived ? null : _addRefill,
              icon: const Icon(Icons.add),
              label: Text(tx(strings.addRefill)),
            ),
          ],
        ),
        if (_refills.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              tx(strings.noRefillsYet),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          ..._refills.map((refill) => _refillRow(strings, refill)),
        const SizedBox(height: 20),
        _buildReminderPreview(strings, customer),
        const SizedBox(height: 20),
        _buildPrescriptionCard(),
        const SizedBox(height: 16),
        Text(
          tx(strings.udhaarBalance),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            title: Text(
              '₹${customer.outstandingBalance.toStringAsFixed(0)}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            trailing: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => UdhaarDetailsScreen(
                    customerId: customer.id,
                    initialName: customer.name,
                  ),
                ),
              ),
              child: Text(tx(strings.openBook)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPrescriptionCard() {
    final strings = AppScope.of(context).strings;
    final prescriptions = _prescriptions
        .where((record) => record.customerId == widget.customerId && record.photoRef != null)
        .toList(growable: false);
    final canManage = AppConfig.storeRole.toLowerCase() == 'owner';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx('Prescription'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (_prescriptionLoadError != null) ...[
              Text(tx('Could not load prescriptions. $_prescriptionLoadError')),
              TextButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: Text(tx('Retry'))),
            ] else if (prescriptions.isEmpty) ...[
              Text(
                tx(strings.noPrescriptionUploaded),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ] else ...[
              ...prescriptions.map((prescription) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  InkWell(
                    onTap: _viewPrescription,
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: FutureBuilder<Uint8List>(
                        future: _prescriptionThumbnail(prescription.id),
                        builder: (context, snapshot) => snapshot.hasData
                            ? Image.memory(snapshot.data!, fit: BoxFit.cover)
                            : const Center(child: Icon(Icons.description_outlined)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(tx('Prescription'), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  TextButton(
                    onPressed: _viewPrescription,
                    child: Text(tx(strings.viewPrescription)),
                  ),
                  if (canManage) IconButton(
                    tooltip: tx('Remove prescription'),
                    onPressed: () => _removePrescription(prescription),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ]),
              )),
            ],
            if (canManage)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _uploadingPrescription ? null : _selectPrescriptionPhoto,
                  icon: _uploadingPrescription
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(
                    tx(_uploadingPrescription
                        ? strings.uploading
                        : prescriptions.isEmpty
                        ? strings.uploadPrescription
                        : strings.replacePrescription),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReminderPreview(AppStrings strings, Customer customer) {
    final data = _profileReminderData(customer);
    final eligibility = isReminderEligible(data, DateTime.now());
    if (!eligibility.eligible) {
      if (eligibility.reason == ReminderIneligibleReason.noRefills) {
        return const SizedBox.shrink();
      }
      final reason = switch (eligibility.reason) {
        ReminderIneligibleReason.optedOut => strings.optedOutReason,
        ReminderIneligibleReason.invalidPhone => strings.invalidPhoneReason,
        _ => strings.noRefillsYet,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(tx(reason), style: Theme.of(context).textTheme.bodyMedium)],
      );
    }
    final due = _profileDueRefills();
    final settings = ReminderSettingsStore.instance.current;
    final preview = buildMessage(
      data,
      due
          .map(
            (r) => ReminderRefillData(
              id: r.id,
              medicineName: r.medicineName,
              quantity: r.quantity,
              unit: r.unit,
              repeatDays: r.repeatDays,
              nextDueDate: DateTime.tryParse(r.nextDueDate) ?? DateTime.now(),
              reminderOffsetDays: r.remindOffset,
              status: r.status,
            ),
          )
          .toList(growable: false),
      settings.shopName.isEmpty ? AppConfig.storeName : settings.shopName,
    );
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tx(strings.messageReadyToSend),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(tx(preview)),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _sendProfileReminderGroup,
            child: Text(tx(strings.sendReminder)),
          ),
        ),
      ],
    );
  }

  Widget _refillRow(AppStrings strings, Refill refill) {
    final unit = refill.unit;
    final qty = refill.quantity.toStringAsFixed(
      refill.quantity == refill.quantity.roundToDouble() ? 0 : 1,
    );
    final repeat = refill.repeatDays == 30
        ? strings.everyMonth
        : strings.everyNDays(refill.repeatDays);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Icons.medication_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        tx(refill.medicineName),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text('$qty $unit \u00B7 $repeat'),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            tx(_formatDayMonth(refill.nextDueDate)),
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextButton(
            onPressed: () => _removeRefill(refill),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 28),
            ),
            child: Text(tx(strings.remove)),
          ),
        ],
      ),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tx(message))));
  }

  String? _formatMonthYear(String iso) {
    if (iso.isEmpty) return null;
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return null;
    return DateFormat('MMM yyyy').format(parsed.toLocal());
  }

  String _formatDayMonth(String isoDate) {
    final parsed = DateTime.tryParse(isoDate);
    if (parsed == null) return isoDate;
    return DateFormat('d MMM').format(parsed);
  }
}

class _PrescriptionImageViewer extends StatefulWidget {
  const _PrescriptionImageViewer({required this.image});
  final Uint8List image;

  @override
  State<_PrescriptionImageViewer> createState() => _PrescriptionImageViewerState();
}

class _PrescriptionImageViewerState extends State<_PrescriptionImageViewer> {
  final TransformationController _transformationController = TransformationController();

  @override
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
    if (event is PointerScrollEvent) {
        final current = _transformationController.value.getMaxScaleOnAxis();
        final next = (current * (event.scrollDelta.dy < 0 ? 1.15 : 1 / 1.15)).clamp(1.0, 5.0).toDouble();
        _transformationController.value = Matrix4.identity()..scale(next);
      }
    },
    child: InteractiveViewer(
      transformationController: _transformationController,
      minScale: 1,
      maxScale: 5,
      child: SizedBox.expand(child: Image.memory(widget.image, fit: BoxFit.contain)),
    ),
  );
}
