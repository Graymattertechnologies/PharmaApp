import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import '../../../api_session.dart';
import '../import_colors.dart';
import '../../../utils/responsive.dart';
import '../../../utils/toast.dart';
import '../services/stock_import_api.dart';
import '../../../l10n/catalog.dart';

/// Bulk stock: bring a shop's existing stock in from a file exported by its
/// old pharmacy software.
///
/// 1. Upload a CSV, Excel or JSON file.
/// 2. Match columns, then review: fix or skip rows the server flags.
/// 3. Confirm. Only then is the stock added, all of it in one go.
class BulkStockScreen extends StatefulWidget {
  const BulkStockScreen({super.key, this.api});

  /// Injected in tests; the real API otherwise.
  final StockImportApi? api;

  @override
  State<BulkStockScreen> createState() => _BulkStockScreenState();
}

const List<String> _statusOrder = <String>[
  'ERROR',
  'WARNING',
  'READY',
  'SKIPPED',
];

const Map<String, String> _statusLabels = <String, String>{
  '': 'All',
  'ERROR': 'Errors',
  'WARNING': 'Warnings',
  'READY': 'Ready',
  'SKIPPED': 'Skipped',
};

class _BulkStockScreenState extends State<BulkStockScreen> {
  late final StockImportApi _api = widget.api ?? StockImportApi();
  final TextEditingController _search = TextEditingController();

  Map<String, dynamic>? _job;
  Map<String, dynamic>? _resumable;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  Map<String, String?> _columnDraft = <String, String?>{};
  final Set<int> _selected = <int>{};
  String _filter = '';
  int _page = 1;
  bool _loading = true;
  String? _busyLabel;

  static const int _pageSize = 50;

  /// Only the owner (or an admin) may bring stock in from a file.
  bool get _isStaff {
    final role = (ApiSession.user['role'] ?? '').toString().toUpperCase();
    return role.isNotEmpty && role != 'SHOP_OWNER' && role != 'SUPER_ADMIN';
  }
  bool get _busy => _busyLabel != null;

  Map<String, dynamic> get _summary =>
      (_job?['summary'] as Map<String, dynamic>?) ?? const <String, dynamic>{};

  Map<String, dynamic> get _counts =>
      (_summary['counts'] as Map<String, dynamic>?) ??
      const <String, dynamic>{};

  int _count(String status) => (_counts[status] as num?)?.toInt() ?? 0;

  @override
  void initState() {
    super.initState();
    if (_isStaff) {
      _loading = false;
    } else {
      _loadResumable();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------------
  // Actions
  // ------------------------------------------------------------------------

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busyLabel = label);
    try {
      await action();
    } on StockImportException catch (error) {
      if (mounted) AppToast.show(context, error.message, success: false);
    } catch (error) {
      if (mounted) {
        AppToast.show(context, tx('Something went wrong: $error'), success: false);
      }
    } finally {
      if (mounted) setState(() => _busyLabel = null);
    }
  }

