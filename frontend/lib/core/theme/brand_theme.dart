import 'package:flutter/material.dart';

import 'brand_colors.dart';

/// The app-wide look, so every page matches Home without styling itself:
/// slate page, white outlined cards, dark green header, buttons, switches and
/// chips, left-aligned titles and rounded fields. Pages that set their own
/// colours keep them.
ThemeData buildBrandTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: BrandColors.primary,
    primary: BrandColors.primary,
  ).copyWith(
    surface: BrandColors.surface,
    surfaceTint: Colors.transparent,
    onSurface: BrandColors.ink,
    onSurfaceVariant: BrandColors.muted,
    outline: BrandColors.outlineStrong,
    outlineVariant: BrandColors.outline,
    // Selected chips, segments and the bottom bar's indicator.
    secondaryContainer: BrandColors.primarySurface,
    onSecondaryContainer: BrandColors.header,
    // Material's tinted surfaces become the app's white and slate.
    surfaceContainerLowest: BrandColors.surface,
    surfaceContainerLow: BrandColors.surface,
    surfaceContainer: BrandColors.surfaceMuted,
    surfaceContainerHigh: BrandColors.neutralBg,
    surfaceContainerHighest: BrandColors.neutralBg,
  );
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  const fieldRadius = BorderRadius.all(Radius.circular(12));

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: BrandColors.canvas,
    // Same dark green and height as the Home header; titles on the left.
    appBarTheme: BrandColors.appBar.copyWith(centerTitle: false),
    cardTheme: const CardThemeData(
      color: BrandColors.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
        side: BorderSide(color: BrandColors.outline),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: BrandColors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: BrandColors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: BrandColors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: BrandColors.header,
        foregroundColor: BrandColors.onHeader,
        shape: rounded,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: BrandColors.header,
        foregroundColor: BrandColors.onHeader,
        elevation: 0,
        shape: rounded,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: BrandColors.header,
        side: const BorderSide(color: BrandColors.outlineStrong),
        shape: rounded,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: BrandColors.header),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: BrandColors.header,
      foregroundColor: BrandColors.onHeader,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? BrandColors.header
              : BrandColors.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? BrandColors.onHeader
              : BrandColors.body,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? BrandColors.onHeader
              : BrandColors.body,
        ),
        side: const WidgetStatePropertyAll(
          BorderSide(color: BrandColors.outlineStrong),
        ),
      ),
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: BrandColors.surface,
      selectedColor: BrandColors.header,
      checkmarkColor: BrandColors.onHeader,
      secondaryLabelStyle: TextStyle(color: BrandColors.onHeader),
      side: BorderSide(color: BrandColors.outline),
      shape: StadiumBorder(),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Colors.white : null,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? BrandColors.header : null,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? BrandColors.header : null,
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? BrandColors.header : null,
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: BrandColors.header,
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: BrandColors.header,
      unselectedLabelColor: BrandColors.muted,
      indicatorColor: BrandColors.header,
      dividerColor: BrandColors.outline,
    ),
    listTileTheme: const ListTileThemeData(iconColor: BrandColors.header),
    dividerTheme: const DividerThemeData(color: BrandColors.outline),
    // Rounded outlined fields. Only the base border is set, so fields that
    // ask for no border (search boxes in their own frame) keep none.
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: BrandColors.outlineStrong),
      ),
      floatingLabelStyle: TextStyle(color: BrandColors.header),
    ),
  );
}
