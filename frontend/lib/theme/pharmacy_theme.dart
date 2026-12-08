import 'package:flutter/material.dart';

import '../core/theme/brand_colors.dart';

class CareStockColors {
  static const Color matcha = BrandColors.primary;
  static const Color background = BrandColors.canvas;
  static const Color surface = BrandColors.surface;
  static const Color white = BrandColors.surface;
  static const Color ink = BrandColors.ink;
  static const Color muted = BrandColors.muted;
  static const Color line = BrandColors.outline;
  static const Color chai = BrandColors.warning;
  static const Color danger = BrandColors.danger;
  static const Color green = matcha;
  static const Color carob = ink;
  static const Color almond = BrandColors.neutralBg;
  static const Color pistache = BrandColors.successBg;
  static const Color vanilla = BrandColors.warningBg;

  static const Color reviewBg = vanilla;
  static const Color reviewText = ink;
  static const Color confirmedBg = pistache;
  static const Color confirmedText = matcha;
  static const Color processingBg = pistache;
  static const Color processingText = ink;
  static const Color failedBg = BrandColors.dangerBg;
  static const Color failedText = danger;
  static const Color uploadedBg = almond;
  static const Color uploadedText = muted;
}

class CareStockTheme {
  static ThemeData get light {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: CareStockColors.matcha,
      brightness: Brightness.light,
    ).copyWith(
      primary: CareStockColors.matcha,
      onPrimary: Colors.white,
      secondary: CareStockColors.chai,
      onSecondary: CareStockColors.ink,
      surface: CareStockColors.surface,
      onSurface: CareStockColors.ink,
      error: CareStockColors.danger,
      onError: CareStockColors.white,
      outline: CareStockColors.line,
      surfaceTint: Colors.transparent,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: CareStockColors.background,
      dividerColor: CareStockColors.line,
      appBarTheme: BrandColors.appBar.copyWith(centerTitle: true),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: BrandColors.header,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: CareStockColors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: CareStockColors.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: CareStockColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: CareStockColors.matcha),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: CareStockColors.danger),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: CareStockColors.ink,
        contentTextStyle: TextStyle(color: CareStockColors.white),
      ),
    );
  }
}
