import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/theme/brand_colors.dart';
import '../widgets/app_shell.dart';
import 'shop_details_screen.dart';
import '../l10n/catalog.dart';

class ShopListScreen extends StatefulWidget {
  const ShopListScreen({super.key, this.initialStatus = 'ALL'});

  /// ALL, ACTIVE, PENDING or SUSPENDED.
  final String initialStatus;

  @override
  State<ShopListScreen> createState() => _ShopListScreenState();
}

class _ShopListScreenState extends State<ShopListScreen> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _shops = [];
  late String _status = widget.initialStatus;
  int _page = 1;
  int _pageSize = 20;
  int _total = 0;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadShops();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadShops() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    final query = <String, String>{
      'page': '$_page',
      'pageSize': '$_pageSize',
      if (_searchController.text.trim().isNotEmpty)
        'search': _searchController.text.trim(),
      if (_status != 'ALL') 'status': _status,
    };
    try {
      final uri = Uri.parse('$_apiBaseUrl/api/admin/shops')
          .replace(queryParameters: query);
      final response = await http
          .get(uri, headers: ApiSession.headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw Exception('Could not load shops (${response.statusCode})');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _shops = (data['items'] as List<dynamic>? ?? [])
              .map((e) => e as Map<String, dynamic>)
              .toList();
          _total = data['total'] as int? ?? 0;
          _pageSize = data['pageSize'] as int? ?? _pageSize;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not load shops. Try again.');
      debugPrint('Failed to load shop list: $error');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _openDetails(dynamic shop) {
    final storeId = shop is Map<String, dynamic>
        ? shop['_id']?.toString()
        : null;
    if (storeId == null || storeId.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShopDetailsScreen(storeId: storeId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pageCount = (_total / _pageSize).ceil().clamp(1, 1 << 30);
    return AppShell(
      selectedTab: AppTab.shops,
      showBack: true,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('shops_search'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      hintText: tx('Search shops'),
                      isDense: true,
                      filled: true,
                      fillColor: BrandColors.surface,
                      prefixIcon: const Icon(Icons.search_rounded, color: BrandColors.muted),
                      suffixIcon: IconButton(
                        tooltip: tx('Search'),
                        onPressed: _search,
                        icon: const Icon(Icons.arrow_forward_rounded, color: BrandColors.header),
                      ),
                      enabledBorder: _fieldBorder(BrandColors.outlineStrong),
                      focusedBorder: _fieldBorder(BrandColors.header, width: 1.5),
                      border: _fieldBorder(BrandColors.outlineStrong),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  key: const Key('shops_add'),
                  style: FilledButton.styleFrom(
                    backgroundColor: BrandColors.header,
                    foregroundColor: BrandColors.onHeader,
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    await Navigator.of(context).pushNamed('/create-shop');
                    _loadShops();
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tx('Add shop')),
                ),
              ],
            ),
          ),
          // Status as chips, like the other lists in the app.
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              children: [
                for (final (value, label) in const [
                  ('ALL', 'All'),
                  ('ACTIVE', 'Active'),
                  ('PENDING', 'Pending'),
                  ('SUSPENDED', 'Suspended'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('shops_status_$value'),
                      label: Text(tx(label)),
                      selected: _status == value,
                      showCheckmark: false,
                      backgroundColor: BrandColors.surface,
                      selectedColor: BrandColors.header,
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _status == value ? BrandColors.onHeader : BrandColors.body,
                      ),
                      side: BorderSide(
                        color: _status == value ? BrandColors.header : BrandColors.outline,
                      ),
                      shape: const StadiumBorder(),
                      onSelected: (_) {
                        if (_status == value) return;
                        setState(() {
                          _status = value;
                          _page = 1;
                        });
                        _loadShops();
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (!_isLoading && _error == null && _shops.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _total == 1
                      ? tx('1 shop')
                      : tx('{} shops').replaceFirst('{}', '$_total'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: BrandColors.muted,
                  ),
                ),
              ),
            ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: BrandColors.header),
                      onPressed: _loadShops,
                      icon: const Icon(Icons.refresh),
                      label: Text(tx(_error!)),
                    ),
                  )
                : _shops.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storefront_outlined, size: 48, color: BrandColors.muted),
                        const SizedBox(height: 8),
                        Text(
                          tx('No shops found'),
                          style: const TextStyle(fontWeight: FontWeight.w600, color: BrandColors.body),
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    color: BrandColors.header,
                    onRefresh: _loadShops,
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      itemCount: _shops.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final shop = _shops[index];
                        return _ShopCard(
                          key: ValueKey(shop['_id']),
                          shop: shop,
                          onTap: () => _openDetails(shop),
                        );
                      },
                    ),
                  ),
          ),
          // Only when there is more than one page.
          if (!_isLoading && _error == null && pageCount > 1)
            SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: tx('Previous page'),
                    onPressed: _page > 1
                        ? () {
                            setState(() => _page--);
                            _loadShops();
                          }
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    tx('Page $_page of $pageCount'),
                    style: const TextStyle(color: BrandColors.body),
                  ),
                  IconButton(
                    tooltip: tx('Next page'),
                    onPressed: _page < pageCount
                        ? () {
                            setState(() => _page++);
                            _loadShops();
                          }
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _search() {
    _page = 1;
    _loadShops();
  }

  static OutlineInputBorder _fieldBorder(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
}

class _ShopCard extends StatelessWidget {
  final Map<String, dynamic> shop;
  final VoidCallback onTap;

  const _ShopCard({super.key, required this.shop, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final shopName = (shop['shopName'] ?? 'Unknown Shop').toString();
    final shopId = shop['_id']?.toString() ?? '';
    final status = (shop['status']?.toString() ?? '').toUpperCase();
    final address = shop['address'];
    final city = address is Map
        ? (address['city'] ?? address['line1'] ?? '').toString().trim()
        : '';
    final phone = (shop['phoneE164'] ?? '').toString().trim();
    // Where the shop is and how to reach it; the short ID when neither is set.
    final details = [city, phone].where((s) => s.isNotEmpty).join(' · ');
    final shortId = shopId.length > 8 ? shopId.substring(0, 8) : shopId;
    final (pillBg, pillFg, pillText) = switch (status) {
      'ACTIVE' => (BrandColors.successBg, BrandColors.successFg, 'Active'),
      'PENDING' => (BrandColors.warningBg, BrandColors.warningFg, 'Pending'),
      'SUSPENDED' => (BrandColors.dangerBg, BrandColors.dangerFg, 'Suspended'),
      _ => (BrandColors.neutralBg, BrandColors.neutralFg, status),
    };

    return Material(
      color: BrandColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BrandColors.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: BrandColors.primaryTint,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.storefront_rounded, color: BrandColors.header),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(shopName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: BrandColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      details.isNotEmpty ? details : tx('ID {}').replaceFirst('{}', shortId),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: BrandColors.muted),
                    ),
                  ],
                ),
              ),
              if (pillText.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    tx(pillText),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pillFg),
                  ),
                ),
              ],
              const Icon(Icons.chevron_right_rounded, color: BrandColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
