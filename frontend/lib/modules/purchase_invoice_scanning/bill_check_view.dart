import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/bill_check_dialogs.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/bill_image_view.dart';
import 'package:pharmacy_app/modules/purchase_invoice_scanning/invoice_api_service.dart';
import 'package:pharmacy_app/theme/pharmacy_theme.dart';

import '../../core/theme/brand_colors.dart';
import '../../l10n/catalog.dart';

const _numbers = {
  'pack_size',
  'strips_per_box',
  'quantity',
  'free_quantity',
  'count',
  'mrp',
  'rate',
  'discount_percent',
  'gst_percent',
  'amount',
  'subtotal',
  'discount',
  'taxable',
  'cgst',
  'sgst',
  'igst',
  'gst',
  'adjustments',
  'rounding',
  'grand_total',
  'total_products',
  'total_quantity',
};
const _whole = {'count', 'total_products'};

/// A bill opened on its own page, from the list of bills.
class BillCheckPage extends StatelessWidget {
  final InvoiceApiService api;
  final String invoiceId;

  const BillCheckPage({super.key, required this.api, required this.invoiceId});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CareStockColors.background,
    appBar: AppBar(
      backgroundColor: BrandColors.header,
      foregroundColor: Colors.white,
      title: Text(tx('Check supplier bill')),
    ),
    body: BillCheckView(
      api: api,
      invoiceId: invoiceId,
      onDone: (message) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tx(message))));
        Navigator.of(context).pop(true);
      },
      onOpenBill: (id) => Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => BillCheckPage(api: api, invoiceId: id),
        ),
      ),
    ),
  );
}

/// Check a supplier bill: correct the scan, count the strips, and approve it.
///
/// Every figure and flag comes from the server, which runs all checks again
/// after each change. This screen only shows them.
class BillCheckView extends StatefulWidget {
  final InvoiceApiService api;
  final String invoiceId;

  /// The scan result, when it is already here. Otherwise the bill is loaded.
  final Map<String, dynamic>? initial;

  /// The bill was approved, rejected or discarded.
  final void Function(String message) onDone;
  final void Function(String invoiceId) onOpenBill;
  final VoidCallback? onDiscard;
  final VoidCallback? onDeleteDraft;

  const BillCheckView({
    super.key,
    required this.api,
    required this.invoiceId,
    required this.onDone,
    required this.onOpenBill,
    this.initial,
    this.onDiscard,
    this.onDeleteDraft,
  });

  @override
  State<BillCheckView> createState() => _BillCheckViewState();
}

/// The catalogue's suggestions for one item, and what was chosen.
class _Match {
  List<CatalogueSuggestion> suggestions;
  String? chosen;
  bool open = false;

  _Match(this.suggestions);
}

class _BillCheckViewState extends State<BillCheckView> {
  Map<String, dynamic>? _bill;
  Map<String, dynamic> _form = {};
  Map<String, dynamic> _check = {};
  final Map<String, String> _accepted = {};
  final Map<String, TextEditingController> _fields = {};
  final Map<String, String> _invalid = {};
  final Map<String, _Match> _matches = {};
  final _flagsKey = GlobalKey();

  String? _error;
  bool _loading = true;
  bool _reading = false;
  bool _checking = false;
  bool _busy = false;
  bool _showImage = true;
  bool _showAllTotals = false;
  int _checkNumber = 0;
  int _added = 0;
  Timer? _wait;
  BillPlace? _place;

