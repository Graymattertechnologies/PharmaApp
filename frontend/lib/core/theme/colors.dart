import 'package:flutter/material.dart';

import 'brand_colors.dart';

/// Older token names, now pointing at the shared app palette (BrandColors).
/// Design tokens strictly conforming to PART 4 of the Master Rulebook.
/// High contrast ratios verified against WCAG AA/AAA (> 4.5:1).
abstract class AppColors {
  // BRAND CORE
  static const Color matcha = BrandColors.primary;
  static const Color almond = BrandColors.outline;
  static const Color pistache = BrandColors.primaryLight;
  static const Color chai = BrandColors.warning;
  static const Color carob = BrandColors.warningFg;
  static const Color vanilla = BrandColors.surfaceMuted;

  // DERIVED TOKENS
  static const Color canvas = BrandColors.canvas;
  static const Color surface = BrandColors.surface;
  static const Color outline = BrandColors.outline;
  static const Color outlineStrong = BrandColors.outlineStrong;
  static const Color ink = BrandColors.ink;
  static const Color inkSoft = BrandColors.muted;
  static const Color matchaDeep = BrandColors.header;
  static const Color matchaPressed = BrandColors.headerPressed;
  static const Color onMatcha = BrandColors.onHeader;

  // STATUS TOKENS (Muted, non-neon, WCAG verified)
  static const Color crimson = BrandColors.danger;
  static const Color successBg = BrandColors.successBg;
  static const Color successFg = BrandColors.successFg;

  static const Color warningBg = BrandColors.warningBg;
  static const Color warningFg = BrandColors.warningFg;

  static const Color dangerBg = BrandColors.dangerBg;
  static const Color dangerFg = BrandColors.dangerFg;

  static const Color neutralBg = BrandColors.neutralBg;
  static const Color neutralFg = BrandColors.neutralFg;
}
