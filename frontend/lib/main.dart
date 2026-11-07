import 'package:flutter/material.dart';

import 'core/theme/app_theme.dart';
import 'core/widgets/mobile_view_wrapper.dart';
import 'modules/catalogue_search_units/module.dart';

void main() {
  runApp(const PharmacyApp());
}

class PharmacyApp extends StatelessWidget {
  final Widget? home;

  const PharmacyApp({super.key, this.home});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pharmacy Store',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      builder: (context, child) =>
          MobileViewWrapper(child: child ?? const SizedBox.shrink()),
      home: home ?? const CatalogueModuleScreen(),
    );
  }
}
