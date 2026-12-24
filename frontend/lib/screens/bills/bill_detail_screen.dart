import 'dart:convert';

import '../../core/offline/offline_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../api_session.dart';
import '../../core/theme/brand_colors.dart';
import '../../utils/money.dart';
import '../../utils/open_html.dart';
import '../../utils/toast.dart';
import '../../widgets/app_shell.dart';
import 'bills_screen.dart';
import '../../l10n/catalog.dart';

const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8000',
);

/// Payment modes a counter takes (PR #15). ONLINE from older bills shows as UPI.
const Map<String, String> paymentModeLabels = {
  'CASH': 'Cash',
  'UPI': 'UPI',
  'CARD': 'Card',
  'BANK': 'Bank transfer',
  'OTHER': 'Other',
  'ONLINE': 'UPI',
};

const Map<String, IconData> _modeIcons = {
  'CASH': Icons.payments_outlined,
  'UPI': Icons.qr_code_2_rounded,
  'ONLINE': Icons.qr_code_2_rounded,
  'CARD': Icons.credit_card_rounded,
  'BANK': Icons.account_balance_outlined,
  'OTHER': Icons.more_horiz_rounded,
};

/// One bill: what was sold, how it was paid, and what is still due.
///
/// Pending money is collected here (full or part, any mode). A payment entered
/// by mistake is reversed with a reason; it stays in the history marked
/// "Reversed" so the record is never lost.
class BillDetailScreen extends StatefulWidget {
  const BillDetailScreen({super.key, required this.billId});

  final String billId;

  @override
  State<BillDetailScreen> createState() => _BillDetailScreenState();
}

