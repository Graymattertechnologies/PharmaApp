import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../app_config.dart';
import '../core/theme/brand_colors.dart';
import '../l10n/catalog.dart';

/// Lets the bar above the app move between pages.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// A Super Admin has no shop, so shop screens need one to be opened first.
/// Returns true when a shop is in use (always, for a shop owner).
Future<bool> ensureShopOpen(BuildContext context, {bool change = false}) async {
  if (!ApiSession.isSuperAdmin) return true;
  if (ApiSession.openShopId != null && !change) return true;
  final picked = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _ShopPicker(),
  );
  if (picked == null) return false;
  ApiSession.openShop(picked['_id'].toString(), picked['shopName']?.toString() ?? '');
  return true;
}

class _ShopPicker extends StatefulWidget {
  const _ShopPicker();

  @override
  State<_ShopPicker> createState() => _ShopPickerState();
}

class _ShopPickerState extends State<_ShopPicker> {
  final TextEditingController _search = TextEditingController();
  Timer? _wait;
  List<Map<String, dynamic>>? _shops;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final term = _search.text.trim();
    setState(() => _failed = false);
    try {
      final origin = AppConfig.baseUrl.replaceFirst(RegExp(r'/api(/v1)?/?$'), '');
      final uri = Uri.parse('$origin/api/admin/shops').replace(
        queryParameters: {'page': '1', 'pageSize': '50', if (term.isNotEmpty) 'search': term},
      );
      final res = await http.get(uri, headers: ApiSession.headers).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) throw Exception('${res.statusCode}');
      final items = (jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>)['items'] as List? ?? const [];
      if (mounted && term == _search.text.trim()) {
        setState(() => _shops = items.cast<Map<String, dynamic>>());
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shops = _shops;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                tx('Choose a shop'),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(tx("You will see and change this shop's real data.")),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                key: const Key('shop_picker_search'),
                controller: _search,
                decoration: InputDecoration(
                  hintText: tx('Search shops'),
                  prefixIcon: const Icon(Icons.search),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) {
                  _wait?.cancel();
                  _wait = Timer(const Duration(milliseconds: 300), _load);
                },
              ),
            ),
            Expanded(
              child: _failed
                  ? Center(
                      child: TextButton(onPressed: _load, child: Text(tx('Could not load shops. Try again.'))),
                    )
                  : shops == null
                      ? const Center(child: CircularProgressIndicator())
                      : shops.isEmpty
                          ? Center(child: Text(tx('No shops found')))
                          : ListView(
                              children: [
                                for (final shop in shops)
                                  ListTile(
                                    leading: const Icon(Icons.storefront_rounded),
                                    title: Text(shop['shopName']?.toString() ?? ''),
                                    subtitle: Text(tx(shop['status']?.toString() ?? '')),
                                    trailing: shop['_id']?.toString() == ApiSession.openShopId
                                        ? const Icon(Icons.check, color: BrandColors.header)
                                        : null,
                                    onTap: () => Navigator.of(context).pop(shop),
                                  ),
                              ],
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Always-visible reminder of which shop a Super Admin is working in.
class ShopInUseBar extends StatelessWidget {
  const ShopInUseBar({super.key, required this.child});

  final Widget child;

  void _home() => appNavigatorKey.currentState?.pushNamedAndRemoveUntil('/dashboard', (_) => false);

  Future<void> _change() async {
    final context = appNavigatorKey.currentState?.overlay?.context;
    if (context == null) return;
    final before = ApiSession.openShopId;
    // Open pages still hold the old shop, so go back to Home after a change.
    if (await ensureShopOpen(context, change: true) && before != ApiSession.openShopId) _home();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: ApiSession.shopInUse,
      child: child,
      builder: (context, _, child) {
        final open = ApiSession.openShopId != null;
        return Column(
          children: [
            if (open)
              Material(
                color: const Color(0xFFFEF3C7),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Row(
                      children: [
                        const Icon(Icons.storefront_rounded, size: 18, color: Color(0xFF92400E)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            ApiSession.shopName ?? '',
                            key: const Key('shop_in_use_name'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF92400E)),
                          ),
                        ),
                        TextButton(
                          key: const Key('shop_in_use_change'),
                          onPressed: _change,
                          child: Text(tx('Change')),
                        ),
                        TextButton(
                          key: const Key('shop_in_use_exit'),
                          onPressed: () {
                            ApiSession.closeShop();
                            _home();
                          },
                          child: Text(tx('Exit shop')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: MediaQuery.removePadding(context: context, removeTop: open, child: child!),
            ),
          ],
        );
      },
    );
  }
}
