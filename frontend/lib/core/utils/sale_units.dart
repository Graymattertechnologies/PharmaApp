import '../../l10n/catalog.dart';
import '../../l10n/strings.dart';

/// The unit a medicine is counted in: tablets, bottles, tubes, pieces ...
///
/// Only tablets and capsules come in strips. Everything else is sold and
/// counted one bottle, tube or piece at a time.
abstract class SaleUnits {
  static const Map<String, String> _names = {
    'tablet': 'Tablet',
    'capsule': 'Capsule',
    'strip': 'Strip',
    'bottle': 'Bottle',
    'tube': 'Tube',
    'vial': 'Vial',
    'ampoule': 'Ampoule',
    'sachet': 'Sachet',
    'piece': 'Piece',
    'box': 'Box',
    'pack': 'Pack',
  };

  /// Words in a medicine's name that say what it is. Tablets and capsules
  /// come first, so "Softgel Capsule" is not taken for a gel.
  static final List<(RegExp, String)> _nameWords = [
    (RegExp(r'\b(tab|tabs|tablet|tablets)\b'), 'tablet'),
    (RegExp(r'\b(cap|caps|capsule|capsules|softgel|softgels)\b'), 'capsule'),
    (RegExp(r'\b(syringe|syringes)\b'), 'piece'),
    (
      RegExp(r'\b(syp|syr|syrup|susp|suspension|expec|expectorant|linctus|drops|infusion|lotion)\b'),
      'bottle'
    ),
    (RegExp(r'\b(oin|oint|ointment|cream|gel)\b'), 'tube'),
    (RegExp(r'\b(inj|injection)\b'), 'vial'),
    (RegExp(r'\b(powder|sachet|sachets)\b'), 'sachet'),
  ];

  static String _clean(String? unit) {
    final u = (unit ?? '').trim().toLowerCase();
    if (_names.containsKey(u)) return u;
    final single = u.endsWith('s') ? u.substring(0, u.length - 1) : u;
    return _names.containsKey(single) ? single : u;
  }

  /// The unit [name] is counted in. "tablet" is also what a medicine gets when
  /// nobody chose a unit, so for those the name decides ("Panthor Syrup").
  static String resolve(String? saved, String name) {
    final unit = _clean(saved);
    if (unit.isNotEmpty && unit != 'tablet') return unit;
    final lower = name.toLowerCase();
    for (final (words, meaning) in _nameWords) {
      if (words.hasMatch(lower)) return meaning;
    }
    return 'tablet';
  }

  static bool comesInStrips(String unit) {
    final u = _clean(unit);
    return u == 'tablet' || u == 'capsule';
  }

  /// "Bottle", in the app's language.
  static String label(String unit) {
    final u = _clean(unit);
    return tx(_names[u] ?? u);
  }

  /// "1 bottle", "27 bottles", in the app's language.
  static String count(int quantity, String unit) => '$quantity ${name(quantity, unit)}';

  /// "bottle" or "bottles", in the app's language.
  static String name(int quantity, String unit) {
    final u = _clean(unit);
    final known = _names[u];
    if (known == null) return u;
    if (AppLanguage.current != 'en') return tx(known);
    if (quantity == 1) return u;
    return '$u${u == 'box' ? 'es' : 's'}';
  }
}
