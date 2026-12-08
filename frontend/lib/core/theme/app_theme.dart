import 'package:flutter/material.dart';

import 'brand_colors.dart';

class AppTheme {
  // Primary Palette - Figma Sage Green (#849A76)
  static const Color primaryTeal = BrandColors.primary;
  static const Color primaryTealLight = BrandColors.primaryLight;
  static const Color primaryTealDark = BrandColors.header;
  static const Color tealSurface = BrandColors.primarySurface;
  static const Color tealTint = BrandColors.primaryTint;

  // Accent & Semantic Badges - Exact User Tokens
  // In Stock / Inward: Sage Green (#849A76)
  static const Color emeraldGreen = BrandColors.success;
  static const Color emeraldLight = BrandColors.successBg;
  // Expiring Soon: Warm Amber (#D9A441)
  static const Color amberWarning = BrandColors.warning;
  static const Color amberLight = BrandColors.warningBg;
  // Expired / Insufficient: Muted Terracotta Red (#C85C54)
  static const Color roseDanger = BrandColors.danger;
  static const Color roseLight = BrandColors.dangerBg;
  // Auxiliary Information
  static const Color blueInfo = BrandColors.info;
  static const Color blueLight = BrandColors.infoBg;

  // Neutral Colors - Dark Brown (#493A2B), Muted Taupe (#857667), Cream (#F5F1E9), Soft Cream (#F8F5EE)
  static const Color slateDark = BrandColors.ink; // Dark Brown primary text
  static const Color slateHeading = BrandColors.heading; // Dark Brown headings
  static const Color slateBody = BrandColors.body; // Warm body text
  static const Color slateMuted = BrandColors.muted; // Muted Taupe secondary text
  static const Color slateBorder = BrandColors.outline; // Subtle warm border
  static const Color backgroundLight = BrandColors.canvas; // Warm Off-White / Cream Canvas
  static const Color surfaceCard = BrandColors.surface; // Soft Cream Card Surface

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryTeal,
        primary: primaryTeal,
        secondary: primaryTealLight,
        surface: surfaceCard,
        error: roseDanger,
      ),
      scaffoldBackgroundColor: backgroundLight,
      fontFamily: 'Roboto',
      appBarTheme: BrandColors.appBar,
      cardTheme: CardThemeData(
        color: surfaceCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: slateBorder, width: 1),
        ),
        margin: EdgeInsets.zero,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryTeal,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceCard,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: slateBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: slateBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primaryTeal, width: 1.5),
        ),
        labelStyle: const TextStyle(color: slateMuted, fontSize: 13),
      ),
    );
  }
}
