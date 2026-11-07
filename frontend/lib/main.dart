import 'package:flutter/material.dart';

import 'api/api_client.dart';
import 'app_config.dart';
import 'app_scope.dart';
import 'l10n/app_strings.dart';
import 'screens/home_shell.dart';

void main() {
  runApp(const PharmacyApp());
}

class PharmacyApp extends StatefulWidget {
  const PharmacyApp({super.key, this.apiClient, this.initialLanguage = 'te'});

  final ApiClient? apiClient;
  final String initialLanguage;

  @override
  State<PharmacyApp> createState() => _PharmacyAppState();
}

class _PharmacyAppState extends State<PharmacyApp> {
  late ApiClient _api;
  late String _language;

  @override
  void initState() {
    super.initState();
    _language = widget.initialLanguage;
    _api =
        widget.apiClient ??
        ApiClient(
          baseUrl: AppConfig.baseUrl,
          headers: {
            'X-User-Id': AppConfig.userId,
            'X-Store-Id': AppConfig.storeId,
            'X-Store-Role': AppConfig.storeRole,
            'X-Store-Name': AppConfig.storeName,
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      api: _api,
      strings: AppStrings(_language),
      onLanguageChanged: (language) => setState(() => _language = language),
      child: MaterialApp(
        title: 'Pharmacy Store',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF0F766E),
            primary: const Color(0xFF0F766E),
            surface: const Color(0xFFF8FAFC),
          ),
          scaffoldBackgroundColor: const Color(0xFFF1F5F9),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF0F766E),
            foregroundColor: Colors.white,
            elevation: 0,
            centerTitle: true,
          ),
        ),
        builder: (context, child) =>
            MobileViewWrapper(child: child ?? const SizedBox.shrink()),
        home: const HomeShell(),
      ),
    );
  }
}

const double kMobileFrameWidth = 360;
const Color kMobileFrameBackdrop = Color(0xFFE2E8F0);

class MobileViewWrapper extends StatelessWidget {
  final Widget child;

  const MobileViewWrapper({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 500) {
          return Scaffold(
            backgroundColor: kMobileFrameBackdrop,
            body: Center(
              child: Container(
                width: kMobileFrameWidth,
                height: constraints.maxHeight > 620
                    ? 680
                    : constraints.maxHeight * 0.96,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                  border: Border.all(
                    color: const Color(0xFFCBD5E1),
                    width: 1.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
            ),
          );
        }
        return child;
      },
    );
  }
}
