import 'package:flutter/material.dart';

import '../app_scope.dart';

class LanguageToggleButton extends StatelessWidget {
  const LanguageToggleButton({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final next = scope.strings.isTelugu ? 'en' : 'te';
    return IconButton(
      tooltip: scope.strings.isTelugu ? 'English' : 'తెలుగు',
      onPressed: () => scope.onLanguageChanged(next),
      icon: const Icon(Icons.translate_rounded),
    );
  }
}
