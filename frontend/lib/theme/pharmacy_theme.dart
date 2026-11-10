import 'package:flutter/material.dart';

class CareStockColors {
  static const Color matcha = Color(0xFF849A76);
  static const Color background = Color(0xFFF5F1E9);
  static const Color surface = Color(0xFFF8F5EE);
  static const Color white = Color(0xFFFDFBF7);
  static const Color ink = Color(0xFF493A2B);
  static const Color muted = Color(0xFF857667);
  static const Color line = Color(0xFFE5DED2);
  static const Color chai = Color(0xFFD9A441);
  static const Color danger = Color(0xFFC85C54);
  static const Color green = matcha;
  static const Color carob = ink;
  static const Color almond = Color(0xFFECE6DB);
  static const Color pistache = Color(0xFFE7EDE2);
  static const Color vanilla = Color(0xFFF6EDDA);

  static const Color reviewBg = vanilla;
  static const Color reviewText = ink;
  static const Color confirmedBg = pistache;
  static const Color confirmedText = matcha;
  static const Color processingBg = pistache;
  static const Color processingText = ink;
  static const Color failedBg = Color(0xFFF6E5E2);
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
      onPrimary: CareStockColors.ink,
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
      appBarTheme: const AppBarTheme(
        backgroundColor: CareStockColors.matcha,
        foregroundColor: CareStockColors.ink,
        elevation: 0,
        centerTitle: true,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: CareStockColors.matcha,
          foregroundColor: CareStockColors.ink,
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
