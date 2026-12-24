import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_api_service.dart';
import 'package:pharmacy_app/theme/pharmacy_theme.dart';

import '../../l10n/catalog.dart';

/// English names of the bill's fields, as shown on the form and in the history.
const billFieldNames = <String, String>{
  'supplier_name': 'Supplier name',
  'supplier_gstin': 'Supplier GSTIN',
  'supplier_licence': 'Drug licence numbers',
  'invoice_number': 'Invoice number',
  'invoice_date': 'Invoice date',
  'buyer_name': 'Buyer name',
  'buyer_gstin': 'Buyer GSTIN',
  'po_id': 'Purchase order',
  'prices_include_gst': 'Prices include GST',
  'product_name': 'Medicine name',
  'pack': 'Pack',
  'pack_size': 'Tablets per strip',
  'unit': 'Counted in',
  'strips_per_box': 'Strips per box',
  'hsn_code': 'HSN',
  'manufacturer': 'Manufacturer',
  'batch_number': 'Batch number',
  'expiry_date': 'Expiry date',
  'quantity': 'Billed quantity',
  'free_quantity': 'Free quantity',
  'count': 'Physical count',
  'mrp': 'MRP',
  'rate': 'Rate',
  'discount_percent': 'Discount %',
  'gst_percent': 'GST %',
  'amount': 'Amount',
  'subtotal': 'Subtotal',
  'discount': 'Discount',
  'taxable': 'Taxable value',
  'cgst': 'CGST',
  'sgst': 'SGST',
  'igst': 'IGST',
  'gst': 'GST',
  'adjustments': 'Credit / debit adjustments',
  'rounding': 'Rounding off',
  'grand_total': 'Grand total',
  'total_products': 'Total products',
  'total_quantity': 'Total quantity',
};

const billFlagNames = <String, String>{
  'UNCLEAR_FIELD': 'Unclear field',
  'QUANTITY_MISMATCH': 'Quantity mismatch',
  'MRP_PROBLEM': 'MRP problem',
  'AMOUNT_MISMATCH': 'Amount mismatch',
  'GST_SPLIT_MISMATCH': 'GST split mismatch',
  'ROUNDING_OUT_OF_RANGE': 'Rounding out of range',
  'EXPIRY_PROBLEM': 'Expiry problem',
  'DUPLICATE_BILL': 'Duplicate bill',
};

/// Asks for a reason. Returns null when the person backs out.
Future<String?> askReason(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  List<String> choices = const [],
  bool danger = false,
}) => showDialog<String>(
  context: context,
  builder: (_) => _ReasonDialog(title: title, message: message, action: action, choices: choices, danger: danger),
);

class _ReasonDialog extends StatefulWidget {
  final String title, message, action;
  final List<String> choices;
  final bool danger;

  const _ReasonDialog({
    required this.title,
    required this.message,
    required this.action,
    required this.choices,
    required this.danger,
  });

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tx(widget.title)),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tx(widget.message), style: const TextStyle(fontSize: 13, height: 1.4)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final choice in widget.choices)
                  ActionChip(label: Text(tx(choice)), onPressed: () => setState(() => _reason.text = tx(choice))),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('reason_field'),
              controller: _reason,
              autofocus: true,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tx('Reason'), border: const OutlineInputBorder()),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tx('Cancel'))),
      FilledButton(
        key: const Key('reason_confirm'),
        style: FilledButton.styleFrom(backgroundColor: widget.danger ? CareStockColors.danger : CareStockColors.matcha),
        onPressed: _reason.text.trim().length < 3 ? null : () => Navigator.of(context).pop(_reason.text.trim()),
        child: Text(tx(widget.action)),
      ),
    ],
  );
}

/// The limits used by the checks. Returns true when they were changed.
Future<bool> showBillCheckSettings(BuildContext context, InvoiceApiService api) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _SettingsDialog(api: api),
    ) ??
    false;

class _SettingsDialog extends StatefulWidget {
  final InvoiceApiService api;

