import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/theme/brand_colors.dart';
import '../utils/money.dart';
import '../utils/toast.dart';
import '../widgets/app_shell.dart';
import '../l10n/catalog.dart';

const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8000',
);

/// Master catalogue (from PR #15): the shared list of ~2.5 lakh medicines and
/// pharmacy products, inside Stock.
///
/// Search by brand, salt/composition, company or barcode, narrow by category,
/// and add products to "My medicines" in one tap. Adding never creates stock:
/// the medicine starts at 0 and real batches come from the supplier bill.
class MasterCatalogueScreen extends StatefulWidget {
  const MasterCatalogueScreen({super.key});

  @override
  State<MasterCatalogueScreen> createState() => _MasterCatalogueScreenState();
}

class _MasterCatalogueScreenState extends State<MasterCatalogueScreen> {
  static const int _pageSize = 40;

  final TextEditingController _search = TextEditingController();
  Timer? _debounce;

  List<Map<String, dynamic>> _categories = const [];
  String? _category;
  final List<Map<String, dynamic>> _items = [];
  final Set<String> _selected = {};
  final Set<String> _adding = {};
  int _total = 0;
  int? _catalogueSize;
  bool _loading = true;
  bool _loadingMore = false;
  bool _downloading = false;
  String? _error;

  /// The most rows one download holds (same as the server's limit).
  static const int downloadLimit = 5000;

