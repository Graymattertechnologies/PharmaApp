import 'package:flutter/material.dart';

import 'core/theme/theme.dart';
import 'core/localization/language_controller.dart';
import 'core/ui/mobile_viewport.dart';
import 'modules/shell/screens/main_shell_screen.dart';
import 'modules/suppliers_purchase_orders/providers/supplier_po_provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SupplierPOProvider().initialize();
  runApp(const PharmacyApp());
}

class PharmacyApp extends StatefulWidget {
  const PharmacyApp({super.key});

  @override
  State<PharmacyApp> createState() => _PharmacyAppState();
}

class _PharmacyAppState extends State<PharmacyApp> {
  final LanguageController _langController = LanguageController();
  bool _isAuthenticated = true;

  @override
  void initState() {
    super.initState();
    _langController.addListener(_onLocaleChange);
  }

  @override
  void dispose() {
    _langController.removeListener(_onLocaleChange);
    super.dispose();
  }

  void _onLocaleChange() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PharmaPro • Sri Balaji Medical Store',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      builder: (context, child) => MobileViewport(child: child!),
      locale: _langController.locale,
      home: _isAuthenticated
          ? MainShellScreen(
              onLogout: () => setState(() => _isAuthenticated = false),
            )
          : Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.local_pharmacy_rounded, size: 64, color: Color(0xFF0F766E)),
                    const SizedBox(height: 16),
                    const Text('PharmaPro Session Ended', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F766E), foregroundColor: Colors.white),
                      onPressed: () => setState(() => _isAuthenticated = true),
                      child: const Text('Log In Again'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
