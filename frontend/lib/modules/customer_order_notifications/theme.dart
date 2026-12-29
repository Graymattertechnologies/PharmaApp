import 'package:flutter/material.dart';

import '../../core/theme/brand_colors.dart';
import '../../core/theme/brand_theme.dart';

/// Theme for the customer order notification screens.
///
/// Copied from `lib/modules/offline_sync_reliability/app/theme.dart` (Module 12)
/// so these screens look the same as the Home / Language / Sync Status screens:
/// teal seed `0xFF0F766E`, Material 3, light + dark following the device,
/// outlined cards with 10px corners and 48px buttons. It is a copy (not an
/// import) so this module does not depend on Module 12's internals.
@immutable
class OrderStatusColors extends ThemeExtension<OrderStatusColors> {
  const OrderStatusColors({
    required this.successBg,
    required this.successFg,
    required this.neutralBg,
    required this.neutralFg,
    required this.infoBg,
    required this.infoFg,
    required this.warningBg,
    required this.warningFg,
    required this.errorBg,
    required this.errorFg,
  });

  final Color successBg, successFg, neutralBg, neutralFg, infoBg, infoFg, warningBg, warningFg, errorBg, errorFg;

  static const light = OrderStatusColors(
    successBg: Color(0xFFDDF3E2),
    successFg: Color(0xFF14532D),
    neutralBg: Color(0xFFE7E5E4),
    neutralFg: Color(0xFF292524),
    infoBg: Color(0xFFDBEAFE),
    infoFg: Color(0xFF1E3A8A),
    warningBg: Color(0xFFFDF0D2),
    warningFg: Color(0xFF713F12),
    errorBg: Color(0xFFFDE2E1),
    errorFg: Color(0xFF7F1D1D),
  );

  static const dark = OrderStatusColors(
    successBg: Color(0xFF173A24),
    successFg: Color(0xFFBBF7D0),
    neutralBg: Color(0xFF3A3633),
    neutralFg: Color(0xFFE7E5E4),
    infoBg: Color(0xFF1E2F55),
    infoFg: Color(0xFFBFDBFE),
    warningBg: Color(0xFF4A3510),
    warningFg: Color(0xFFFDE68A),
    errorBg: Color(0xFF4C1D1D),
    errorFg: Color(0xFFFECACA),
  );

  @override
  OrderStatusColors copyWith() => this;

  @override
  OrderStatusColors lerp(OrderStatusColors? other, double t) => t < 0.5 ? this : (other ?? this);
}

extension OrderStatusColorsX on BuildContext {
  OrderStatusColors get orderStatus =>
      Theme.of(this).extension<OrderStatusColors>() ??
      (Theme.of(this).brightness == Brightness.dark ? OrderStatusColors.dark : OrderStatusColors.light);
}

ThemeData buildCustomerOrderTheme(Brightness brightness) {
  // Light mode is the app's own look, keeping this module's status colours
  // and its taller buttons.
  if (brightness == Brightness.light) {
    final brand = buildBrandTheme();
    const tall = WidgetStatePropertyAll(Size(64, 48));
    return brand.copyWith(
      extensions: [OrderStatusColors.light],
      cardTheme: brand.cardTheme.copyWith(margin: EdgeInsets.zero),
      filledButtonTheme: FilledButtonThemeData(
        style: brand.filledButtonTheme.style?.copyWith(minimumSize: tall),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: brand.outlinedButtonTheme.style?.copyWith(minimumSize: tall),
      ),
    );
  }
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E), brightness: brightness);
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: brightness);
  const radius = BorderRadius.all(Radius.circular(10));
  return base.copyWith(
    extensions: [brightness == Brightness.light ? OrderStatusColors.light : OrderStatusColors.dark],
    scaffoldBackgroundColor: brightness == Brightness.light ? BrandColors.canvas : null,
    // Light mode uses the app header (dark green, white text) like Home.
    appBarTheme: brightness == Brightness.light
        ? BrandColors.appBar.copyWith(centerTitle: true)
        : AppBarTheme(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: scheme.outlineVariant)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48), shape: const RoundedRectangleBorder(borderRadius: radius)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48), shape: const RoundedRectangleBorder(borderRadius: radius)),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: radius),
    ),
  );
}

/// Wraps a screen in the module theme. Every screen of this module uses it at
/// its root, because routes pushed on the app's Navigator would otherwise get
/// the host app's (light) theme instead of this one.
class OrderThemed extends StatelessWidget {
  const OrderThemed({super.key, required this.child, this.brightness});

  final Widget child;

  /// Forces a brightness (used by tests); defaults to the app's theme, which is light.
  final Brightness? brightness;

  @override
  Widget build(BuildContext context) {
    final b = brightness ?? Theme.of(context).brightness;
    return Theme(data: buildCustomerOrderTheme(b), child: child);
  }
}
