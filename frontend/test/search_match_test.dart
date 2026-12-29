import 'package:flutter_test/flutter_test.dart';
import 'package:pharmacy_app/core/search_match.dart';

void main() {
  test('splits a search into lower-case words', () {
    expect(searchWords('Meftal-Forte'), ['meftal', 'forte']);
    expect(searchWords('  dolo.650 '), ['dolo', '650']);
    expect(searchWords('TKT-1001'), ['tkt', '1001']);
    expect(searchWords('--'), isEmpty);
    expect(searchWords(null), isEmpty);
  });

  test('every word must appear in one of the fields', () {
    expect(matchesSearch('meftal forte', ['Meftal-Forte Tablet']), isTrue);
    expect(matchesSearch('forte meftal', ['Meftal-Forte Tablet']), isTrue);
    expect(matchesSearch('ravi 98765', ['Ravi Kumar', '+91 98765 43210']), isTrue);
    expect(matchesSearch('meftal spas', ['Meftal-Forte Tablet']), isFalse);
    expect(matchesSearch('', ['anything']), isTrue);
    expect(matchesSearch('dolo', [null, 'Dolo 650']), isTrue);
  });

  test('works for names in Indian scripts', () {
    expect(matchesSearch('రవి', ['రవి కుమార్']), isTrue);
  });

  test('names that start with the search come first', () {
    final names = ['1-AL Tablet', '10 D Infusion', 'Amoxicillin 500', 'Dispovan Syringe', 'Diclofenac Gel'];
    expect(
      rankBySearch('di', names, (n) => n).take(2),
      ['Dispovan Syringe', 'Diclofenac Gel'],
    );
    expect(searchRank('syr', 'Dispovan Syringe'), 1);
    expect(searchRank('van syr', 'Dispovan Syringe'), 2);
    expect(searchRank('di', '10 D Infusion'), 3);
    expect(rankBySearch('', names, (n) => n), names);
  });
}
