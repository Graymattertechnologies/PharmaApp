import 'package:flutter/material.dart';

/// The one app palette, taken from the Home dashboard: a dark green header,
/// teal accents, a light slate background, white cards and slate text.
///
/// Every older module palette (AppColors, the module AppTheme, CareStockColors
/// and the M12/M13 themes) points here, so the whole app changes together.
abstract final class BrandColors {
  // Brand
  static const Color header = Color(0xFF0B4F3A); // top bars, main buttons
  static const Color headerPressed = Color(0xFF083D2D);
  static const Color primary = Color(0xFF0F766E); // accents, links, chips
  static const Color primaryLight = Color(0xFF14B8A6);
  static const Color primarySurface = Color(0xFFCCFBF1);
  static const Color primaryTint = Color(0xFFF0FDFA);
  static const Color onHeader = Colors.white;

  // Surfaces and text
  static const Color canvas = Color(0xFFF1F5F9); // page background
  static const Color surface = Colors.white; // cards
  static const Color surfaceMuted = Color(0xFFF8FAFC);
  static const Color outline = Color(0xFFE2E8F0);
  static const Color outlineStrong = Color(0xFFCBD5E1);
  static const Color ink = Color(0xFF0F172A); // main text
  static const Color heading = Color(0xFF1E293B);
  static const Color body = Color(0xFF334155);
  static const Color muted = Color(0xFF64748B); // secondary text

  // Status (same as the Home stat cards)
  static const Color success = Color(0xFF059669);
  static const Color successBg = Color(0xFFD1FAE5);
  static const Color successFg = Color(0xFF065F46);
  static const Color warning = Color(0xFFD97706);
  static const Color warningBg = Color(0xFFFEF3C7);
  static const Color warningFg = Color(0xFF92400E);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerBg = Color(0xFFFEE2E2);
  static const Color dangerFg = Color(0xFFB91C1C);
  static const Color info = Color(0xFF0E7490);
  static const Color infoBg = Color(0xFFCFFAFE);
  static const Color neutralBg = Color(0xFFF1F5F9);
  static const Color neutralFg = Color(0xFF475569);

  /// Height of every top bar in the app (Home header, module app bars and
  /// the purchasing/sales top bar), so the bar never changes size.
  static const double headerHeight = 64;

  /// App bar used by every module screen: the same as the Home header.
  static const AppBarTheme appBar = AppBarTheme(
    toolbarHeight: headerHeight,
    backgroundColor: header,
    foregroundColor: onHeader,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    iconTheme: IconThemeData(color: onHeader),
    actionsIconTheme: IconThemeData(color: onHeader),
    titleTextStyle: TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w700,
      color: onHeader,
    ),
  );
}