class _BillDetailScreenState extends State<BillDetailScreen> {
  Map<String, dynamic>? _bill;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    var response = await request().timeout(const Duration(seconds: 20));
    if (response.statusCode == 401 && await ApiSession.refresh()) {
      response = await request().timeout(const Duration(seconds: 20));
    }
    return response;
  }

  Map<String, dynamic> _decode(http.Response response) =>
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

  Future<void> _load() async {
    try {
      final response = await _send(() => http.get(
            Uri.parse('$_apiBaseUrl/api/bills/${widget.billId}'),
            headers: ApiSession.headers,
          ));
      final data = _decode(response);
      if (response.statusCode != 200) {
        throw Exception(data['message'] ?? 'Could not load the bill');
      }
      if (mounted) {
        setState(() {
          _bill = data['bill'] as Map<String, dynamic>;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _collect() async {
    final bill = _bill!;
    final due = (bill['dueAmount'] as num?)?.toDouble() ?? 0;
    final result = await showModalBottomSheet<_PaymentInput>(
      context: context,
      isScrollControlled: true,
      backgroundColor: BrandColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CollectSheet(due: due),
    );
    if (result == null) return;
    setState(() => _busy = true);
    try {
      final response = await _send(() => http.post(
            Uri.parse('$_apiBaseUrl/api/bills/${widget.billId}/payments'),
            headers: ApiSession.headers,
            body: jsonEncode({
              'amount': result.amount,
              'mode': result.mode,
              if (result.reference.isNotEmpty) 'reference': result.reference,
              // One key per tap, so a retried request never collects twice.
              'idempotencyKey':
                  'pay-${widget.billId}-${DateTime.now().microsecondsSinceEpoch}',
            }),
          ));
      final data = _decode(response);
      if (OfflineSync.wasQueued(response)) {
        if (mounted) {
          AppToast.show(context, tx('Offline: payment of ${rupees(result.amount)} saved and will sync automatically'));
        }
        return;
      }
      if (response.statusCode != 201) {
        throw Exception(data['message'] ?? 'Could not record the payment');
      }
      if (!mounted) return;
      setState(() => _bill = data['bill'] as Map<String, dynamic>);
      AppToast.show(context, tx('${rupees(result.amount)} received'));
    } catch (error) {
      if (mounted) {
        AppToast.show(context, error.toString().replaceFirst('Exception: ', ''),
            success: false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reverse(Map<String, dynamic> payment) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx('Reverse this payment?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${rupees((payment['amount'] as num?) ?? 0)} · '
              '${paymentModeLabels[payment['mode']] ?? payment['mode']}\n'
              'It stays in the history marked "Reversed" and the amount '
              'becomes due again.',
              style: const TextStyle(color: BrandColors.body),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('reverse_reason'),
              controller: reasonController,
              autofocus: true,
              decoration: InputDecoration(
                labelText: tx('Reason'),
                hintText: tx('e.g. Entered the wrong amount'),
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            key: const Key('reverse_confirm'),
            style: FilledButton.styleFrom(backgroundColor: BrandColors.danger),
            onPressed: () {
              final text = reasonController.text.trim();
              if (text.length < 3) return;
              Navigator.of(dialogContext).pop(text);
            },
            child: Text(tx('Reverse')),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null) return;
    setState(() => _busy = true);
    try {
      final response = await _send(() => http.post(
            Uri.parse(
                '$_apiBaseUrl/api/bills/${widget.billId}/payments/${payment['id']}/reverse'),
            headers: ApiSession.headers,
            body: jsonEncode({'reason': reason}),
          ));
      final data = _decode(response);
      if (OfflineSync.wasQueued(response)) {
        if (mounted) AppToast.show(context, tx('Offline: payment reversal saved and will sync automatically'));
        return;
      }
      if (response.statusCode != 200) {
        throw Exception(data['message'] ?? 'Could not reverse the payment');
      }
      if (!mounted) return;
      setState(() => _bill = data['bill'] as Map<String, dynamic>);
      AppToast.show(context, tx('Payment reversed'));
    } catch (error) {
      if (mounted) {
        AppToast.show(context, error.toString().replaceFirst('Exception: ', ''),
            success: false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _invoice() async {
    try {
      final response = await _send(() => http.get(
            Uri.parse('$_apiBaseUrl/api/bills/${widget.billId}/invoice'),
            headers: ApiSession.headers,
          ));
      if (response.statusCode != 200) throw Exception('Could not open the invoice');
      final opened = await openHtmlInNewTab(utf8.decode(response.bodyBytes));
      if (!opened && mounted) {
        AppToast.show(context, tx('Allow pop-ups to open the invoice'), success: false);
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(context, error.toString().replaceFirst('Exception: ', ''),
            success: false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bill = _bill;
    return AppShell(
      selectedTab: AppTab.none,
      showBack: true,
      body: Container(
        color: BrandColors.canvas,
        child: bill == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tx(_error!), style: const TextStyle(color: BrandColors.muted)),
                          TextButton(onPressed: _load, child: Text(tx('Try again'))),
                        ],
                      ),
              )
            : Stack(
                children: [
                  RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 820),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _header(bill),
                                const SizedBox(height: 12),
                                _items(bill),
                                const SizedBox(height: 12),
                                _payments(bill),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_busy)
                    const Positioned.fill(
                      child: ColoredBox(
                        color: Color(0x33FFFFFF),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _card({required Widget child}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: BrandColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: BrandColors.outline),
        ),
        child: child,
      );

  Widget _header(Map<String, dynamic> bill) {
    final total = (bill['total'] as num?) ?? 0;
    final paid = (bill['paidAmount'] as num?) ?? 0;
    final due = (bill['dueAmount'] as num?) ?? 0;
    final created = DateTime.tryParse(bill['createdAt']?.toString() ?? '')?.toLocal();
    final phone = bill['customerPhone']?.toString() ?? '';
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: InkWell(
                            onTap: () {
                              Clipboard.setData(
                                  ClipboardData(text: bill['invoiceNumber']?.toString() ?? ''));
                              AppToast.show(context, tx('Bill number copied'));
                            },
                            child: Text(
                              tx(bill['invoiceNumber']?.toString() ?? ''),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: BrandColors.heading,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        BillStatusBadge(status: bill['paymentStatus']?.toString() ?? ''),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tx([
                        bill['customerName']?.toString() ?? 'Walk-in customer',
                        if (phone.isNotEmpty) phone,
                        if (created != null) billTime(created),
                      ].join(' · ')),
                      style: const TextStyle(fontSize: 13, color: BrandColors.muted),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                key: const Key('bill_invoice'),
                onPressed: _invoice,
                style: OutlinedButton.styleFrom(
                  foregroundColor: BrandColors.header,
                  side: const BorderSide(color: BrandColors.outlineStrong),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.print_outlined, size: 18),
                label: Text(tx('Invoice')),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _money('Total', total, BrandColors.ink),
              _money('Paid', paid, BrandColors.success),
              _money('Due', due, due > 0 ? BrandColors.warningFg : BrandColors.muted),
            ],
          ),
          if (due > 0) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                key: const Key('bill_collect'),
                onPressed: _busy ? null : _collect,
                style: FilledButton.styleFrom(
                  backgroundColor: BrandColors.header,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.payments_rounded),
                label: Text(
                  tx('Collect payment · ${rupees(due)} due'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _money(String label, num value, Color color) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tx(label), style: const TextStyle(fontSize: 12, color: BrandColors.muted)),
            const SizedBox(height: 2),
            Text(
              tx(rupees(value)),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ),
      );

  Widget _items(Map<String, dynamic> bill) {
    final items = bill['items'] as List<dynamic>? ?? const [];
    num value(String key) => (bill[key] as num?) ?? 0;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${items.length} medicine${items.length == 1 ? '' : 's'}',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: BrandColors.heading,
            ),
          ),
          const SizedBox(height: 8),
          for (final raw in items)
            if (raw is Map)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tx(raw['medicineName']?.toString() ?? ''),
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: BrandColors.ink,
                            ),
                          ),
                          Text(
                            tx([
                              '${raw['quantity']} × ${rupees((raw['unitPrice'] as num?) ?? 0)}',
                              if ((raw['batchNumber']?.toString() ?? '').isNotEmpty)
                                'Batch ${raw['batchNumber']}',
                            ].join(' · ')),
                            style: const TextStyle(fontSize: 12, color: BrandColors.muted),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      tx(rupees((raw['lineTotal'] as num?) ?? 0)),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
          const Divider(height: 20, color: BrandColors.outline),
          _line('Subtotal', rupees(value('subtotal'))),
          if (value('discount') > 0) _line('Discount', '− ${rupees(value('discount'))}'),
          if (value('tax') > 0)
            _line('Tax (${(bill['taxPercent'] as num?) ?? 0}%)', rupees(value('tax'))),
          _line('Total', rupees(value('total')), bold: true),
          if ((bill['notes']?.toString() ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Note: ${bill['notes']}',
                style: const TextStyle(fontSize: 12.5, color: BrandColors.body)),
          ],
        ],
      ),
    );
  }

  Widget _line(String label, String value, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(tx(label),
                  style: TextStyle(
                    color: bold ? BrandColors.ink : BrandColors.muted,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
                  )),
            ),
            Text(tx(value),
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                  fontSize: bold ? 16 : 14,
                )),
          ],
        ),
      );

  Widget _payments(Map<String, dynamic> bill) {
    final payments = bill['payments'] as List<dynamic>? ?? const [];
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tx('Payments'),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: BrandColors.heading,
            ),
          ),
          const SizedBox(height: 4),
          if (payments.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(tx('No money received yet — the full amount is udhaar.'),
                  style: TextStyle(color: BrandColors.muted)),
            ),
          for (final raw in payments)
            if (raw is Map<String, dynamic>) _paymentRow(raw),
        ],
      ),
    );
  }

  Widget _paymentRow(Map<String, dynamic> payment) {
    final reversed = payment['status'] == 'REVERSED';
    final mode = payment['mode']?.toString() ?? 'CASH';
    final created = DateTime.tryParse(payment['createdAt']?.toString() ?? '')?.toLocal();
    final detail = [
      paymentModeLabels[mode] ?? mode,
      if (created != null) billTime(created),
      if ((payment['reference']?.toString() ?? '').isNotEmpty) 'Ref ${payment['reference']}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: reversed ? BrandColors.neutralBg : BrandColors.successBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              reversed ? Icons.undo_rounded : (_modeIcons[mode] ?? Icons.payments_outlined),
              size: 19,
              color: reversed ? BrandColors.neutralFg : BrandColors.successFg,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx(rupees((payment['amount'] as num?) ?? 0)),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    decoration: reversed ? TextDecoration.lineThrough : null,
                    color: reversed ? BrandColors.muted : BrandColors.ink,
                  ),
                ),
                Text(tx(detail), style: const TextStyle(fontSize: 12, color: BrandColors.muted)),
                if (reversed)
                  Text(
                    'Reversed: ${payment['reversalReason'] ?? ''}',
                    style: const TextStyle(fontSize: 12, color: BrandColors.dangerFg),
                  ),
              ],
            ),
          ),
          if (!reversed)
            TextButton(
              key: Key('reverse_${payment['id']}'),
              onPressed: _busy ? null : () => _reverse(payment),
              style: TextButton.styleFrom(foregroundColor: BrandColors.danger),
              child: Text(tx('Reverse')),
            ),
        ],
      ),
    );
  }
}

