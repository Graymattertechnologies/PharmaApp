import 'package:flutter/material.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/reminders/reminder_helpers.dart';

import '../customer_order_scope.dart';
import '../data/special_order_models.dart';
import '../widgets/order_widgets.dart';
import '../../../l10n/catalog.dart';

/// Opens the editable message sheet for one notification. Resolves to `true`
/// when a sent message was recorded.
Future<bool> showSendNotificationSheet(
  BuildContext context, {
  required String orderId,
  required MessageKind kind,
  String? customerId,
}) async {
  final scope = context.orderScope;
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => CustomerOrderScope(
      orders: scope.orders,
      storeId: scope.storeId,
      openWhatsApp: scope.openWhatsApp,
      child: Theme(
        data: Theme.of(context),
        child: SendNotificationSheet(
          orderId: orderId,
          kind: kind,
          customerId: customerId,
        ),
      ),
    ),
  );
  return result ?? false;
}

/// Preview -> edit -> open WhatsApp -> "Did you send it?" -> record.
/// Same click-to-chat flow as `lib/reminders/notification_actions.dart`.
class SendNotificationSheet extends StatefulWidget {
  const SendNotificationSheet({
    super.key,
    required this.orderId,
    required this.kind,
    this.customerId,
  });

  final String orderId;
  final MessageKind kind;
  final String? customerId;

  @override
  State<SendNotificationSheet> createState() => _SendNotificationSheetState();
}

class _SendNotificationSheetState extends State<SendNotificationSheet> {
  final _text = TextEditingController();
  MessagePreview? _preview;
  String? _language;
  bool _loading = true;
  bool _busy = false;
  bool _enablingConsent = false;
  String? _error;
  bool _started = false;

  /// Reused if recording fails and the pharmacist taps again with the same text.
  String? _idempotencyKey;
  String? _keyText;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadPreview();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadPreview({String? language}) async {
    final scope = context.orderScope;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final preview = await scope.orders.previewMessage(scope.storeId, widget.orderId, widget.kind, language: language);
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _language = preview.language;
        _text.text = preview.text;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _send() async {
    final s = context.orderStrings;
    final app = context.appStrings;
    final scope = context.orderScope;
    final messenger = ScaffoldMessenger.of(context);
    final preview = _preview!;
    final text = _text.text.trim();
    if (text.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(tx(s.messageEmpty))));
      return;
    }
    // No spinner while WhatsApp opens or the confirmation dialog is up (the dialog is
    // modal, so the button can't be tapped twice); _busy only covers the save below.
    final opened = await scope.openWhatsApp(preview.recipientMobile, text);
    if (!mounted) return;
    if (opened != WhatsAppOpenResult.opened) {
      messenger.showSnackBar(
        SnackBar(content: Text(tx(opened == WhatsAppOpenResult.invalidPhone ? s.invalidPhone : s.whatsappFailed))),
      );
      return;
    }
    final sent = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx(app.didYouSendIt)),
        actions: [
          OutlinedButton(
            key: const Key('special_order_not_sent'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tx(app.notYet)),
          ),
          FilledButton(
            key: const Key('special_order_yes_sent'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tx(app.yesSent)),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (sent != true) {
      messenger.showSnackBar(SnackBar(content: Text(tx(s.notRecorded))));
      return;
    }
    if (_idempotencyKey == null || _keyText != '$_language|$text') {
      _idempotencyKey = scope.orders.newIdempotencyKey('special-order-message');
      _keyText = '$_language|$text';
    }
    setState(() => _busy = true);
    try {
      await scope.orders.recordMessage(
        scope.storeId,
        widget.orderId,
        kind: widget.kind,
        language: _language ?? preview.language,
        text: text,
        idempotencyKey: _idempotencyKey!,
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(tx(s.messageRecorded))));
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      final reason = s.blockedReason(error.code);
      messenger.showSnackBar(SnackBar(content: Text(tx(reason == error.code ? '${s.couldNotSave} ${error.message}' : reason))));
    }
  }

  Future<void> _enableConsent() async {
    final cid = widget.customerId;
    if (cid == null || cid.isEmpty) return;
    final scope = context.orderScope;
    final appApi = context.appApi;
    final s = context.orderStrings;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _enablingConsent = true);
    try {
      await appApi.updateCustomer(scope.storeId, cid, {'whatsapp_consent': true});
      if (!mounted) return;
      await _loadPreview(language: _language);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(tx(s.whatsappConsentEnabled))));
    } on ApiException catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('${s.couldNotSave} ${error.message}')));
    } finally {
      if (mounted) setState(() => _enablingConsent = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.orderStrings;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final preview = _preview;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tx(s.kindLabel(widget.kind)), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(tx(s.kindHint(widget.kind)), style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else if (_error != null)
              StateMessage(
                icon: Icons.cloud_off_rounded,
                title: s.couldNotSave,
                body: _error!,
                actionLabel: s.retry,
                onAction: () => _loadPreview(language: _language),
              )
            else if (preview != null) ...[
              if (!preview.canSend && preview.blockedReason != null) ...[
                StatusBanner(
                  key: const Key('special_order_blocked_banner'),
                  text: s.blockedReason(preview.blockedReason!),
                  tone: BannerTone.error,
                  icon: Icons.block_rounded,
                ),
                if (preview.blockedReason == 'REMINDER_OPTED_OUT' &&
                    widget.customerId != null &&
                    widget.customerId!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('special_order_enable_consent'),
                    onPressed: _enablingConsent ? null : _enableConsent,
                    icon: _enablingConsent
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: Text(tx(s.enableWhatsappConsent)),
                  ),
                ],
                const SizedBox(height: 12),
              ],
              Text(tx(s.messageLanguage), style: t.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                key: const Key('special_order_language'),
                segments: [
                  ButtonSegment(value: 'te', label: Text('తెలుగు')),
                  ButtonSegment(value: 'en', label: Text(tx('English'))),
                ],
                selected: {_language ?? preview.language},
                onSelectionChanged: _busy ? null : (value) => _loadPreview(language: value.first),
              ),
              const SizedBox(height: 16),
              if (preview.recipientMobile != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(tx(s.recipient(preview.recipientMobile!)), style: t.bodySmall),
                ),
              TextField(
                key: const Key('special_order_message_text'),
                controller: _text,
                enabled: preview.canSend && !_busy,
                minLines: 6,
                maxLines: 14,
                maxLength: 1000,
                decoration: InputDecoration(helperText: s.editBeforeSending, alignLabelWithHint: true),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: preview.canSend && !_busy ? () => setState(() => _text.text = preview.text) : null,
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: Text(tx(s.resetText)),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('special_order_open_whatsapp'),
                onPressed: preview.canSend && !_busy ? _send : null,
                icon: _busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send_rounded),
                label: Text(tx(s.openWhatsapp)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
