import 'catalog/hi.dart';
import 'catalog/kn.dart';
import 'catalog/ml.dart';
import 'catalog/ta.dart';
import 'catalog/te.dart';
import 'strings.dart';

/// Screen text by its English wording, for every language except English.
///
/// Every piece of on-screen text in the app goes through [tx] (or one of the
/// older helpers, which fall back to it), so a new language only needs a new
/// map here. A missing entry shows the English text, never a blank.
///
/// Text built with values in it (`'Payment failed: $error'`) is matched by a
/// template entry whose key marks each value with `{}`
/// (`'Payment failed: {}'`); the values are put back into the translation in
/// the same order.
const Map<String, Map<String, String>> kCatalog = {
  'hi': hiCatalog,
  'ta': taCatalog,
  'te': teCatalog,
  'ml': mlCatalog,
  'kn': knCatalog,
};

/// [english] in the app's current language (or [language] when given).
String tx(String english, [String? language]) {
  final code = language ?? AppLanguage.current;
  if (code == 'en') return english;
  final table = kCatalog[code];
  if (table == null) return english;
  return table[english] ?? _fromTemplate(english, code, table) ?? english;
}

class _Template {
  _Template(this.pattern, this.translated, {required this.short});
  final RegExp pattern;
  final String translated;

  /// Little fixed wording (like `'Shop {}'`): only matched when the values
  /// carry no words, so names and addresses that happen to start the same
  /// way are left alone.
  final bool short;
}

final RegExp _wordy = RegExp(r'[a-z]{2,}');

final Map<String, List<_Template>> _templates = {};
final Map<String, Map<String, String?>> _templateHits = {};

String? _fromTemplate(
  String english,
  String code,
  Map<String, String> table,
) {
  if (english.isEmpty) return null;
  final hits = _templateHits.putIfAbsent(code, () => {});
  if (hits.containsKey(english)) return hits[english];
  final templates = _templates.putIfAbsent(code, () {
    final list = <_Template>[];
    table.forEach((key, value) {
      if (!key.contains('{}')) return;
      final pattern = key.split('{}').map(RegExp.escape).join('(.*?)');
      final fixed = key.replaceAll('{}', '').replaceAll(RegExp(r'\s'), '');
      list.add(
        _Template(
          RegExp('^$pattern\$', dotAll: true),
          value,
          short: fixed.length < 8,
        ),
      );
    });
    // Longer templates first, so the most specific wording wins.
    list.sort((a, b) => b.pattern.pattern.length - a.pattern.pattern.length);
    return list;
  });
  String? result;
  for (final t in templates) {
    final m = t.pattern.firstMatch(english);
    if (m == null) continue;
    if (t.short) {
      var wordy = false;
      for (var g = 1; g <= m.groupCount; g++) {
        if (_wordy.hasMatch(m.group(g) ?? '')) wordy = true;
      }
      if (wordy) continue;
    }
    var i = 0;
    result = t.translated.replaceAllMapped(RegExp(r'\{\}'), (_) {
      i++;
      return i <= m.groupCount ? (m.group(i) ?? '') : '';
    });
    break;
  }
  if (hits.length > 2000) hits.clear();
  hits[english] = result;
  return result;
}
