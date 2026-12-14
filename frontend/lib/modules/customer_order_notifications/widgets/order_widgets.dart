import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';
import 'package:pharmacy_app/app_scope.dart';

import '../theme.dart';

/// Shared widgets for this module, styled like Module 12's
/// `features/sync/widgets/common.dart` (StateMessage / StatusBanner).

enum BannerTone { info, warning, error, success, neutral }

(Color, Color) _tone(BuildContext context, BannerTone tone) {
  final c = context.orderStatus;
  return switch (tone) {
    BannerTone.info => (c.infoBg, c.infoFg),
    BannerTone.warning => (c.warningBg, c.warningFg),
    BannerTone.error => (c.errorBg, c.errorFg),
    BannerTone.success => (c.successBg, c.successFg),
    BannerTone.neutral => (c.neutralBg, c.neutralFg),
  };
}

/// Empty / error message with an optional action.
class StateMessage extends StatelessWidget {
  const StateMessage({super.key, required this.icon, required this.title, this.body = '', this.actionLabel, this.onAction});

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: scheme.onSurfaceVariant),
          const SizedBox(height: 16),
          Text(tx(title), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600), textAlign: TextAlign.center),
          if (body.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(tx(body), style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
          ],
          if (actionLabel != null) ...[
            const SizedBox(height: 24),
            OutlinedButton(onPressed: onAction, child: Text(tx(actionLabel!))),
          ],
        ],
      ),
    );
  }
}

/// Full-width coloured banner, like the "Online · Synced just now" strip.
class StatusBanner extends StatelessWidget {
  const StatusBanner({super.key, required this.text, this.tone = BannerTone.warning, this.icon});

  final String text;
  final BannerTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _tone(context, tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[Icon(icon, size: 18, color: fg), const SizedBox(width: 8)],
          Expanded(child: Text(tx(text), style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: fg))),
        ],
      ),
    );
  }
}

/// Small coloured pill for an order or medicine status. Status is always shown
/// as text too, never colour alone.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.tone});

  final String label;
  final BannerTone tone;

  static BannerTone forOrder(String status) => switch (status) {
    'ordered' => BannerTone.neutral,
    'eta_shared' => BannerTone.info,
    'ready' => BannerTone.success,
    'collected' => BannerTone.success,
    'cancelled' => BannerTone.error,
    _ => BannerTone.neutral,
  };

  static BannerTone forItem(String status) => switch (status) {
    'arrived' => BannerTone.info,
    'verified' => BannerTone.success,
    'delayed' => BannerTone.warning,
    'collected' => BannerTone.neutral,
    'cancelled' => BannerTone.error,
    _ => BannerTone.neutral,
  };

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _tone(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        tx(label),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Section title used above cards.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Text(tx(text), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
  );
}

/// Grey placeholder card shown while loading (like the Home screen skeletons).
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key, this.height = 96});

  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
    ),
  );
}
