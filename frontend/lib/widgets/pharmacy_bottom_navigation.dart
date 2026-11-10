import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';

class PharmacyBottomNavigation extends StatelessWidget {
  const PharmacyBottomNavigation({
    super.key,
    required this.strings,
    required this.selectedIndex,
    required this.onSelected,
  });

  final AppStrings strings;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final labels = [
      strings.navToday,
      strings.navStock,
      strings.navCustomers,
      strings.navUdhaar,
    ];
    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onSelected(i),
                child: Center(
                  child: Text(
                    labels[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: i == selectedIndex
                          ? FontWeight.w600
                          : FontWeight.normal,
                      color: i == selectedIndex
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
