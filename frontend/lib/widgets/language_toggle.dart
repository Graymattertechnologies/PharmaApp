import 'package:flutter/material.dart';

import '../l10n/catalog.dart';
import '../l10n/strings.dart';

/// Language button for headers: picks any app language from Settings.
/// The choice applies to the whole app, the same as Settings › App language.
class LanguageToggleButton extends StatelessWidget {
  const LanguageToggleButton({super.key});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: tx('Language'),
      icon: const Icon(Icons.translate_rounded),
      initialValue: AppLanguage.current,
      onSelected: AppLanguage.set,
      itemBuilder: (_) => [
        for (final (code, _, _) in kSupportedLanguages)
          CheckedPopupMenuItem<String>(
            value: code,
            checked: code == AppLanguage.current,
            child: Text(tx(languageDisplayName(code))),
          ),
      ],
    );
  }
}