  const _SettingsDialog({required this.api});

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  static const _names = <String, String>{
    'line_tolerance': 'Item amount may differ by (₹)',
    'total_tolerance': 'Bill totals may differ by (₹)',
    'rounding_min': 'Lowest rounding off (₹)',
    'rounding_max': 'Highest rounding off (₹)',
    'near_expiry_days': 'Near expiry means within (days)',
  };
  final _fields = {for (final name in _names.keys) name: TextEditingController()};
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final reply = await widget.api.billSettings();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = reply.errorMessage;
      reply.data?.forEach((name, value) => _fields[name]?.text = '$value');
    });
  }

  Future<void> _save() async {
    final values = {for (final e in _fields.entries) e.key: num.tryParse(e.value.text.trim())};
    if (values.values.contains(null)) {
      setState(() => _error = 'Enter a number in every box.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final reply = await widget.api.billSettings(save: values);
    if (!mounted) return;
    if (reply.success) return Navigator.of(context).pop(true);
    setState(() {
      _busy = false;
      _error = reply.errorMessage;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tx('Bill check limits')),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in _names.entries)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextField(
                  key: Key('setting_${e.key}'),
                  controller: _fields[e.key],
                  enabled: !_busy,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(
                    labelText: tx(e.value),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(tx(_error!), style: const TextStyle(color: CareStockColors.danger, fontSize: 12.5)),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tx('Cancel'))),
      FilledButton(key: const Key('save_bill_settings'), onPressed: _busy ? null : _save, child: Text(tx('Save'))),
    ],
  );
}

/// Who changed, accepted or approved what, and when.
Future<void> showBillHistory(BuildContext context, InvoiceApiService api, String invoiceId) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: FutureBuilder<BillReply>(
          future: api.billHistory(invoiceId),
          builder: (context, snapshot) {
            final reply = snapshot.data;
            if (reply == null) {
              return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
            }
            final events = [
              for (final e in (reply.data?['events'] as List? ?? const []))
                if (e is Map) e,
            ];
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              children: [
                Text(tx('Bill history'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                if (events.isEmpty)
                  Text(
                    tx(reply.errorMessage ?? 'Nothing is recorded yet.'),
                    style: const TextStyle(color: CareStockColors.muted),
                  ),
                for (final event in events.reversed) _HistoryRow(event: event),
              ],
            );
          },
        ),
      ),
    );

class _HistoryRow extends StatelessWidget {
  final Map<dynamic, dynamic> event;

  const _HistoryRow({required this.event});

  static String _value(Object? value) => value == null || value == '' ? tx('blank') : '$value';

  String get _text {
    final detail = event['detail'] is Map ? event['detail'] as Map : const {};
    final item = detail['item'] == null ? '' : '${detail['item']}: ';
    final field = tx(billFieldNames[detail['field']] ?? '${detail['field'] ?? ''}');
    return switch (event['action']) {
      'SCANNED' => tx('Bill scanned'),
      'CHANGED' => '$item$field: ${_value(detail['from'])} → ${_value(detail['to'])}',
      'COUNTED' => '$item$field: ${_value(detail['to'])}',
      'ITEM_ADDED' => '${tx('Item added')}: ${_value(detail['item'])}',
      'ITEM_REMOVED' => '${tx('Item removed')}: ${_value(detail['item'])}',
      'ACCEPTED' => '$item${tx('${detail['message']}')}\n${tx('Accepted')}: ${detail['reason']}',
      'APPROVED' => '${tx('Approved')} · ₹${detail['grand_total']}',
      'REJECTED' => '${tx('Rejected')}: ${detail['reason']}',
      'STOCK_ADDED' => '${tx('Stock added')}: ${detail['quantity']}',
      _ => '${event['action']}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final at = DateTime.tryParse('${event['at']}')?.toLocal();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_text, style: const TextStyle(fontSize: 13, color: CareStockColors.ink)),
          Text(
            ['${event['actor']}', if (at != null) DateFormat('dd/MM/yyyy, h:mm a').format(at)].join(' · '),
            style: const TextStyle(fontSize: 11.5, color: CareStockColors.muted),
          ),
        ],
      ),
    );
  }
}
