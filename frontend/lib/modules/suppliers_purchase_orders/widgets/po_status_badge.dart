import 'package:flutter/material.dart';
import '../../../l10n/catalog.dart';

import '../../../core/theme/colors.dart';
import '../../../core/theme/text_styles.dart';
import '../models/purchase_order.dart';

class POStatusBadge extends StatelessWidget {
  final POStatus status;

  const POStatusBadge({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    String label = status.label;

    switch (status) {
      case POStatus.draft:
        bg = AppColors.inkSoft.withValues(alpha: 0.15);
        fg = AppColors.ink;
        break;
      case POStatus.sent:
        bg = AppColors.chai.withValues(alpha: 0.25);
        fg = AppColors.carob;
        break;
      case POStatus.partiallyReceived:
        bg = Colors.blue.withValues(alpha: 0.15);
        fg = Colors.blue.shade800;
        break;
      case POStatus.received:
        bg = AppColors.matcha.withValues(alpha: 0.25);
        fg = AppColors.matchaDeep;
        break;
      case POStatus.cancelled:
        bg = AppColors.crimson.withValues(alpha: 0.15);
        fg = AppColors.crimson;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: fg.withValues(alpha: 0.3), width: 1),
      ),
      child: Text(
        tx(label),
        style: AppTypography.caption.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