  @override
  void initState() {
    super.initState();
    _loadCategories();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<http.Response> _get(Uri uri) async {
    var response = await http.get(uri, headers: ApiSession.headers).timeout(
          const Duration(seconds: 30),
        );
    if (response.statusCode == 401 && await ApiSession.refresh()) {
      response = await http.get(uri, headers: ApiSession.headers).timeout(
            const Duration(seconds: 30),
          );
    }
    return response;
  }

  Map<String, dynamic> _decode(http.Response response) =>
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

  Future<void> _loadCategories() async {
    try {
      final response = await _get(Uri.parse('$_apiBaseUrl/api/catalog/categories'));
      if (response.statusCode != 200) return;
      final categories = [
        for (final raw in _decode(response)['categories'] as List<dynamic>? ?? const [])
          if (raw is Map<String, dynamic>) raw,
      ];
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _catalogueSize = categories.fold<int>(
            0, (sum, c) => sum + ((c['itemCount'] as num?)?.toInt() ?? 0));
      });
    } catch (error) {
      debugPrint('Could not load catalogue categories: $error');
    }
  }

  Future<void> _load({bool more = false}) async {
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
      }
    });
    try {
      final uri = Uri.parse('$_apiBaseUrl/api/catalog/items').replace(queryParameters: {
        'limit': '$_pageSize',
        'offset': '${more ? _items.length : 0}',
        if (_category != null) 'category': _category!,
        if (_search.text.trim().isNotEmpty) 'search': _search.text.trim(),
      });
      final response = await _get(uri);
      final data = _decode(response);
      if (response.statusCode != 200) {
        throw Exception(data['message'] ?? 'Could not load the catalogue');
      }
      if (!mounted) return;
      setState(() {
        if (!more) _items.clear();
        _items.addAll([
          for (final raw in data['items'] as List<dynamic>? ?? const [])
            if (raw is Map<String, dynamic>) raw,
        ]);
        _total = (data['total'] as num?)?.toInt() ?? _items.length;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  /// Adds products to the shop's medicines list; returns how many were added.
  Future<int> _addToShop(List<String> ids) async {
    setState(() => _adding.addAll(ids));
    try {
      Future<http.Response> send() => http
          .post(
            Uri.parse('$_apiBaseUrl/api/catalog/import'),
            headers: ApiSession.headers,
            body: jsonEncode({'itemIds': ids}),
          )
          .timeout(const Duration(seconds: 60));
      var response = await send();
      if (response.statusCode == 401 && await ApiSession.refresh()) {
        response = await send();
      }
      final data = _decode(response);
      if (response.statusCode != 201) {
        throw Exception(data['message'] ?? 'Could not add to your medicines');
      }
      final created = (data['created'] as List<dynamic>? ?? const []).length;
      final skipped = (data['skipped'] as List<dynamic>? ?? const []).length;
      if (!mounted) return created;
      setState(() {
        for (final item in _items) {
          if (ids.contains(item['id'])) item['inMyShop'] = true;
        }
        _selected.removeAll(ids);
      });
      AppToast.show(
        context,
        created == 0
            ? 'Already in your medicines'
            : '$created added to your medicines'
                '${skipped > 0 ? ' · $skipped already there' : ''}. Stock starts at 0.',
      );
      return created;
    } catch (error) {
      if (mounted) {
        AppToast.show(context, error.toString().replaceFirst('Exception: ', ''),
            success: false);
      }
      return 0;
    } finally {
      if (mounted) setState(() => _adding.removeAll(ids));
    }
  }

  Future<void> _barcodeLookup() async {
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => const _BarcodeDialog(),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final response = await _get(Uri.parse('$_apiBaseUrl/api/barcode/lookup')
          .replace(queryParameters: {'code': code.trim()}));
      final data = _decode(response);
      if (response.statusCode != 200) {
        throw Exception(data['message'] ?? 'Lookup failed');
      }
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: BrandColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => _BarcodeResultSheet(
          result: data,
          onAdd: (id) => _addToShop([id]),
        ),
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(context, error.toString().replaceFirst('Exception: ', ''),
            success: false);
      }
    }
  }

  /// Saves the medicines shown (this category and search) as a CSV file
  /// that opens in Excel.
  Future<void> _download() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final uri = Uri.parse('$_apiBaseUrl/api/catalog/export').replace(queryParameters: {
        if (_category != null) 'category': _category!,
        if (_search.text.trim().isNotEmpty) 'search': _search.text.trim(),
      });
      final response = await _get(uri);
      if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}');
      final matched = int.tryParse(response.headers['x-total-count'] ?? '');
      final name = [
        'catalogue',
        if (_category != null) _category!,
        if (_search.text.trim().isNotEmpty) _search.text.trim(),
      ].join('-').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      await FileSaver.instance.saveFile(
        name: name,
        bytes: Uint8List.fromList(response.bodyBytes),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
      if (!mounted) return;
      AppToast.show(
        context,
        matched != null && matched > downloadLimit
            ? tx('Saved the first ${_grouped(downloadLimit)} of ${_grouped(matched)}. Pick a category or search to narrow it.')
            : tx('Medicine list saved'),
      );
    } catch (error) {
      debugPrint('Catalogue download failed: $error');
      if (mounted) {
        AppToast.show(context, tx('Could not download the list. Try again.'), success: false);
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _showItem(Map<String, dynamic> item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: BrandColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => _ItemSheet(
        item: item,
        onAdd: () async {
          final added = await _addToShop([item['id'].toString()]);
          if (added >= 0 && sheetContext.mounted) Navigator.of(sheetContext).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      selectedTab: AppTab.stock,
      showBack: true,
      body: Container(
        color: BrandColors.canvas,
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _heading(),
                    const SizedBox(height: 12),
                    _searchRow(),
                    const SizedBox(height: 10),
                    _categoryChips(),
                    const SizedBox(height: 12),
                    ..._list(),
                  ],
                ),
              ),
            ),
            if (_selected.isNotEmpty) _selectionBar(),
          ],
        ),
      ),
    );
  }

  Widget _heading() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tx('Master catalogue'),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: BrandColors.heading,
                  ),
                ),
              ),
              // Downloads what is shown: this category and search.
              TextButton.icon(
                key: const Key('master_download'),
                onPressed: _downloading || _total == 0 ? null : _download,
                style: TextButton.styleFrom(foregroundColor: BrandColors.header),
                icon: _downloading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded, size: 20),
                label: Text(tx('Download list')),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            tx(_catalogueSize == null
                ? 'Every medicine and pharmacy product, ready to add to your shop'
                : tx('${_grouped(_catalogueSize!)} products · add any of them to your medicines')),
            style: const TextStyle(fontSize: 13, color: BrandColors.muted),
          ),
        ],
      );

  Widget _searchRow() => Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('master_search'),
              controller: _search,
              onChanged: _onSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: tx('Search brand, salt, company or barcode'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _search.clear();
                          _load();
                        },
                      ),
                filled: true,
                fillColor: BrandColors.surface,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: BrandColors.outline),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: BrandColors.outline),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              key: const Key('master_barcode'),
              onPressed: _barcodeLookup,
              style: OutlinedButton.styleFrom(
                foregroundColor: BrandColors.header,
                backgroundColor: BrandColors.surface,
                side: const BorderSide(color: BrandColors.outline),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: Text(tx('Barcode')),
            ),
          ),
        ],
      );

  Widget _categoryChips() {
    Widget chip(String label, String? value, int? count) {
      final selected = _category == value;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(tx(count == null ? label : '$label  ${_grouped(count)}')),
          selected: selected,
          showCheckmark: false,
          selectedColor: BrandColors.primarySurface,
          backgroundColor: BrandColors.surface,
          side: BorderSide(color: selected ? BrandColors.primary : BrandColors.outline),
          labelStyle: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? BrandColors.header : BrandColors.body,
          ),
          onSelected: (_) {
            setState(() => _category = value);
            _load();
          },
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          chip('All', null, null),
          for (final category in _categories)
            chip(
              category['category'].toString(),
              category['category'].toString(),
              (category['itemCount'] as num?)?.toInt(),
            ),
        ],
      ),
    );
  }

  List<Widget> _list() {
    if (_loading && _items.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return [
        Center(
          child: Column(
            children: [
              Text(tx(_error!), style: const TextStyle(color: BrandColors.muted)),
              TextButton(onPressed: _load, child: Text(tx('Try again'))),
            ],
          ),
        ),
      ];
    }
    if (_items.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            tx('Nothing matches. Try the brand name, the salt (e.g. paracetamol) or scan the barcode.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: BrandColors.muted),
          ),
        ),
      ];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 2),
        child: Text(
          '${_grouped(_total)} match${_total == 1 ? '' : 'es'}',
          style: const TextStyle(fontSize: 12.5, color: BrandColors.muted),
        ),
      ),
      for (final item in _items) _itemTile(item),
      if (_items.length < _total)
        Center(
          child: _loadingMore
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(),
                )
              : TextButton(
                  key: const Key('master_load_more'),
                  onPressed: () => _load(more: true),
                  child: Text(tx('Show more')),
                ),
        ),
    ];
  }

  Widget _itemTile(Map<String, dynamic> item) {
    final id = item['id'].toString();
    final inShop = item['inMyShop'] == true;
    final adding = _adding.contains(id);
    final subtitle = [
      item['composition']?.toString() ?? '',
      item['manufacturer']?.toString() ?? '',
    ].where((part) => part.isNotEmpty).join(' · ');
    return Card(
      key: Key('master_item_$id'),
      elevation: 0,
      color: BrandColors.surface,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: _selected.contains(id) ? BrandColors.primary : BrandColors.outline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showItem(item),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 12, 10),
          child: Row(
            children: [
              Checkbox(
                value: inShop || _selected.contains(id),
                activeColor: inShop ? BrandColors.outlineStrong : BrandColors.primary,
                onChanged: inShop
                    ? null
                    : (checked) => setState(() {
                          checked == true ? _selected.add(id) : _selected.remove(id);
                        }),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(item['name']?.toString() ?? ''),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: BrandColors.ink,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        tx(subtitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: BrandColors.muted),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _tag(_formLabel(item), BrandColors.primaryTint, BrandColors.header),
                        if ((item['defaultPrice'] as num? ?? 0) > 0)
                          _tag('MRP ${rupees(item['defaultPrice'] as num)}',
                              BrandColors.neutralBg, BrandColors.neutralFg),
                        if (item['prescriptionRequired'] == true)
                          _tag('Rx', BrandColors.dangerBg, BrandColors.dangerFg),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (inShop)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_circle_rounded, color: BrandColors.success, size: 18),
                    SizedBox(width: 4),
                    Text(tx('In my shop'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: BrandColors.successFg,
                        )),
                  ],
                )
              else
                SizedBox(
                  height: 36,
                  child: FilledButton.tonal(
                    key: Key('master_add_$id'),
                    onPressed: adding ? null : () => _addToShop([id]),
                    style: FilledButton.styleFrom(
                      backgroundColor: BrandColors.primarySurface,
                      foregroundColor: BrandColors.header,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: adding
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(tx('Add'), style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectionBar() => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: const BoxDecoration(
          color: BrandColors.surface,
          border: Border(top: BorderSide(color: BrandColors.outline)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              TextButton(
                onPressed: () => setState(_selected.clear),
                child: Text(tx('Clear')),
              ),
              const Spacer(),
              FilledButton.icon(
                key: const Key('master_add_selected'),
                onPressed: _adding.isNotEmpty ? null : () => _addToShop(_selected.toList()),
                style: FilledButton.styleFrom(
                  backgroundColor: BrandColors.header,
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(
                  tx('Add ${_selected.length} to my medicines'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
}

Widget _tag(String text, Color bg, Color fg) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(tx(text), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
    );

String _formLabel(Map<String, dynamic> item) {
  const labels = {
    'tablet': 'Tablet',
    'capsule': 'Capsule',
    'syrup': 'Syrup / liquid',
    'drops': 'Drops',
    'injection': 'Injection',
    'cream_gel': 'Cream / gel',
    'powder': 'Powder',
    'inhaler': 'Inhaler',
    'other': 'Other',
  };
  final form = labels[item['form']] ?? item['dosageForm']?.toString() ?? '';
  final unit = item['baseUnit']?.toString() ?? '';
  return unit.isEmpty ? form : tx('$form · sold by $unit');
}

String _grouped(int value) {
  final text = value.toString();
  if (text.length <= 3) return text;
  final last3 = text.substring(text.length - 3);
  var rest = text.substring(0, text.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${parts.join(',')},$last3';
}

/// Everything the master catalogue knows about one product.
class _ItemSheet extends StatelessWidget {
  const _ItemSheet({required this.item, required this.onAdd});

  final Map<String, dynamic> item;
  final Future<void> Function() onAdd;

  @override
  Widget build(BuildContext context) {
    final inShop = item['inMyShop'] == true;
    Widget row(String label, String? value) {
      if (value == null || value.trim().isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(tx(label), style: const TextStyle(color: BrandColors.muted, fontSize: 13)),
            ),
            Expanded(
              child: Text(tx(value), style: const TextStyle(fontSize: 13.5, color: BrandColors.ink)),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(item['name']?.toString() ?? ''),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                _tag(_formLabel(item), BrandColors.primaryTint, BrandColors.header),
                if (item['prescriptionRequired'] == true)
                  _tag('Prescription needed', BrandColors.dangerBg, BrandColors.dangerFg),
              ],
            ),
            const SizedBox(height: 10),
            row('Composition', item['composition']?.toString()),
            row('Company', item['manufacturer']?.toString()),
            row('Category', item['category']?.toString()),
            row('Pack', item['pack']?.toString()),
            row('MRP', (item['defaultPrice'] as num? ?? 0) > 0 ? rupees(item['defaultPrice'] as num) : null),
            row('Barcode', item['barcode']?.toString()),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: inShop
                  ? OutlinedButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.check_circle_rounded),
                      label: Text(tx('Already in your medicines')),
                    )
                  : FilledButton.icon(
                      key: const Key('master_sheet_add'),
                      onPressed: onAdd,
                      style: FilledButton.styleFrom(
                        backgroundColor: BrandColors.header,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(tx('Add to my medicines'),
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
            ),
            if (!inShop)
              Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  tx('It starts with 0 in stock. Add batches from the supplier bill or Stock & batches.'),
                  style: TextStyle(fontSize: 12, color: BrandColors.muted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BarcodeDialog extends StatefulWidget {
  const _BarcodeDialog();

  @override
  State<_BarcodeDialog> createState() => _BarcodeDialogState();
}

class _BarcodeDialogState extends State<_BarcodeDialog> {
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tx('Look up a barcode')),
      content: TextField(
        key: const Key('barcode_input'),
        controller: _code,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Za-z]'))],
        decoration: InputDecoration(
          hintText: tx('Scan with a barcode reader or type the number'),
          prefixIcon: Icon(Icons.qr_code_scanner_rounded),
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tx('Cancel'))),
        FilledButton(
          key: const Key('barcode_submit'),
          style: FilledButton.styleFrom(backgroundColor: BrandColors.header),
          onPressed: () => Navigator.of(context).pop(_code.text),
          child: Text(tx('Look up')),
        ),
      ],
    );
  }
}

/// What a barcode is: the master product, your stock of it, or an outside record.
class _BarcodeResultSheet extends StatelessWidget {
  const _BarcodeResultSheet({required this.result, required this.onAdd});

  final Map<String, dynamic> result;
  final Future<int> Function(String id) onAdd;

  @override
  Widget build(BuildContext context) {
    final catalog = result['catalog'] as Map<String, dynamic>?;
    final inventory = result['inventory'] as List<dynamic>? ?? const [];
    final external = result['external'] as List<dynamic>? ?? const [];
    final found = result['found'] == true;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(found ? Icons.check_circle_rounded : Icons.help_outline_rounded,
                    color: found ? BrandColors.success : BrandColors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Barcode ${result['barcode']}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(tx(result['message']?.toString() ?? ''),
                style: const TextStyle(color: BrandColors.muted)),
            if (catalog != null) ...[
              const SizedBox(height: 14),
              Text(tx(catalog['name']?.toString() ?? ''),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              Text(
                tx([
                  catalog['composition'],
                  catalog['manufacturer'],
                  if ((catalog['price'] as num? ?? 0) > 0) 'MRP ${rupees(catalog['price'] as num)}',
                ].where((part) => part != null && part.toString().isNotEmpty).join(' · ')),
                style: const TextStyle(fontSize: 12.5, color: BrandColors.muted),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('barcode_add'),
                  style: FilledButton.styleFrom(backgroundColor: BrandColors.header),
                  onPressed: () async {
                    await onAdd(catalog['id'].toString());
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tx('Add to my medicines')),
                ),
              ),
            ],
            if (inventory.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(tx('In your stock'), style: TextStyle(fontWeight: FontWeight.w700)),
              for (final raw in inventory)
                if (raw is Map)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${raw['name']} · batch ${raw['batchNumber']} · '
                      '${raw['quantity']} ${raw['unit'] ?? ''} left'
                      '${raw['expiryDate'] != null ? ' · exp ${raw['expiryDate']}' : ''}',
                      style: const TextStyle(fontSize: 13, color: BrandColors.body),
                    ),
                  ),
            ],
            if (catalog == null && external.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final raw in external)
                if (raw is Map)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '${raw['name']}${raw['brand'] != null ? ' · ${raw['brand']}' : ''}'
                      '\n${raw['note'] ?? ''}',
                      style: const TextStyle(fontSize: 13, color: BrandColors.body),
                    ),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}