class _PaymentInput {
  const _PaymentInput(this.amount, this.mode, this.reference);
  final double amount;
  final String mode;
  final String reference;
}

/// Bottom sheet: how much was received and how (cash, UPI, card, bank, other).
class _CollectSheet extends StatefulWidget {
  const _CollectSheet({required this.due});

  final double due;

  @override
  State<_CollectSheet> createState() => _CollectSheetState();
}

class _CollectSheetState extends State<_CollectSheet> {
  late final TextEditingController _amount =
      TextEditingController(text: widget.due.toStringAsFixed(2));
  final TextEditingController _reference = TextEditingController();
  String _mode = 'CASH';
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  void _submit() {
    final value = double.tryParse(_amount.text.trim());
    if (value == null || value <= 0) {
      setState(() => _error = 'Enter an amount');
      return;
    }
    if (value > widget.due + 0.001) {
      setState(() => _error = tx('Only ${rupees(widget.due)} is due'));
      return;
    }
    Navigator.of(context).pop(_PaymentInput(value, _mode, _reference.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: BrandColors.outlineStrong,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(tx('Collect payment'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text(tx('${rupees(widget.due)} is due on this bill'),
              style: const TextStyle(color: BrandColors.muted)),
          const SizedBox(height: 14),
          TextField(
            key: const Key('collect_amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            decoration: InputDecoration(
              labelText: tx('Amount received'),
              prefixText: '₹ ',
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final pick in [0.25, 0.5, 1.0])
                ActionChip(
                  label: Text(tx(pick == 1.0 ? 'Full due' : '${(pick * 100).round()}%')),
                  onPressed: () => setState(() {
                    _amount.text = (widget.due * pick).toStringAsFixed(2);
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(tx('Paid by'), style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in const ['CASH', 'UPI', 'CARD', 'BANK', 'OTHER'])
                ChoiceChip(
                  key: Key('collect_mode_$mode'),
                  avatar: Icon(_modeIcons[mode], size: 18,
                      color: _mode == mode ? BrandColors.header : BrandColors.muted),
                  label: Text(tx(paymentModeLabels[mode]!)),
                  selected: _mode == mode,
                  showCheckmark: false,
                  selectedColor: BrandColors.primarySurface,
                  onSelected: (_) => setState(() => _mode = mode),
                ),
            ],
          ),
          if (_mode != 'CASH') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _reference,
              decoration: InputDecoration(
                labelText: tx('Reference (optional)'),
                hintText: tx('UPI / card / transfer reference'),
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              key: const Key('collect_submit'),
              onPressed: _submit,
              style: FilledButton.styleFrom(
                backgroundColor: BrandColors.header,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(tx('Save payment'),
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ),
        ],
      ),
    );
  }
}
