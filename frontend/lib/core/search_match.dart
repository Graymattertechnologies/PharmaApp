/// Word-by-word search used by every search box that filters on the phone.
///
/// A record matches when each word of the search appears in one of its
/// fields, so "meftal forte" finds "Meftal-Forte", "dolo 650" finds
/// "Dolo-650 Tablet" and "ravi 98765" finds Ravi Kumar, 98765 43210.
/// Spaces, hyphens, dots and word order do not matter. The server's search
/// boxes follow the same rule (backend/app/core/search.py).
library;

final RegExp _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// The letter-and-digit words of [query], lower-cased.
List<String> searchWords(String? query) => _word
    .allMatches((query ?? '').toLowerCase())
    .map((m) => m.group(0)!)
    .toList();

/// True when every word of [query] appears in one of [fields].
bool matchesSearch(String? query, Iterable<Object?> fields) {
  final words = searchWords(query);
  if (words.isEmpty) return true;
  final haystack = fields
      .where((f) => f != null)
      .map((f) => f.toString().toLowerCase())
      .join(' ');
  return words.every(haystack.contains);
}

/// How well [name] matches [query]; lower is better, for putting the best
/// matches first:
/// 0 – the name starts with what was typed ("di" → Dispovan Syringe),
/// 1 – every typed word starts a word of the name ("syr" → Dispovan Syringe),
/// 2 – every typed word is somewhere in the name,
/// 3 – it matched only another field (salt, company, category…).
int searchRank(String? query, String? name) {
  final words = searchWords(query);
  if (words.isEmpty) return 0;
  final nameWords = searchWords(name);
  if (words.join().isNotEmpty && nameWords.join().startsWith(words.join())) {
    return 0;
  }
  if (words.every((w) => nameWords.any((n) => n.startsWith(w)))) return 1;
  if (matchesSearch(query, [name])) return 2;
  return 3;
}

/// [items] with the best name matches for [query] first; items that match
/// equally well keep their order.
List<T> rankBySearch<T>(
  String? query,
  List<T> items,
  String? Function(T item) nameOf,
) {
  if (searchWords(query).isEmpty) return items;
  final ranked = [
    for (var i = 0; i < items.length; i++)
      (rank: searchRank(query, nameOf(items[i])), index: i, item: items[i]),
  ]..sort((a, b) =>
      a.rank != b.rank ? a.rank.compareTo(b.rank) : a.index.compareTo(b.index));
  return [for (final r in ranked) r.item];
}
