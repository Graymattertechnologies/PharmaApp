import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api_session.dart';
import '../core/theme/brand_colors.dart';
import '../utils/toast.dart';
import '../l10n/catalog.dart';
import 'support_alerts.dart';

// The pending steps for the signed-in user. The same list drives the banner,
// the popup and the action-required emails on the server.
class ActionRequiredBanner extends StatefulWidget {
  const ActionRequiredBanner({super.key});

  @override
  State<ActionRequiredBanner> createState() => _ActionRequiredBannerState();
}

class _ActionRequiredBannerState extends State<ActionRequiredBanner> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  List<Map<String, dynamic>> _actions = [];
  bool _loading = false;
  // Closed with ×; it comes back the next time Settings opens.
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _loadActions();
  }

  /// Fetches the pending steps. Returns an empty list when nothing is due.
  Future<void> _loadActions() async {
    try {
      final response = await http
          .get(
            Uri.parse('$_apiBaseUrl/api/notifications/action-required'),
            headers: ApiSession.headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final items = data['items'] as List<dynamic>? ?? [];
      if (!mounted) return;
      setState(() {
        // Tickets waiting for support have their own tab and pop-up.
        _actions = SupportAlerts.withoutTickets(
          items.whereType<Map<String, dynamic>>().toList(growable: false),
        );
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _actions = [];
        _loading = false;
      });
    }
  }

  IconData iconFor(String? severity) {
    switch (severity) {
      case 'HIGH':
        return Icons.priority_high_rounded;
      case 'MEDIUM':
        return Icons.info_outline_rounded;
      default:
        return Icons.check_circle_outline_rounded;
    }
  }

  void _open(String? route) {
    if (route == null || route.isEmpty) return;
    Navigator.of(context).pushNamed(route).then((_) => _loadActions());
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (_actions.isEmpty) return const SizedBox.shrink();

    if (_dismissed) return const SizedBox.shrink();
    // A light notice, not a card: tinted, with a green edge and a close
    // button, so it reads as something to finish rather than part of the page.
    return Container(
      key: const Key('action_required_banner'),
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: BrandColors.primaryTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BrandColors.primarySurface),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: BrandColors.primary),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: BrandColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _actions.length == 1
                                ? tx('1 step left to finish your account')
                                : tx('{} steps left to finish your account')
                                    .replaceFirst('{}', '${_actions.length}'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: BrandColors.primary,
                            ),
                          ),
                        ),
                        IconButton(
                          key: const Key('action_required_dismiss'),
                          tooltip: tx('Hide for now'),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: BrandColors.muted,
                          ),
                          onPressed: () => setState(() => _dismissed = true),
                        ),
                      ],
                    ),
                    for (final action in _actions)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _open(action['route']?.toString()),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tx(action['title']?.toString() ??
                                          'Action required'),
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: BrandColors.ink,
                                      ),
                                    ),
                                    Text(
                                      tx(action['message']?.toString() ?? ''),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        height: 1.3,
                                        color: BrandColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                tx('Do it'),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: BrandColors.header,
                                ),
                              ),
                              const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: BrandColors.header,
                              ),
                            ],
                          ),
                        ),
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

/// Shows the pending steps in a modal popup. Safe to call on every screen.
Future<void> showActionRequiredPopup(BuildContext context) async {
  // Use the same base URL the banner uses.
  const base = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );
  try {
    final response = await http
        .get(
          Uri.parse('$base/api/notifications/action-required'),
          headers: ApiSession.headers,
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200 || !context.mounted) return;
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final items = data['items'] as List<dynamic>? ?? [];
    if (items.isEmpty) return;
    if (!context.mounted) return;
    final selectedRoute = await showDialog<String?>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.error_outline_rounded, color: Color(0xFFB45309)),
        title: Text(tx('Action required')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final action in items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.priority_high_rounded,
                    color: const Color(0xFFB45309),
                  ),
                  title: Text(
                    tx(action['title']?.toString() ?? ''),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(tx(action['message']?.toString() ?? '')),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tx('Later')),
          ),
          FilledButton(
            onPressed: () {
              final route = items.first['route']?.toString();
              Navigator.of(dialogContext).pop(route);
            },
            child: Text(tx('Open now')),
          ),
        ],
      ),
    );
    if (selectedRoute != null && selectedRoute.isNotEmpty) {
      if (!context.mounted) return;
      Navigator.of(context).pushNamed(selectedRoute);
    }
  } catch (_) {
    if (context.mounted) {
      AppToast.show(
        context,
        tx('Could not load action required steps'),
        success: false,
      );
    }
  }
}
