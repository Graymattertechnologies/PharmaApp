import 'package:flutter/material.dart';

import '../theme/brand_colors.dart';
import '../theme/text_styles.dart';
import 'language_toggle.dart';
import '../../l10n/catalog.dart';

/// AppTopBar: left-aligned title, subtitle, actions and language toggle (PART 4.7).
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String? subtitle;
  final bool showLanguageToggle;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;

  const AppTopBar({
    super.key,
    required this.title,
    this.subtitle,
    this.showLanguageToggle = true,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
  });

  @override
  Size get preferredSize => const Size.fromHeight(BrandColors.headerHeight);

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.canPop(context);
    final Widget? effectiveLeading =
        leading ??
        (automaticallyImplyLeading && canPop
            ? IconButton(
                icon: const Icon(
                  Icons.arrow_back,
                  color: BrandColors.onHeader,
                  size: 22,
                ),
                tooltip: tx('Back'),
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null);

    return Container(
      // Same header as Home: dark green with white text.
      color: BrandColors.header,
      child: SafeArea(
        bottom: false,
        // Fixed height, the same as the Home header and every app bar.
        child: Container(
          height: BrandColors.headerHeight,
          padding: const EdgeInsets.symmetric(horizontal: 14.0),
          child: Row(
            children: [
              if (effectiveLeading != null) ...[
                _onHeader(effectiveLeading),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx(title),
                      style: AppTypography.title.copyWith(
                        fontSize: 18,
                        color: BrandColors.onHeader,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        tx(subtitle!),
                        style: AppTypography.caption.copyWith(
                          color: Colors.white70,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (showLanguageToggle) ...[
                const LanguageToggle(),
                const SizedBox(width: 6),
              ],
              if (actions != null)
                _onHeader(
                  Row(mainAxisSize: MainAxisSize.min, children: actions!),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Screens often pass their own back button or action icons without a
  /// colour; on the dark-green header those came out dark and looked hidden.
  /// Make every icon and icon button here white.
  static Widget _onHeader(Widget child) => IconButtonTheme(
    data: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: BrandColors.onHeader),
    ),
    child: IconTheme.merge(
      data: const IconThemeData(color: BrandColors.onHeader),
      child: child,
    ),
  );
}