  /// Room for the fields of one card. Phones get two equal columns.
  double _room = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _open(widget.initial!);
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  // ── Loading ────────────────────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    var reply = await widget.api.fetchBill(widget.invoiceId);
    if (mounted && reply.success && reply.data!['needs_scan'] == true) {
      // Saved before bills were checked this way: read its photo now.
      setState(() => _reading = true);
      reply = await widget.api.scanBill(widget.invoiceId);
    }
    if (!mounted) return;
    setState(() {
      _loading = _reading = false;
      if (reply.success) {
        _open(reply.data!);
      } else {
        _error = reply.errorMessage;
      }
    });
  }

  void _open(Map<String, dynamic> bill) {
    _loading = false;
    _bill = bill;
    _form = jsonDecode(jsonEncode(bill['form'] ?? {})) as Map<String, dynamic>;
    _form['items'] ??= <dynamic>[];
    _form['printed'] ??= <String, dynamic>{};
    _check = (bill['check'] as Map?)?.cast<String, dynamic>() ?? {};
    _accepted
      ..clear()
      ..addEntries([
        for (final a in (bill['accepted'] as List? ?? const []))
          if (a is Map) MapEntry('${a['key']}', '${a['reason']}'),
      ]);
    for (final field in _fields.values) {
      field.dispose();
    }
    _fields.clear();
    _invalid.clear();
    if (!_closed) unawaited(_matchCatalogue());
  }

  List<Map<String, dynamic>> get _items => [
    for (final item in _form['items'] as List) (item as Map).cast<String, dynamic>(),
  ];
  Map<String, dynamic> get _printed => (_form['printed'] as Map).cast<String, dynamic>();
  List<Map<String, dynamic>> get _flags => [
    for (final flag in (_check['flags'] as List? ?? const [])) (flag as Map).cast<String, dynamic>(),
  ];
  Map<String, dynamic> get _totals => (_check['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
  bool get _closed => _bill?['status'] == 'APPROVED' || _bill?['status'] == 'REJECTED';
  bool _isAccepted(Map<String, dynamic> flag) =>
      flag['can_accept'] == true && (_accepted.containsKey(flag['key']) || _bill?['status'] == 'APPROVED');
  int get _openFlags => _flags.where((flag) => !_isAccepted(flag)).length;
  int get _missingCounts => (_check['missing_counts'] as List? ?? const []).length;
  bool get _ready => !_checking && _invalid.isEmpty && _check.isNotEmpty && _openFlags == 0 && _missingCounts == 0;

  // ── Editing ────────────────────────────────────────────────────────────────

  Map<String, dynamic> _holder(String lineId, String field) {
    if (lineId == 'printed') return _form['printed'] as Map<String, dynamic>;
    if (lineId.isEmpty) return _form;
    return (_form['items'] as List).cast<Map<String, dynamic>>().firstWhere((item) => item['line_id'] == lineId);
  }

  /// The value as staff write it: dates as on Indian bills, plain numbers.
  static String _show(Object? value) {
    if (value == null) return '';
    final day = RegExp(r'^(\d{4})-(\d{2})(?:-(\d{2}))?$').firstMatch('$value');
    if (day != null) {
      return day.group(3) == null
          ? '${day.group(2)}/${day.group(1)!.substring(2)}'
          : '${day.group(3)}/${day.group(2)}/${day.group(1)}';
    }
    if (value is double && value == value.roundToDouble()) return value.toStringAsFixed(0);
    return '$value';
  }

  /// The scan's own value, when staff have changed it.
  String? _scanned(String lineId, String field) {
    final scan = _bill?['scan_form'];
    if (scan is! Map || field == 'count') return null;
    Object? holder = scan;
    if (lineId == 'printed') {
      holder = scan['printed'];
    } else if (lineId.isNotEmpty) {
      holder = (scan['items'] as List).cast<Map>().where((item) => item['line_id'] == lineId).firstOrNull;
    }
    if (holder is! Map) return null;
    final before = holder[field];
    if (_show(before) == _show(_holder(lineId, field)[field])) return null;
    return before == null || before == '' ? tx('blank') : _show(before);
  }

  void _edit(String lineId, String field, String text) {
    final key = '$lineId|$field';
    final clean = text.trim();
    Object? value = clean.isEmpty ? null : clean;
    _invalid.remove(key);
    if (clean.isNotEmpty && _numbers.contains(field)) {
      value = _whole.contains(field) ? int.tryParse(clean) : double.tryParse(clean.replaceAll(',', ''));
      if (value == null) _invalid[key] = _whole.contains(field) ? 'Enter a whole number' : 'Enter a number';
    } else if (clean.isNotEmpty && field == 'invoice_date') {
      value = _date(clean);
      if (value == null) _invalid[key] = 'Use DD/MM/YYYY';
    } else if (clean.isNotEmpty && field == 'expiry_date') {
      value = _expiry(clean);
      if (value == null) _invalid[key] = 'Use MM/YY';
    }
    if (!_invalid.containsKey(key)) {
      final holder = _holder(lineId, field);
      holder[field] = value;
      if (field == 'rate') holder['rate_from_amount'] = false;
    }
    _recheck();
  }

  void _set(String lineId, String field, Object? value) {
    _holder(lineId, field)[field] = value;
    _fields['$lineId|$field']?.text = _show(value);
    _recheck(now: true);
  }

  static String? _date(String text) {
    final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(text);
    final local = RegExp(r'^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4})$').firstMatch(text);
    if (iso == null && local == null) return null;
    final parts = [for (var i = 1; i <= 3; i++) int.parse((iso ?? local)!.group(i)!)];
    final day = iso != null ? DateTime(parts[0], parts[1], parts[2]) : DateTime(parts[2], parts[1], parts[0]);
    final right = iso != null
        ? day.month == parts[1] && day.day == parts[2]
        : day.month == parts[1] && day.day == parts[0];
    return right ? DateFormat('yyyy-MM-dd').format(day) : null;
  }

  static String? _expiry(String text) {
    final short = RegExp(r'^(\d{1,2})[/.\-](\d{2}|\d{4})$').firstMatch(text);
    final iso = RegExp(r'^(20\d{2})-(\d{1,2})$').firstMatch(text);
    if (short == null && iso == null) return _date(text);
    final month = int.parse((short?.group(1) ?? iso?.group(2))!);
    var year = int.parse((short?.group(2) ?? iso?.group(1))!);
    if (year < 100) year += 2000;
    return month < 1 || month > 12 ? null : '$year-${month.toString().padLeft(2, '0')}';
  }

  /// Run every check again on the server, shortly after the last key press.
  void _recheck({bool now = false}) {
    _wait?.cancel();
    _checkNumber++;
    setState(() => _checking = true);
    if (_invalid.isEmpty) _wait = Timer(Duration(milliseconds: now ? 0 : 500), _runCheck);
  }

  Future<void> _runCheck() async {
    final number = _checkNumber;
    final reply = await widget.api.checkBill(widget.invoiceId, _form);
    if (!mounted || number != _checkNumber) return;
    setState(() {
      _checking = !reply.success;
      _error = reply.success ? null : reply.errorMessage;
      if (reply.success) _check = reply.data!;
    });
  }

  void _addItem() {
    (_form['items'] as List).add(<String, dynamic>{
      'line_id': 'NEW-${DateTime.now().microsecondsSinceEpoch}-${_added++}',
      'unit': 'strip',
      'free_quantity': 0,
      'discount_percent': 0,
    });
    _recheck(now: true);
  }

  void _removeItem(String lineId) {
    (_form['items'] as List).removeWhere((item) => (item as Map)['line_id'] == lineId);
    _invalid.removeWhere((key, _) => key.startsWith('$lineId|'));
    _recheck(now: true);
  }

  // ── Medicine catalogue ─────────────────────────────────────────────────────

  /// Suggest catalogue medicines. A clear winner is filled in (the bill's own
  /// text stays shown below it); close calls wait for staff.
  Future<void> _matchCatalogue() async {
    final items = [
      for (final item in _items)
        if ('${item['bill_text'] ?? ''}'.isNotEmpty) item,
    ];
    if (items.isEmpty) return;
    final found = await widget.api.matchCatalogue([for (final item in items) '${item['bill_text']}']);
    if (!mounted || found == null || found.length != items.length) return;
    var changed = false;
    for (final (index, item) in items.indexed) {
      final id = '${item['line_id']}';
      if (!_items.any((now) => now['line_id'] == id)) continue;
      final match = _Match(found[index].suggestions);
      final untouched = item['product_name'] == item['bill_text'];
      // On a saved draft the bill's own text was kept on purpose.
      if (untouched && _bill?['is_saved'] != true && found[index].autoSelect && match.suggestions.isNotEmpty) {
        match.chosen = match.suggestions.first.name;
        _holder(id, 'product_name')['product_name'] = match.chosen;
        _fields['$id|product_name']?.text = match.chosen!;
        changed = true;
      } else if (!untouched) {
        match.chosen = '${item['product_name']}';
      } else {
        match.open = match.suggestions.isNotEmpty;
      }
      _matches[id] = match;
    }
    changed ? _recheck(now: true) : setState(() {});
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _acceptFlag(Map<String, dynamic> flag) async {
    final reason = await askReason(
      context,
      title: 'Accept this difference?',
      message: '${flag['message']}',
      action: 'Accept',
      choices: const ['Checked against the paper bill', 'Supplier will correct it', 'Agreed with the supplier'],
    );
    if (reason != null && mounted) setState(() => _accepted['${flag['key']}'] = reason);
  }

  void _showPlaceOf(Map<String, dynamic> flag) {
    final place = BillPlace.fromJson(flag['place']);
    setState(() {
      _place = place;
      if (place != null) _showImage = true;
    });
    if (place == null) _say('This value was not found on the bill image.');
  }

  void _say(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(tx(message))));
  }

  Future<void> _run(Future<BillReply> Function() action, void Function(Map<String, dynamic>) then) async {
    setState(() => _busy = true);
    final reply = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (reply.success) return then(reply.data!);
    final check = reply.detail?['check'];
    if (check is Map) setState(() => _check = check.cast<String, dynamic>());
    _say(reply.errorMessage ?? 'Something went wrong. Please try again.');
  }

  Future<void> _approve() async {
    final counted = _items.fold<int>(0, (sum, item) => sum + ((item['count'] as num?)?.toInt() ?? 0));
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Save purchase and add stock?')),
        content: Text(tx('The $counted strips and units you counted will be added to stock by batch and expiry.')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tx('Cancel'))),
          FilledButton(
            key: const Key('approve_confirm'),
            style: FilledButton.styleFrom(backgroundColor: CareStockColors.matcha),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tx('Save & add stock')),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _run(
      () => widget.api.approveBill(widget.invoiceId, _form, _accepted),
      (done) =>
          widget.onDone('Purchase saved. ${done['quantity_added'] ?? counted} strips and units were added to stock.'),
    );
  }

  Future<void> _reject() async {
    final reason = await askReason(
      context,
      title: 'Reject this bill?',
      message: 'No stock is added. The bill is kept with your reason, and a corrected bill can be scanned later.',
      action: 'Reject bill',
      choices: const ['Wrong totals on the bill', 'Goods do not match the bill', 'Duplicate bill'],
      danger: true,
    );
    if (reason == null) return;
    await _run(
      () => widget.api.rejectBill(widget.invoiceId, _form, reason),
      (_) => widget.onDone('Bill rejected. Stock was not changed.'),
    );
  }

  Future<void> _saveDraft() => _run(() => widget.api.saveBill(widget.invoiceId, _form, _accepted), (saved) {
    setState(() => _open(saved));
    _say('Draft saved. Stock is not changed.');
  });

  // ── Building blocks ────────────────────────────────────────────────────────

  static String _rupees(Object? value) {
    final number = num.tryParse('$value') ?? 0;
    final text = NumberFormat('#,##0.00', 'en_IN').format(number.abs());
    return '${number < 0 ? '−' : ''}₹$text';
  }

  static String _signed(Object? value) {
    final number = num.tryParse('$value') ?? 0;
    return number > 0 ? '+${_rupees(number)}' : _rupees(number);
  }

  List<Map<String, dynamic>> _flagsOf(String lineId, String field) => [
    for (final flag in _flags)
      if (flag['field'] == field &&
          (flag['line_id'] ?? '') == (lineId == 'printed' ? '' : lineId) &&
          !_isAccepted(flag))
        flag,
  ];

  double _fit(double width) => _room >= 600 ? width : (width > 200 ? double.infinity : (_room - 10) / 2);

  Widget _field(String lineId, String field, {double width = 150, bool fixed = false, String? hint, String? label}) {
    final key = '$lineId|$field';
    final value = _holder(lineId, field)[field];
    final controller = _fields.putIfAbsent(key, () => TextEditingController(text: _show(value)));
    final marked = _flagsOf(lineId, field).isNotEmpty;
    final scanned = _scanned(lineId, field);
    final edge = _invalid.containsKey(key) || marked ? CareStockColors.danger : CareStockColors.line;
    OutlineInputBorder border(Color color, [double size = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: color, width: size),
    );
    return SizedBox(
      width: fixed ? width : _fit(width),
      child: TextField(
        key: Key('bill_$key'),
        controller: controller,
        readOnly: _closed || _busy,
        keyboardType: _numbers.contains(field)
            ? TextInputType.numberWithOptions(decimal: true, signed: field == 'adjustments' || field == 'rounding')
            : null,
        onChanged: (text) => _edit(lineId, field, text),
        style: const TextStyle(fontSize: 13.5, color: CareStockColors.ink),
        decoration: InputDecoration(
          labelText: tx(label ?? billFieldNames[field]!),
          labelStyle: const TextStyle(fontSize: 12.5),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 12.5, color: CareStockColors.muted),
          helperText: scanned == null ? null : '${tx('Scan:')} $scanned',
          helperStyle: const TextStyle(fontSize: 11, color: CareStockColors.muted),
          errorText: _invalid[key] == null ? null : tx(_invalid[key]!),
          isDense: true,
          filled: true,
          fillColor: marked ? CareStockColors.failedBg : CareStockColors.white,
          border: border(edge),
          enabledBorder: border(edge, marked ? 1.5 : 1),
          focusedBorder: border(marked ? CareStockColors.danger : CareStockColors.matcha, 1.5),
          contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 12),
        ),
      ),
    );
  }

  Widget _card({required Widget child, Key? key, Color? edge}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 14),
    child: Material(
      color: CareStockColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: edge ?? CareStockColors.line),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: const EdgeInsets.all(14), child: child),
      ),
    ),
  );

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      tx(text),
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: CareStockColors.ink),
    ),
  );

  // ── Sections ───────────────────────────────────────────────────────────────

  Widget _resultBanner() {
    final rejected = _bill?['status'] == 'REJECTED';
    final matched = _check['result'] == 'MATCHED';
    final approved = _bill?['status'] == 'APPROVED';
    final settled = !rejected && !matched && _openFlags == 0 && _missingCounts == 0;
    final (title, icon, color, background) = rejected
        ? ('Rejected', Icons.block_rounded, CareStockColors.danger, CareStockColors.failedBg)
        : matched
        ? ('Matched', Icons.check_circle_rounded, CareStockColors.matcha, CareStockColors.pistache)
        : approved
        ? ('Approved', Icons.check_circle_rounded, CareStockColors.matcha, CareStockColors.pistache)
        : ('Needs review', Icons.error_outline_rounded, CareStockColors.chai, CareStockColors.vanilla);
    final details = [
      if (approved) tx('Approved. The stock was added.'),
      if (approved && !matched) tx('Every difference was accepted with a reason.'),
      if (rejected) tx('No stock was added.'),
      if (matched && !_closed) tx('Counts, prices and totals all agree.'),
      if (!_closed && _openFlags == 1) tx('1 flag to correct or accept.'),
      if (!_closed && _openFlags > 1) tx('$_openFlags flags to correct or accept.'),
      if (!_closed && _missingCounts == 1) tx('1 item still to be counted.'),
      if (!_closed && _missingCounts > 1) tx('$_missingCounts items still to be counted.'),
      if (settled && !_closed) tx('Every difference was accepted with a reason.'),
    ];
    return Container(
      key: const Key('bill_result'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _checking && _invalid.isEmpty && _error == null
                  ? SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: color))
                  : Icon(icon, color: color, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(title),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color),
                    ),
                    for (final line in details)
                      Text(line, style: const TextStyle(fontSize: 12.5, color: CareStockColors.ink)),
                  ],
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (_flags.isNotEmpty)
                TextButton(
                  key: const Key('see_flags'),
                  onPressed: () =>
                      Scrollable.ensureVisible(_flagsKey.currentContext!, duration: const Duration(milliseconds: 300)),
                  child: Text(tx('See flags')),
                ),
              IconButton(
                key: const Key('bill_history_button'),
                tooltip: tx('Bill history'),
                onPressed: () => showBillHistory(context, widget.api, widget.invoiceId),
                icon: const Icon(Icons.history_rounded, size: 20),
              ),
              if (!_closed)
                IconButton(
                  key: const Key('bill_settings_button'),
                  tooltip: tx('Bill check limits'),
                  onPressed: () async {
                    if (await showBillCheckSettings(context, widget.api) && mounted) _recheck(now: true);
                  },
                  icon: const Icon(Icons.tune_rounded, size: 20),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _notes() {
    final notes = [for (final note in (_bill?['notes'] as List? ?? const [])) '$note'];
    if (notes.isEmpty) return const SizedBox.shrink();
    return _card(
      key: const Key('bill_notes'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('How this bill was read'),
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text('• ${tx(note)}', style: const TextStyle(fontSize: 12.5, height: 1.35)),
            ),
        ],
      ),
    );
  }

  Widget _header() => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title('Supplier and invoice'),
        Wrap(
          spacing: 10,
          runSpacing: 14,
          children: [
            _field('', 'supplier_name', width: 270),
            _field('', 'supplier_gstin', width: 210),
            _field('', 'invoice_number'),
            _field('', 'invoice_date', hint: 'DD/MM/YYYY'),
            _field('', 'supplier_licence', width: 270),
            _field('', 'buyer_name', width: 270),
            _field('', 'buyer_gstin', width: 210),
          ],
        ),
      ],
    ),
  );

  Widget _choice(String lineId) => SizedBox(
    width: _fit(150),
    child: DropdownButtonFormField<String>(
      key: Key('bill_$lineId|unit'),
      initialValue: '${_holder(lineId, 'unit')['unit'] ?? 'strip'}',
      isDense: true,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: tx(billFieldNames['unit']!),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      ),
      items: [
        DropdownMenuItem(
          value: 'strip',
          child: Text(tx('Strips'), style: const TextStyle(fontSize: 13.5)),
        ),
        DropdownMenuItem(
          value: 'unit',
          child: Text(
            tx('Bottles, tubes, jars'),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5),
          ),
        ),
        DropdownMenuItem(
          value: 'box',
          child: Text(tx('Boxes of strips'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
        ),
      ],
      onChanged: _closed ? null : (value) => _set(lineId, 'unit', value),
    ),
  );

  Widget _item(int index, Map<String, dynamic> item) {
    final id = '${item['line_id']}';
    final unit = item['unit'] ?? 'strip';
    final flags = [
      for (final flag in _flags)
        if (flag['line_id'] == id) flag,
    ];
    final open = flags.any((flag) => !_isAccepted(flag));
    final sums = [
      for (final row in (_check['items'] as List? ?? const []))
        if (row is Map && row['line_id'] == id) row,
    ].firstOrNull;
    return _card(
      key: Key('bill_item_$index'),
      edge: open ? CareStockColors.danger : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tx('Item ${index + 1}'),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: CareStockColors.matcha),
                ),
              ),
              if (!_closed)
                IconButton(
                  key: Key('remove_item_$index'),
                  tooltip: tx('Remove item'),
                  onPressed: () => _removeItem(id),
                  icon: const Icon(Icons.remove_circle_outline, color: CareStockColors.danger, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _field(id, 'product_name', width: double.infinity),
          if (!_closed) _catalogue(index, id),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 14,
            children: [
              _field(id, 'pack', width: 110),
              _choice(id),
              if (unit != 'unit') _field(id, 'pack_size', width: 130),
              if (unit == 'box') _field(id, 'strips_per_box', width: 130),
              _field(id, 'batch_number', width: 140),
              _field(id, 'expiry_date', width: 110, hint: 'MM/YY'),
              _field(id, 'quantity', width: 110),
              _field(id, 'free_quantity', width: 110),
              _field(id, 'mrp', width: 110),
              _field(id, 'rate', width: 110),
              _field(id, 'discount_percent', width: 110),
              _field(id, 'gst_percent', width: 100),
              _field(id, 'amount', width: 120),
              _field(id, 'hsn_code', width: 120),
              _field(id, 'manufacturer', width: 140),
            ],
          ),
          const SizedBox(height: 14),
          _tally(id, unit == 'unit', sums),
          for (final flag in flags) _inlineFlag(flag),
        ],
      ),
    );
  }

  Widget _tally(String id, bool units, Map? sums) {
    Widget figure(String name, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tx(name), style: const TextStyle(fontSize: 11, color: CareStockColors.muted)),
        Text(
          value,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: CareStockColors.ink),
        ),
      ],
    );
    final difference = num.tryParse('${sums?['difference']}');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: CareStockColors.background, borderRadius: BorderRadius.circular(10)),
      child: Wrap(
        spacing: 20,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _field(id, 'count', width: 140, fixed: true, label: units ? 'Units counted *' : 'Strips counted *'),
          if (sums != null) ...[
            figure(units ? 'Units expected' : 'Strips expected', '${sums['received']}'),
            if (difference != null)
              figure(
                'Difference',
                difference == 0 ? tx('None') : '${difference > 0 ? '+' : '−'}${_show(difference.abs().toDouble())}',
              ),
            if (sums['tablets'] != null) figure('Tablets', '${sums['tablets']}'),
            figure('MRP value', _rupees(sums['mrp_value'])),
            figure('Item cost with GST', _rupees(sums['cost'])),
            if (sums['unit_cost'] != null)
              figure(units ? 'Cost per unit' : 'Cost per strip', _rupees(sums['unit_cost'])),
          ],
        ],
      ),
    );
  }

  Widget _inlineFlag(Map<String, dynamic> flag) {
    final accepted = _isAccepted(flag);
    final color = accepted ? CareStockColors.muted : CareStockColors.danger;
    return InkWell(
      onTap: () => _showPlaceOf(flag),
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(accepted ? Icons.check_rounded : Icons.flag_rounded, size: 16, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(tx('${flag['message']}'), style: TextStyle(fontSize: 12.5, color: color)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _catalogue(int index, String id) {
    final match = _matches[id];
    if (match == null) return const SizedBox.shrink();
    final item = _holder(id, 'product_name');
    final name = '${item['product_name'] ?? ''}';
    void choose(String? chosen) {
      match
        ..chosen = chosen
        ..open = false;
      _set(id, 'product_name', chosen ?? item['bill_text']);
    }

    const small = TextStyle(fontSize: 11.5, color: CareStockColors.muted);
    if (match.suggestions.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(tx('Not found in the medicine catalogue. The name above will be used.'), style: small),
      );
    }
    if (!match.open) {
      final matched = match.chosen != null && match.chosen == name;
      return Row(
        children: [
          Expanded(
            child: Text(
              matched
                  ? '${tx('Catalogue match')} · ${tx('Bill says:')} ${item['bill_text']}'
                  : tx("Using the bill's text, not a catalogue medicine."),
              key: Key('catalogue_match_$index'),
              style: small,
            ),
          ),
          TextButton(
            key: Key('catalogue_change_$index'),
            onPressed: () => setState(() => match.open = true),
            child: Text(tx('Pick from catalogue')),
          ),
        ],
      );
    }
    return Padding(
      key: Key('catalogue_choices_$index'),
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: CareStockColors.vanilla,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tx('Which medicine is this?'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              Text('${tx('Bill says:')} ${item['bill_text']}', style: small),
              for (final (number, suggestion) in match.suggestions.indexed)
                ListTile(
                  key: Key('catalogue_option_${index}_$number'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(suggestion.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: suggestion.details.isEmpty ? null : Text(suggestion.details, style: small),
                  trailing: suggestion.name == name
                      ? const Icon(Icons.check_rounded, color: CareStockColors.matcha)
                      : null,
                  onTap: () => choose(suggestion.name),
                ),
              TextButton(
                key: Key('catalogue_keep_bill_text_$index'),
                onPressed: () => choose(null),
                child: Text(tx("Keep the bill's text")),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _totalsCard() {
    final printed = _printed;
    final otherState = _totals['other_state'] == true;
    Widget row(String name, String calculated, {String? field, bool strong = false, bool always = true}) {
      final shown = field == null ? null : printed[field];
      if (!always && shown == null && !_showAllTotals) return const SizedBox.shrink();
      final style = TextStyle(
        fontSize: strong ? 15 : 13,
        fontWeight: strong ? FontWeight.w800 : FontWeight.w500,
        color: CareStockColors.ink,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(flex: 4, child: Text(tx(name), style: style)),
            Expanded(
              flex: 3,
              child: Text(
                calculated,
                key: field == null ? null : Key('calculated_$field'),
                textAlign: TextAlign.right,
                style: style,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 130,
              child: field == null ? null : _field('printed', field, width: 130, fixed: true, label: 'On the bill'),
            ),
          ],
        ),
      );
    }

    final groups = [for (final g in (_totals['gst_groups'] as List? ?? const [])) g as Map];
    return _card(
      key: const Key('bill_totals'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _title('Totals')),
              TextButton(
                key: const Key('show_all_totals'),
                onPressed: () => setState(() => _showAllTotals = !_showAllTotals),
                child: Text(tx(_showAllTotals ? 'Show fewer' : 'Show all lines')),
              ),
            ],
          ),
          row('Total products', '${_totals['products'] ?? ''}', field: 'total_products', always: false),
          row('Total quantity', '${_totals['received_quantity'] ?? ''}', field: 'total_quantity', always: false),
          row('Total MRP value', _rupees(_totals['mrp_value'])),
          row('Subtotal', _rupees(_totals['subtotal']), field: 'subtotal'),
          row('Discount', _rupees(_totals['discount']), field: 'discount'),
          row('Taxable value', _rupees(_totals['taxable']), field: 'taxable', always: false),
          if (groups.length > 1)
            for (final g in groups)
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 4),
                child: Text(
                  tx('GST ${g['rate']}% on ${_rupees(g['taxable'])} is ${_rupees(g['gst'])}'),
                  style: const TextStyle(fontSize: 12, color: CareStockColors.muted),
                ),
              ),
          row('GST', _rupees(_totals['gst']), field: 'gst', always: false),
          if (!otherState || printed['cgst'] != null) row('CGST', _rupees(_totals['cgst']), field: 'cgst'),
          if (!otherState || printed['sgst'] != null) row('SGST', _rupees(_totals['sgst']), field: 'sgst'),
          if (otherState || printed['igst'] != null || _showAllTotals)
            row('IGST', _rupees(_totals['igst']), field: 'igst'),
          row('Credit / debit adjustments', _signed(_totals['adjustments']), field: 'adjustments', always: false),
          const Divider(height: 18),
          row('Total before rounding', _rupees(_totals['before_rounding'])),
          row('Rounding off', _signed(_totals['rounding']), field: 'rounding'),
          row('Grand total', _rupees(_totals['grand_total']), field: 'grand_total', strong: true),
          SwitchListTile(
            key: const Key('prices_include_gst'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(tx('Prices on this bill already include GST'), style: const TextStyle(fontSize: 12.5)),
            value: _form['prices_include_gst'] == true,
            onChanged: _closed ? null : (value) => _set('', 'prices_include_gst', value),
          ),
        ],
      ),
    );
  }

  Widget _flagList() => _card(
    key: _flagsKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title('Flags'),
        if (_flags.isEmpty)
          Text(tx('Nothing is flagged.'), style: const TextStyle(fontSize: 13, color: CareStockColors.muted)),
        for (final (index, flag) in _flags.indexed) _flagRow(index, flag),
      ],
    ),
  );

  Widget _flagRow(int index, Map<String, dynamic> flag) {
    final accepted = _isAccepted(flag);
    final item = _items.where((item) => item['line_id'] == flag['line_id']).firstOrNull;
    final about = item?['product_name'] ?? item?['bill_text'];
    final reason = _accepted[flag['key']];
    return Padding(
      key: Key('bill_flag_$index'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: accepted ? CareStockColors.background : CareStockColors.failedBg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _showPlaceOf(flag),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      accepted ? Icons.check_circle_outline_rounded : Icons.flag_rounded,
                      size: 18,
                      color: accepted ? CareStockColors.matcha : CareStockColors.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        [tx(billFlagNames[flag['code']] ?? '${flag['code']}'), if (about != null) '$about'].join(' · '),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (flag['place'] != null)
                      const Icon(Icons.my_location_rounded, size: 16, color: CareStockColors.muted),
                  ],
                ),
                const SizedBox(height: 4),
                Text(tx('${flag['message']}'), style: const TextStyle(fontSize: 13, height: 1.35)),
                Text(
                  accepted ? '${tx('Accepted')}${reason == null ? '' : ': $reason'}' : tx('${flag['action']}'),
                  style: const TextStyle(fontSize: 12, color: CareStockColors.muted, height: 1.4),
                ),
                if (!_closed)
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      if (flag['code'] == 'DUPLICATE_BILL' && _check['duplicate_id'] != null)
                        TextButton(
                          key: const Key('open_earlier_bill'),
                          onPressed: () => widget.onOpenBill('${_check['duplicate_id']}'),
                          child: Text(tx('Open the earlier record')),
                        ),
                      if (accepted)
                        TextButton(
                          onPressed: () => setState(() => _accepted.remove(flag['key'])),
                          child: Text(tx('Undo')),
                        )
                      else if (flag['can_accept'] == true)
                        TextButton(
                          key: Key('accept_flag_$index'),
                          onPressed: _checking || _busy ? null : () => _acceptFlag(flag),
                          child: Text(tx('Accept with a reason')),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buttons() {
    if (_closed) return const SizedBox.shrink();
    final saved = _bill?['is_saved'] == true;
    final confirmed = _bill?['is_confirmed'] == true;
    ButtonStyle outlined(Color color) => OutlinedButton.styleFrom(
      foregroundColor: color,
      side: BorderSide(color: color),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          key: const Key('approve_bill'),
          onPressed: _ready && !_busy ? _approve : null,
          style: FilledButton.styleFrom(
            backgroundColor: CareStockColors.matcha,
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.inventory_2_rounded, size: 18),
          label: Text(tx('Save purchase & add stock')),
        ),
        if (!_ready && !_checking)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              tx('Correct or accept every flag and enter every count before approving.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: CareStockColors.muted),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton(
              key: const Key('save_bill_draft'),
              onPressed: _busy || _invalid.isNotEmpty ? null : _saveDraft,
              style: outlined(CareStockColors.matcha),
              child: Text(tx('Save Draft')),
            ),
            OutlinedButton(
              key: const Key('reject_bill'),
              onPressed: _busy || _invalid.isNotEmpty ? null : _reject,
              style: outlined(CareStockColors.danger),
              child: Text(tx('Reject bill')),
            ),
            if (!saved && widget.onDiscard != null)
              TextButton(
                key: const Key('discard_bill'),
                onPressed: _busy ? null : widget.onDiscard,
                child: Text(tx('Discard')),
              ),
            if (saved && !confirmed && widget.onDeleteDraft != null)
              TextButton(
                key: const Key('review_delete_draft_button'),
                onPressed: _busy ? null : widget.onDeleteDraft,
                child: Text(tx('Delete draft'), style: const TextStyle(color: CareStockColors.danger)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _errorCard(String message, {VoidCallback? retry}) => _card(
    edge: CareStockColors.danger,
    child: Row(
      children: [
        const Icon(Icons.error_outline_rounded, color: CareStockColors.danger),
        const SizedBox(width: 10),
        Expanded(child: Text(tx(message), style: const TextStyle(fontSize: 13))),
        if (retry != null) TextButton(onPressed: retry, child: Text(tx('Try again'))),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2.5),
            const SizedBox(height: 14),
            Text(tx(_reading ? 'Reading the bill. This can take up to a minute.' : 'Opening the bill…')),
          ],
        ),
      );
    }
    if (_bill == null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: _errorCard(_error ?? 'The bill could not be opened.', retry: _load),
      );
    }
    final pages = (_bill!['pages'] as num?)?.toInt() ?? 0;
    Widget body(double width) {
      _room = width - 60;
      return SingleChildScrollView(
        key: const Key('bill_check_section'),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _resultBanner(),
            if (_error != null) _errorCard(_error!, retry: () => _recheck(now: true)),
            _notes(),
            _header(),
            Row(
              children: [
                Expanded(
                  child: Text(tx('Items'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                if (!_closed)
                  TextButton.icon(
                    key: const Key('add_bill_item'),
                    onPressed: _addItem,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(tx('Add Item')),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            for (final (index, item) in _items.indexed) _item(index, item),
            _totalsCard(),
            _flagList(),
            _buttons(),
            const SizedBox(height: 24),
          ],
        ),
      );
    }

    if (pages == 0) {
      return LayoutBuilder(
        builder: (context, limits) {
          final width = limits.maxWidth < 900 ? limits.maxWidth : 900.0;
          return Center(
            child: SizedBox(width: width, child: body(width)),
          );
        },
      );
    }
    final image = BillImageView(api: widget.api, invoiceId: widget.invoiceId, pages: pages, place: _place);
    return LayoutBuilder(
      builder: (context, limits) {
        if (limits.maxWidth >= 1000) {
          return Row(
            children: [
              Expanded(
                flex: 5,
                child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 0, 16), child: image),
              ),
              Expanded(flex: 6, child: body(limits.maxWidth * 6 / 11)),
            ],
          );
        }
        return Column(
          children: [
            if (_showImage)
              SizedBox(
                height: limits.maxHeight * 0.34,
                child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: image),
              ),
            TextButton.icon(
              key: const Key('toggle_bill_image'),
              onPressed: () => setState(() => _showImage = !_showImage),
              icon: Icon(_showImage ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
              label: Text(tx(_showImage ? 'Hide the bill image' : 'Show the bill image')),
            ),
            Expanded(child: body(limits.maxWidth)),
          ],
        );
      },
    );
  }
}
