import 'package:flutter/material.dart';

import '../core/theme/brand_colors.dart';
import '../l10n/catalog.dart';
import 'support_alerts.dart';

/// Super Admin Home: the way into support tickets, with how many shops are
/// waiting for a reply.
class SupportTicketsCard extends StatelessWidget {
  const SupportTicketsCard({super.key});

  Future<void> _open(BuildContext context) async {
    await Navigator.of(context).pushNamed('/admin-issues');
    await SupportAlerts.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ValueListenableBuilder<int>(
      valueListenable: SupportAlerts.needsReply,
      builder: (context, count, _) {
        final waiting = count > 0;
        final subtitle = count < 0
            ? tx('Questions and problems sent by shops')
            : waiting
            ? (count == 1
                  ? tx('1 ticket needs your reply')
                  : tx('{} tickets need your reply')
                      .replaceFirst('{}', '$count'))
            : tx('All caught up');
        return Material(
          key: const Key('home_support_tickets'),
          // White card in the app's look, like the other Home cards.
          color: BrandColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: BrandColors.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _open(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
              child: Row(
                children: [
                  // The count sits on the circle's edge; the icon in its centre.
                  Badge.count(
                    isLabelVisible: waiting,
                    count: waiting ? count : 0,
                    backgroundColor: BrandColors.danger,
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: BrandColors.primaryTint,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.support_agent_rounded,
                        color: BrandColors.header,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx('Support tickets'),
                          style: text.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: BrandColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: text.bodySmall?.copyWith(
                            color: waiting
                                ? BrandColors.primary
                                : BrandColors.muted,
                            fontWeight: waiting ? FontWeight.w600 : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (waiting)
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: BrandColors.header,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => _open(context),
                      child: Text(tx('Reply')),
                    )
                  else
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: BrandColors.muted,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
