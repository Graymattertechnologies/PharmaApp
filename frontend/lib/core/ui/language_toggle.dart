import 'package:flutter/material.dart';

import '../../l10n/catalog.dart';
import '../../l10n/strings.dart';
import '../theme/colors.dart';

/// Compact language picker for the top bar: shows the current language and
/// opens the full list from Settings. Applies to the whole app.
class LanguageToggle extends StatelessWidget {
  const LanguageToggle({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppLanguage.notifier,
      builder: (context, code, _) {
        final native = kSupportedLanguages
            .firstWhere((l) => l.$1 == code, orElse: () => kSupportedLanguages.first)
            .$3;
        return PopupMenuButton<String>(
          tooltip: tx('Language'),
          initialValue: code,
          onSelected: AppLanguage.set,
          itemBuilder: (_) => [
            for (final (c, _, _) in kSupportedLanguages)
              CheckedPopupMenuItem<String>(
                value: c,
                checked: c == code,
                child: Text(tx(languageDisplayName(c))),
              ),
          ],
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: AppColors.almond,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: AppColors.outline, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.translate_rounded, size: 16, color: AppColors.ink),
                const SizedBox(width: 6),
                Text(
                  tx(native),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.ink),
                ),
                const Icon(Icons.arrow_drop_down_rounded, size: 18, color: AppColors.ink),
              ],
            ),
          ),
        );
      },
    );
  }
}
