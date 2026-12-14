import 'package:flutter/material.dart';

import '../core/theme/brand_colors.dart';
import '../l10n/catalog.dart';

class AppBackHeader extends StatelessWidget implements PreferredSizeWidget {
  const AppBackHeader({
    super.key,
    required this.title,
    this.actions,
    this.backgroundColor,
    this.foregroundColor,
    this.toolbarHeight = BrandColors.headerHeight,
  });

  final Widget title;
  final List<Widget>? actions;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double toolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    toolbarHeight: toolbarHeight,
    backgroundColor: backgroundColor,
    foregroundColor: foregroundColor,
    leading: Semantics(
      label: tx('Back'),
      button: true,
      child: IconButton(
        tooltip: tx('Back'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: () => Navigator.of(context).maybePop(),
        icon: Icon(Icons.arrow_back, semanticLabel: tx('Back')),
      ),
    ),
    title: title,
    actions: actions,
  );
}