  Future<void> _loadResumable() async {
    try {
      final recent = await _api.recent();
      final open = recent.where((j) => j['status'] == 'REVIEW').toList();
      if (mounted) {
        setState(() => _resumable = open.isEmpty ? null : open.first);
      }
    } catch (_) {
      // Resuming is a convenience; the upload step still works without it.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _adoptJob(Map<String, dynamic> job) {
    _job = job;
    final map = (job['columnMap'] as Map<String, dynamic>?) ?? {};
    _columnDraft = map.map((key, value) => MapEntry(key, value?.toString()));
    if (job['rows'] is List) {
      _rows = (job['rows'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();
    }
  }

  Future<void> _reload({int? page}) async {
    final job = _job;
    if (job == null) return;
    final fresh = await _api.fetch(
      job['id'].toString(),
      status: _filter,
      search: _search.text,
      page: page ?? _page,
      pageSize: _pageSize,
    );
    if (!mounted) return;
    setState(() {
      _page = (fresh['page'] as num?)?.toInt() ?? 1;
      _adoptJob(fresh);
    });
  }

  /// After any change the counts move; open the tab that needs attention.
  Future<void> _afterChange(Map<String, dynamic> job) async {
    setState(() => _adoptJob(job));
    final counts =
        (job['summary'] as Map<String, dynamic>?)?['counts']
            as Map<String, dynamic>? ??
        {};
    if (_filter.isNotEmpty && ((counts[_filter] as num?)?.toInt() ?? 0) == 0) {
      _filter = ((counts['ERROR'] as num?)?.toInt() ?? 0) > 0 ? 'ERROR' : '';
      _page = 1;
    }
    await _reload();
  }

  Future<void> _pickAndUpload() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['csv', 'xlsx', 'xls', 'json'],
      dialogTitle: 'Choose the stock file from your old software',
    );
    if (picked.isEmpty || !mounted) return;
    final file = picked.single;
    await _run(tx('Reading ${file.name}…'), () async {
      final bytes = await file.xFile.readAsBytes();
      final job = await _api.upload(file.name, bytes);
      if (!mounted) return;
      _selected.clear();
      _search.clear();
      _page = 1;
      final counts =
          (job['summary'] as Map<String, dynamic>?)?['counts']
              as Map<String, dynamic>? ??
          {};
      _filter = ((counts['ERROR'] as num?)?.toInt() ?? 0) > 0 ? 'ERROR' : '';
      setState(() {
        _resumable = null;
        _adoptJob(job);
      });
      await _reload(page: 1);
    });
  }

  Future<void> _resume() async {
    final job = _resumable;
    if (job == null) return;
    await _run('Opening the import…', () async {
      _job = job;
      _filter = '';
      _page = 1;
      await _reload(page: 1);
      final errors = _count('ERROR');
      if (errors > 0) {
        _filter = 'ERROR';
        await _reload(page: 1);
      }
      if (mounted) setState(() => _resumable = null);
    });
  }

  Future<void> _discard(Map<String, dynamic> job) async {
    final ok = await _ask(
      title: tx('Discard this import?'),
      message:
          'The file "${job['fileName']}" and your corrections will be dropped. '
          'Nothing was added to stock.',
      action: 'Discard',
      danger: true,
    );
    if (!ok) return;
    await _run('Discarding…', () async {
      await _api.cancel(job['id'].toString());
      if (!mounted) return;
      setState(() {
        if (_job?['id'] == job['id']) _resetToUpload();
        if (_resumable?['id'] == job['id']) _resumable = null;
      });
    });
  }

  void _resetToUpload() {
    _job = null;
    _rows = <Map<String, dynamic>>[];
    _columnDraft = <String, String?>{};
    _selected.clear();
    _filter = '';
    _page = 1;
    _search.clear();
  }

  Future<void> _downloadTemplate(String format) async {
    await _run('Preparing the template…', () async {
      final bytes = await _api.template(format);
      await FileSaver.instance.saveFile(
        name: 'stock-import-template',
        bytes: bytes,
        fileExtension: format,
        mimeType: format == 'csv' ? MimeType.csv : MimeType.microsoftExcel,
      );
      if (mounted) AppToast.show(context, tx('Template saved'));
    });
  }

  Future<void> _applyColumns() async {
    final job = _job;
    if (job == null) return;
    await _run('Checking every row with these columns…', () async {
      final fresh = await _api.setColumns(job['id'].toString(), _columnDraft);
      if (!mounted) return;
      _page = 1;
      await _afterChange(fresh);
    });
  }

  Future<void> _skip({
    List<int>? rowNos,
    String? status,
    bool skipped = true,
  }) async {
    final job = _job;
    if (job == null) return;
    await _run(skipped ? 'Skipping…' : 'Bringing rows back…', () async {
      final fresh = await _api.skip(
        job['id'].toString(),
        rowNos: rowNos,
        status: status,
        skipped: skipped,
      );
      if (!mounted) return;
      _selected.clear();
      await _afterChange(fresh);
    });
  }

  Future<void> _setAddToExisting(Map<String, dynamic> row, bool value) async {
    final job = _job;
    if (job == null) return;
    await _run('Checking the row…', () async {
      final fresh = await _api.editRow(
        job['id'].toString(),
        (row['rowNo'] as num).toInt(),
        addToExisting: value,
      );
      if (!mounted) return;
      await _afterChange(fresh);
    });
  }

  Future<void> _editRow(Map<String, dynamic> row) async {
    final job = _job;
    if (job == null) return;
    final changes = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) =>
          _EditRowDialog(row: row, fields: _fields, columnMap: _columnDraft),
    );
    if (changes == null || changes.isEmpty) return;
    await _run('Checking the row…', () async {
      final fresh = await _api.editRow(
        job['id'].toString(),
        (row['rowNo'] as num).toInt(),
        values: changes,
      );
      if (!mounted) return;
      final updated = fresh['row'] as Map<String, dynamic>?;
      await _afterChange(fresh);
      if (mounted && updated != null) {
        final status = updated['status'];
        AppToast.show(
          context,
          status == 'ERROR'
              ? 'Row ${updated['rowNo']} still has a problem'
              : 'Row ${updated['rowNo']} is ready',
          success: status != 'ERROR',
        );
      }
    });
  }

  Future<void> _setValueForSelected() async {
    final job = _job;
    if (job == null || _selected.isEmpty) return;
    final change = await showDialog<MapEntry<String, String>>(
      context: context,
      builder: (_) =>
          _BulkValueDialog(fields: _fields, count: _selected.length),
    );
    if (change == null) return;
    await _run(tx('Updating ${_selected.length} rows…'), () async {
      final fresh = await _api.editRows(
        job['id'].toString(),
        _selected.toList()..sort(),
        <String, dynamic>{change.key: change.value},
      );
      if (!mounted) return;
      _selected.clear();
      await _afterChange(fresh);
    });
  }

  Future<void> _confirm() async {
    final job = _job;
    if (job == null) return;
    final summary = _summary;
    final ok = await _ask(
      title: tx('Add this stock?'),
      message:
          '${summary['rowsToImport']} batch(es), ${summary['totalQuantity']} units, '
          'worth ${_money(summary['stockValue'])} at selling price, will be added '
          'to your stock as opening stock.\n\n'
          'Skipped rows are left out. Check the totals against your old '
          "software's closing stock before you continue.",
      action: 'Add to stock',
    );
    if (!ok) return;
    await _run('Adding the stock…', () async {
      try {
        final done = await _api.confirm(job['id'].toString());
        if (!mounted) return;
        setState(() => _adoptJob(done));
      } on StockImportException catch (error) {
        if (error.code == 'IMPORT_HAS_ERRORS' ||
            error.code == 'DUPLICATE_INVENTORY_BATCH') {
          // Stock changed during the review: show the rows that now fail.
          _filter = 'ERROR';
          _page = 1;
          await _reload(page: 1);
        }
        rethrow;
      }
    });
  }

  Future<bool> _ask({
    required String title,
    required String message,
    required String action,
    bool danger = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx(title)),
        content: SizedBox(
          width: dialogWidth(dialogContext, 460),
          child: Text(tx(message)),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            style: danger
                ? FilledButton.styleFrom(backgroundColor: ImportColors.danger)
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tx(action)),
          ),
        ],
      ),
    );
    return result == true;
  }

  List<Map<String, dynamic>> get _fields =>
      ((_job?['fields'] as List<dynamic>?) ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .toList();

  // ------------------------------------------------------------------------
  // Layout
  // ------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final status = job?['status']?.toString();
    Widget body;
    if (_isStaff) {
      body = _centered(
        _message(
          Icons.lock_outline,
          'Only the owner can import stock',
          'Bulk stock adds a whole shop\'s stock at once, so it is limited to '
              'the shop owner. Ask the owner to import the file.',
        ),
      );
    } else if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (job == null || status == 'CANCELLED') {
      body = _uploadStep();
    } else if (status == 'CONFIRMED') {
      body = _doneStep(job);
    } else {
      body = _reviewStep(job);
    }

    return Scaffold(
      backgroundColor: ImportColors.background,
      appBar: AppBar(title: Text(tx('Bulk stock'))),
      body: Column(
        children: <Widget>[
          // Always present (empty when idle) so the list below keeps its
          // place in the tree and its scroll position.
          if (!_busy)
            const SizedBox.shrink()
          else
            Material(
              color: ImportColors.primarySoft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: <Widget>[
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(tx(_busyLabel ?? ''))),
                  ],
                ),
              ),
            ),
          Expanded(
            child: AbsorbPointer(absorbing: _busy, child: body),
          ),
        ],
      ),
      bottomNavigationBar: job != null && status == 'REVIEW' && !_isStaff
          ? _confirmBar()
          : null,
    );
  }

  Widget _centered(Widget child, {double maxWidth = 640}) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: <Widget>[child],
        ),
      ),
    );
  }

  Widget _message(IconData icon, String title, String text) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: <Widget>[
            Icon(icon, size: 40, color: ImportColors.primary),
            const SizedBox(height: 12),
            Text(
              tx(title),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              tx(text),
              textAlign: TextAlign.center,
              style: const TextStyle(color: ImportColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _steps(int current) {
    const labels = <String>['Upload', 'Review', 'Confirm'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < labels.length; i++) ...<Widget>[
            CircleAvatar(
              radius: 12,
              backgroundColor: i <= current
                  ? ImportColors.primary
                  : ImportColors.surfaceMuted,
              child: Text(
                '${i + 1}',
                style: TextStyle(
                  fontSize: 12,
                  color: i <= current ? Colors.white : ImportColors.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              tx(labels[i]),
              style: TextStyle(
                fontWeight: i == current ? FontWeight.w700 : FontWeight.w400,
                color: i <= current
                    ? ImportColors.textPrimary
                    : ImportColors.textMuted,
              ),
            ),
            if (i < labels.length - 1)
              const Expanded(child: Divider(indent: 8, endIndent: 8)),
          ],
        ],
      ),
    );
  }

  // Step 1 ------------------------------------------------------------------

  Widget _uploadStep() {
    final resumable = _resumable;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _steps(0),
            if (resumable != null)
              Card(
                color: ImportColors.warningSoft,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        tx('You have an import waiting for review'),
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${resumable['fileName']} · ${resumable['totalRows']} rows',
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: <Widget>[
                          FilledButton(
                            onPressed: _resume,
                            child: Text(tx('Continue review')),
                          ),
                          TextButton(
                            onPressed: () => _discard(resumable),
                            child: Text(tx('Discard it')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: <Widget>[
                    Icon(
                      Icons.upload_file_rounded,
                      size: 44,
                      color: ImportColors.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tx('Upload stock file'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Export your stock from your old pharmacy software as CSV, '
                      'Excel (.xlsx or .xls) or JSON, and choose it here. You will '
                      'check every row before anything is added to your stock.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: ImportColors.textSecondary),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _pickAndUpload,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: Text(tx('Choose file')),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tx('Up to 10 MB or 50,000 rows'),
                      style: TextStyle(
                        fontSize: 12,
                        color: ImportColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      tx('No export? Use the template'),
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Medicine name, batch number, expiry date, quantity and '
                      'selling price are required. Barcode, purchase rate and '
                      'reorder level are optional.',
                      style: TextStyle(color: ImportColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        OutlinedButton.icon(
                          onPressed: () => _downloadTemplate('xlsx'),
                          icon: const Icon(Icons.grid_on_rounded, size: 18),
                          label: Text(tx('Excel template')),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _downloadTemplate('csv'),
                          icon: const Icon(
                            Icons.description_outlined,
                            size: 18,
                          ),
                          label: Text(tx('CSV template')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Step 2 ------------------------------------------------------------------

  Widget _reviewStep(Map<String, dynamic> job) {
    final matching = (job['matchingRows'] as num?)?.toInt() ?? _rows.length;
    final from = matching == 0 ? 0 : (_page - 1) * _pageSize + 1;
    final to = ((_page - 1) * _pageSize + _rows.length);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: <Widget>[
            _steps(1),
            _fileHeader(job),
            const SizedBox(height: 8),
            _columnsCard(job),
            const SizedBox(height: 8),
            _summaryCard(),
            const SizedBox(height: 12),
            _filterBar(),
            if (_selected.isNotEmpty) _selectionBar(),
            const SizedBox(height: 8),
            if (_rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tx(_filter.isEmpty
                      ? 'No rows match your search.'
                      : tx('No ${_statusLabels[_filter]!.toLowerCase()} rows.')),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: ImportColors.textMuted),
                ),
              ),
            for (final row in _rows) _rowCard(row),
            if (matching > _pageSize)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  IconButton(
                    tooltip: tx('Previous page'),
                    onPressed: _page > 1
                        ? () => _run('Loading…', () => _reload(page: _page - 1))
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(tx('Rows $from–$to of $matching')),
                  IconButton(
                    tooltip: tx('Next page'),
                    onPressed: to < matching
                        ? () => _run('Loading…', () => _reload(page: _page + 1))
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _fileHeader(Map<String, dynamic> job) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.description_outlined),
        title: Text(tx(job['fileName']?.toString() ?? 'Stock file')),
        subtitle: Text(
          '${job['totalRows']} rows · ${job['fileType'].toString().toUpperCase()}',
        ),
        trailing: TextButton.icon(
          onPressed: () => _discard(job),
          icon: const Icon(Icons.close_rounded, size: 18),
          label: Text(tx('Start over')),
        ),
      ),
    );
  }

  Widget _columnsCard(Map<String, dynamic> job) {
    final headers = ((job['headers'] as List<dynamic>?) ?? const <dynamic>[])
        .map((h) => h.toString())
        .toList();
    final missing = ((job['missingColumns'] as List<dynamic>?) ?? const [])
        .map((f) => f.toString())
        .toList();
    final saved = (job['columnMap'] as Map<String, dynamic>?) ?? {};
    final changed = _fields.any(
      (f) => saved[f['key']]?.toString() != _columnDraft[f['key']],
    );
    final labelFor = {
      for (final f in _fields) f['key'].toString(): f['label'].toString(),
    };
    return Card(
      child: ExpansionTile(
        key: PageStorageKey<String>('columns-${job['id']}'),
        initiallyExpanded: missing.isNotEmpty,
        leading: Icon(
          missing.isEmpty ? Icons.check_circle_outline : Icons.error_outline,
          color: missing.isEmpty ? ImportColors.success : ImportColors.danger,
        ),
        title: Text(tx('Match columns')),
        subtitle: Text(
          tx(missing.isEmpty
              ? 'Every required column is matched. Open to check or change.'
              : 'Choose the column for: ${missing.map((m) => labelFor[m] ?? m).join(', ')}'),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: <Widget>[
          for (final field in _fields)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 170,
                    child: Text(
                      '${field['label']}${field['required'] == true ? ' *' : ''}',
                      style: TextStyle(
                        fontWeight: field['required'] == true
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  Expanded(
                    child: DropdownButton<String?>(
                      isExpanded: true,
                      value: headers.contains(_columnDraft[field['key']])
                          ? _columnDraft[field['key']]
                          : null,
                      hint: Text(tx('Not in my file')),
                      items: <DropdownMenuItem<String?>>[
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(tx('Not in my file')),
                        ),
                        for (final header in headers)
                          DropdownMenuItem<String?>(
                            value: header,
                            child: Text(
                              tx(header),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() {
                        // One column feeds one field.
                        for (final key in _columnDraft.keys.toList()) {
                          if (value != null && _columnDraft[key] == value) {
                            _columnDraft[key] = null;
                          }
                        }
                        _columnDraft[field['key'].toString()] = value;
                      }),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: changed ? _applyColumns : null,
              child: Text(tx('Use these columns')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryCard() {
    final s = _summary;
    Widget stat(String label, String value, {Color? color}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: ImportColors.surfaceMuted,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              tx(value),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: color ?? ImportColors.textPrimary,
              ),
            ),
            Text(
              tx(label),
              style: const TextStyle(fontSize: 12, color: ImportColors.textMuted),
            ),
          ],
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              tx('Totals to check against your old software'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                stat('Batches to add', '${s['rowsToImport'] ?? 0}'),
                stat('Total units', '${s['totalQuantity'] ?? 0}'),
                stat('Value at selling price', _money(s['stockValue'])),
                if (((s['purchaseValue'] as num?) ?? 0) > 0)
                  stat('Value at purchase rate', _money(s['purchaseValue'])),
                if (((s['addToExisting'] as num?) ?? 0) > 0)
                  stat('Added to existing batches', '${s['addToExisting']}'),
                if (((s['expiredBatches'] as num?) ?? 0) > 0)
                  stat(
                    'Already expired',
                    '${s['expiredBatches']}',
                    color: ImportColors.warning,
                  ),
                stat('Not in catalogue', '${s['notInCatalogue'] ?? 0}'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterBar() {
    final total = (_summary['totalRows'] as num?)?.toInt() ?? 0;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        for (final status in <String>['', ..._statusOrder])
          ChoiceChip(
            label: Text(
              '${_statusLabels[status]} (${status.isEmpty ? total : _count(status)})',
            ),
            selected: _filter == status,
            selectedColor: status == 'ERROR'
                ? ImportColors.dangerSoft
                : status == 'WARNING'
                ? ImportColors.warningSoft
                : ImportColors.primarySoft,
            onSelected: (_) {
              setState(() {
                _filter = status;
                _page = 1;
                _selected.clear();
              });
              _run('Loading…', () => _reload(page: 1));
            },
          ),
        SizedBox(
          width: 220,
          child: TextField(
            controller: _search,
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: tx('Find a medicine or batch'),
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) {
              _page = 1;
              _run('Searching…', () => _reload(page: 1));
            },
          ),
        ),
        if (_count('ERROR') > 0)
          OutlinedButton.icon(
            onPressed: () async {
              final ok = await _ask(
                title: 'Skip all ${_count('ERROR')} rows with errors?',
                message:
                    'They will be left out of the import. You can bring a row '
                    'back from the Skipped tab.',
                action: 'Skip them',
              );
              if (ok) await _skip(status: 'ERROR');
            },
            icon: const Icon(Icons.block, size: 18),
            label: Text(tx('Skip all rows with errors')),
          ),
      ],
    );
  }

  Widget _selectionBar() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        color: ImportColors.primarySoft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(tx('${_selected.length} selected')),
              TextButton.icon(
                onPressed: _setValueForSelected,
                icon: const Icon(Icons.edit_note, size: 18),
                label: Text(tx('Set a value')),
              ),
              TextButton.icon(
                onPressed: () => _skip(rowNos: _selected.toList()),
                icon: const Icon(Icons.block, size: 18),
                label: Text(tx('Skip')),
              ),
              TextButton(
                onPressed: () => setState(_selected.clear),
                child: Text(tx('Clear')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rowCard(Map<String, dynamic> row) {
    final rowNo = (row['rowNo'] as num).toInt();
    final status = row['status']?.toString() ?? '';
    final values = (row['values'] as Map<String, dynamic>?) ?? {};
    final errors = ((row['errors'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final warnings = ((row['warnings'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final catalog = row['catalog'] as Map<String, dynamic>?;
    final existing = row['existing'] as Map<String, dynamic>?;
    final skipped = row['skipped'] == true;
    final name = (values['medicineName']?.toString() ?? '').isNotEmpty
        ? values['medicineName'].toString()
        : tx('Row $rowNo');
    final details = <String>[
      tx('Row $rowNo'),
      if ((values['batchNumber'] ?? '').toString().isNotEmpty)
        'Batch ${values['batchNumber']}',
      if (values['expiryDate'] != null) 'Exp ${values['expiryDate']}',
      if (values['quantity'] != null) 'Qty ${values['quantity']}',
      if (values['sellingPrice'] != null) _money(values['sellingPrice']),
    ];

    return Card(
      key: ValueKey<String>('import-row-$rowNo'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Checkbox(
              value: _selected.contains(rowNo),
              onChanged: (on) => setState(
                () =>
                    on == true ? _selected.add(rowNo) : _selected.remove(rowNo),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          tx(name),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      _statusChip(status),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tx(details.join(' · ')),
                    style: const TextStyle(color: ImportColors.textSecondary),
                  ),
                  // A row skipped on its own (a totals line, zero quantity)
                  // only shows why. A row the owner skipped keeps its
                  // problems, greyed, in case they bring it back.
                  if (row['skipReason'] == null) ...<Widget>[
                    for (final e in errors)
                      _note(
                        Icons.error_outline,
                        e['message'].toString(),
                        skipped ? ImportColors.textMuted : ImportColors.danger,
                      ),
                    for (final w in warnings)
                      _note(
                        Icons.warning_amber_rounded,
                        w['message'].toString(),
                        skipped ? ImportColors.textMuted : ImportColors.warning,
                      ),
                  ],
                  if (row['skipReason'] != null)
                    _note(
                      Icons.info_outline,
                      row['skipReason'].toString(),
                      ImportColors.textMuted,
                    ),
                  if (row['skipReason'] == null) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      tx(catalog != null
                          ? 'In catalogue: ${catalog['name']}'
                                '${catalog['category'] != null ? ' · ${catalog['category']}' : ''}'
                          : 'Not in catalogue'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: ImportColors.textMuted,
                      ),
                    ),
                  ],
                  if (existing != null &&
                      existing['archived'] != true &&
                      !skipped)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: row['addToExisting'] == true,
                      onChanged: (on) => _setAddToExisting(row, on == true),
                      title: Text(
                        'Add to existing batch (${existing['quantity']} in hand'
                        '${existing['expiryDate'] != null ? ', expires ${existing['expiryDate']}' : ''})',
                      ),
                    ),
                  Wrap(
                    spacing: 4,
                    children: <Widget>[
                      if (row['skipReason'] == null)
                        TextButton.icon(
                          onPressed: () => _editRow(row),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: Text(tx('Fix')),
                        ),
                      if (row['skipReason'] == null)
                        TextButton.icon(
                          onPressed: () =>
                              _skip(rowNos: <int>[rowNo], skipped: !skipped),
                          icon: Icon(
                            skipped ? Icons.undo : Icons.block,
                            size: 16,
                          ),
                          label: Text(tx(skipped ? 'Include again' : 'Skip')),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(IconData icon, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(tx(text), style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String status) {
    final (Color bg, Color fg, String label) = switch (status) {
      'ERROR' => (ImportColors.dangerSoft, ImportColors.danger, 'Needs fixing'),
      'WARNING' => (ImportColors.warningSoft, ImportColors.warning, 'Check'),
      'SKIPPED' => (ImportColors.surfaceMuted, ImportColors.textMuted, 'Skipped'),
      _ => (ImportColors.primarySoft, ImportColors.primary, 'Ready'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        tx(label),
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _confirmBar() {
    final s = _summary;
    final errors = _count('ERROR');
    final canConfirm = s['canConfirm'] == true;
    return SafeArea(
      child: Material(
        elevation: 8,
        color: ImportColors.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  tx(errors > 0
                      ? tx('$errors row(s) need fixing or skipping before you can confirm')
                      : '${s['rowsToImport'] ?? 0} batch(es) · ${s['totalQuantity'] ?? 0} units · ${_money(s['stockValue'])}'),
                  style: TextStyle(
                    color: errors > 0
                        ? ImportColors.danger
                        : ImportColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: canConfirm && !_busy ? _confirm : null,
                icon: const Icon(Icons.check_rounded),
                label: Text(tx('Confirm import')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Step 3 ------------------------------------------------------------------

  Widget _doneStep(Map<String, dynamic> job) {
    final result = (job['result'] as Map<String, dynamic>?) ?? {};
    final summary = (result['summary'] as Map<String, dynamic>?) ?? {};
    final counts = (summary['counts'] as Map<String, dynamic>?) ?? {};
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _steps(2),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: <Widget>[
                    Icon(
                      Icons.check_circle_rounded,
                      size: 48,
                      color: ImportColors.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tx('Stock added'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${result['created'] ?? 0} new batch(es) added'
                      '${((result['addedToExisting'] as num?) ?? 0) > 0 ? ', ${result['addedToExisting']} added to existing batches' : ''}'
                      ' · ${result['totalQuantity'] ?? 0} units'
                      '${((counts['SKIPPED'] as num?) ?? 0) > 0 ? '\n${counts['SKIPPED']} row(s) skipped' : ''}',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'From ${job['fileName']}',
                      style: const TextStyle(color: ImportColors.textMuted),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: <Widget>[
                        FilledButton.icon(
                          onPressed: () =>
                              Navigator.of(context).pushNamed('/inventory'),
                          icon: const Icon(Icons.inventory_2_outlined),
                          label: Text(tx('Open stock list')),
                        ),
                        OutlinedButton(
                          onPressed: () => setState(_resetToUpload),
                          child: Text(tx('Import another file')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _money(Object? value) {
  final amount = (value as num?)?.toDouble() ?? 0;
  return '₹${amount.toStringAsFixed(2)}';
}

/// Correct one row. Starts from the row's checked values (or the file's cell).
class _EditRowDialog extends StatefulWidget {
  const _EditRowDialog({
    required this.row,
    required this.fields,
    required this.columnMap,
  });

  final Map<String, dynamic> row;
  final List<Map<String, dynamic>> fields;
  final Map<String, String?> columnMap;

  @override
  State<_EditRowDialog> createState() => _EditRowDialogState();
}

class _EditRowDialogState extends State<_EditRowDialog> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _initial = {};

  @override
  void initState() {
    super.initState();
    final values = (widget.row['values'] as Map<String, dynamic>?) ?? {};
    final raw = (widget.row['raw'] as Map<String, dynamic>?) ?? {};
    final edits = (widget.row['edits'] as Map<String, dynamic>?) ?? {};
    for (final field in widget.fields) {
      final key = field['key'].toString();
      final header = widget.columnMap[key];
      final Object? start = edits.containsKey(key)
          ? edits[key]
          : (values[key] ?? (header != null ? raw[header] : null));
      final text = start?.toString() ?? '';
      _initial[key] = text;
      _controllers[key] = TextEditingController(text: text);
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _errorFor(String key) {
    final errors = ((widget.row['errors'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((e) => e['field'] == key)
        .map((e) => e['message'].toString())
        .toList();
    return errors.isEmpty ? null : errors.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Fix row ${widget.row['rowNo']}'),
      content: SizedBox(
        width: dialogWidth(context, 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final field in widget.fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _controllers[field['key']],
                    decoration: InputDecoration(
                      labelText:
                          '${field['label']}${field['required'] == true ? ' *' : ''}',
                      helperText: field['key'] == 'expiryDate'
                          ? 'e.g. 2027-03-31, 31/03/2027, 03/27 or MAR-27'
                          : null,
                      errorText: _errorFor(field['key'].toString()),
                      errorMaxLines: 3,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tx('Cancel')),
        ),
        FilledButton(
          onPressed: () {
            final changes = <String, dynamic>{};
            _controllers.forEach((key, controller) {
              if (controller.text.trim() != _initial[key]!.trim()) {
                changes[key] = controller.text.trim();
              }
            });
            Navigator.of(context).pop(changes);
          },
          child: Text(tx('Save and check')),
        ),
      ],
    );
  }
}

/// Set one field to the same value on every selected row.
class _BulkValueDialog extends StatefulWidget {
  const _BulkValueDialog({required this.fields, required this.count});

  final List<Map<String, dynamic>> fields;
  final int count;

  @override
  State<_BulkValueDialog> createState() => _BulkValueDialogState();
}

class _BulkValueDialogState extends State<_BulkValueDialog> {
  final TextEditingController _value = TextEditingController();
  String? _field;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tx('Set a value on ${widget.count} rows')),
      content: SizedBox(
        width: dialogWidth(context, 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            DropdownButtonFormField<String>(
              initialValue: _field,
              decoration: InputDecoration(
                labelText: tx('Field'),
                border: OutlineInputBorder(),
              ),
              items: <DropdownMenuItem<String>>[
                for (final f in widget.fields)
                  if (f['key'] != 'medicineName' && f['key'] != 'barcode')
                    DropdownMenuItem<String>(
                      value: f['key'].toString(),
                      child: Text(tx(f['label'].toString())),
                    ),
              ],
              onChanged: (v) => setState(() => _field = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _value,
              decoration: InputDecoration(
                labelText: tx('Value'),
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tx('Cancel')),
        ),
        FilledButton(
          onPressed: _field == null || _value.text.trim().isEmpty
              ? null
              : () => Navigator.of(context)
                    .pop(MapEntry<String, String>(_field!, _value.text.trim())),
          child: Text(tx('Set')),
        ),
      ],
    );
  }
}
