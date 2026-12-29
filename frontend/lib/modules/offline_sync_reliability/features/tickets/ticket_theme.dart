import 'package:flutter/material.dart';

import '../../../../core/theme/brand_colors.dart';
import '../../data/remote/tickets_api.dart';

/// The support ticket screens in the app's own look: slate page, white cards,
/// dark green buttons (as on Home and Refills).
class TicketTheme extends StatelessWidget {
  const TicketTheme({super.key, required this.child});

  final Widget child;

  static const radius = BorderRadius.all(Radius.circular(14));

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    if (base.brightness == Brightness.dark) return child;
    const fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
      borderSide: BorderSide(color: BrandColors.outlineStrong),
    );
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return Theme(
      data: base.copyWith(
        scaffoldBackgroundColor: BrandColors.canvas,
        colorScheme: base.colorScheme.copyWith(
          primary: BrandColors.header,
          onPrimary: BrandColors.onHeader,
          primaryContainer: BrandColors.primarySurface,
          onPrimaryContainer: BrandColors.header,
          surface: BrandColors.surface,
          onSurface: BrandColors.ink,
          onSurfaceVariant: BrandColors.muted,
          outlineVariant: BrandColors.outline,
          surfaceContainerHigh: BrandColors.surface,
        ),
        appBarTheme: BrandColors.appBar.copyWith(centerTitle: false),
        cardTheme: const CardThemeData(
          color: BrandColors.surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: BrandColors.outline),
          ),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: BrandColors.surface,
          border: fieldBorder,
          enabledBorder: fieldBorder,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
            borderSide: BorderSide(color: BrandColors.primary, width: 1.6),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: BrandColors.header,
            foregroundColor: BrandColors.onHeader,
            minimumSize: const Size(64, 46),
            textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
            shape: buttonShape,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: BrandColors.header,
            side: const BorderSide(color: BrandColors.header),
            minimumSize: const Size(64, 46),
            textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
            shape: buttonShape,
          ),
        ),
        chipTheme: base.chipTheme.copyWith(
          backgroundColor: BrandColors.surface,
          selectedColor: BrandColors.primarySurface,
          side: const BorderSide(color: BrandColors.outline),
          shape: const StadiumBorder(),
        ),
      ),
      child: child,
    );
  }
}

/// Background and text colour for a status pill.
(Color, Color) ticketStatusColors(TicketStatus s) => switch (s) {
  TicketStatus.open => (BrandColors.infoBg, BrandColors.info),
  TicketStatus.inProgress => (BrandColors.primarySurface, BrandColors.header),
  TicketStatus.waitingForUser => (BrandColors.warningBg, BrandColors.warningFg),
  TicketStatus.resolved => (BrandColors.successBg, BrandColors.successFg),
  TicketStatus.closed => (BrandColors.neutralBg, BrandColors.neutralFg),
};

/// A small rounded label, like the status chips on Home.
class TicketPill extends StatelessWidget {
  const TicketPill({super.key, required this.text, required this.bg, required this.fg, this.icon});

  final String text;
  final Color bg;
  final Color fg;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
        Text(
          text,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg),
        ),
      ],
    ),
  );
}
