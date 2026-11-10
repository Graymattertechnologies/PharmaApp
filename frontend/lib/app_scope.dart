import 'package:flutter/widgets.dart';

import 'api/api_client.dart';
import 'l10n/app_strings.dart';

class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.api,
    required this.strings,
    required this.onLanguageChanged,
    required super.child,
  });

  final ApiClient api;
  final AppStrings strings;
  final ValueChanged<String> onLanguageChanged;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found in widget tree');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      oldWidget.strings.language != strings.language || oldWidget.api != api;
}
