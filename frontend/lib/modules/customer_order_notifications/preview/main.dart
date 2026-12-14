// Module preview: opens ONLY the Customer Order Notification module, against the
// backend preview (python -m app.modules.customer_order_notifications.preview.server).
//
//   flutter run -d chrome -t lib/modules/customer_order_notifications/preview/main.dart
//
// It is wired like lib/main.dart: an AppScope with the app's ApiClient (same X-* headers
// from AppConfig) around a MaterialApp, with the module on its '/customer-orders' route.
// The API defaults to the preview backend on port 8010; override with
// --dart-define=API_BASE_URL=... (and STORE_ROLE=staff to try the read-only role).
import 'package:flutter/material.dart';
import 'package:pharmacy_app/api/api_client.dart';
import 'package:pharmacy_app/app_config.dart';
import 'package:pharmacy_app/app_scope.dart';
import 'package:pharmacy_app/l10n/app_strings.dart';

import '../module.dart';
import '../../../l10n/catalog.dart';

const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8010/api/v1',
);

void main() => runApp(const CustomerOrdersPreviewApp());

class CustomerOrdersPreviewApp extends StatefulWidget {
  const CustomerOrdersPreviewApp({super.key});

  @override
  State<CustomerOrdersPreviewApp> createState() => _CustomerOrdersPreviewAppState();
}

class _CustomerOrdersPreviewAppState extends State<CustomerOrdersPreviewApp> {
  String _language = 'en';

  final ApiClient _api = ApiClient(
    baseUrl: _apiBaseUrl,
    headers: {
      'X-User-Id': AppConfig.userId,
      'X-Store-Id': AppConfig.storeId,
      'X-Store-Role': AppConfig.storeRole,
      'X-Store-Name': AppConfig.storeName,
    },
  );

  @override
  Widget build(BuildContext context) => AppScope(
    api: _api,
    strings: AppStrings(_language),
    onLanguageChanged: (value) => setState(() => _language = value),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      title: tx('Customer orders'),
      initialRoute: '/customer-orders',
      routes: {
        '/customer-orders': (_) => _LanguageSwitch(
          language: _language,
          onToggle: () => setState(() => _language = _language == 'te' ? 'en' : 'te'),
          child: const CustomerOrderNotificationsScreen(),
        ),
      },
    ),
  );
}

/// Telugu / English switch for the preview (in the app, the language comes from the
/// app's own language setting through AppScope).
class _LanguageSwitch extends StatelessWidget {
  const _LanguageSwitch({required this.language, required this.onToggle, required this.child});

  final String language;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      child,
      Positioned(
        right: 12,
        bottom: 88,
        child: FloatingActionButton.small(
          heroTag: 'customer-orders-preview-language',
          tooltip: language == 'te' ? 'English' : 'తెలుగు',
          onPressed: onToggle,
          child: const Icon(Icons.translate_rounded),
        ),
      ),
    ],
  );
}
