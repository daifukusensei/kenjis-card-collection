import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/search_sort.dart';

import '../helpers.dart';

void main() {
  final a = testCard(id: 'sv03-125', name: 'Charizard ex', localId: '125').ref;
  final b = testCard(id: 'base1-4', name: 'Charizard', localId: '4').ref;
  final c = testCard(id: 'sv03-20', name: 'Blaine\'s Charizard', localId: '20').ref;
  final d = testCard(id: 'xx1-1', name: 'Arcanine', localId: '1').ref;
  final found = [a, b, c, d];
  List<String> ids(List<CardRef> l) => [for (final r in l) r.cardId];
  const release = {'sv03': 0.9, 'base1': 0.1}; // xx1: unknown
  const price = {'sv03-125': 48.2, 'base1-4': 412.0, 'xx1-1': 3.0}; // sv03-20: none
  List<String> sorted(SearchSort s) => ids(
    sortFound(found, s, ref: (r) => r, releaseRank: (r) => release[r.effectiveSetId], price: (r) => price[r.cardId]),
  );

  test('best match keeps TCGdex order', () => expect(sorted(SearchSort.bestMatch), ids(found)));
  test('name, case-insensitive', () {
    expect(sorted(SearchSort.name), ['xx1-1', 'sv03-20', 'base1-4', 'sv03-125']);
  });
  test('set and number, numbers in natural order', () {
    expect(sorted(SearchSort.setNumber), ['base1-4', 'sv03-20', 'sv03-125', 'xx1-1']);
  });
  test('release: unknown sets last either way, ties by set and number', () {
    expect(sorted(SearchSort.newest), ['sv03-20', 'sv03-125', 'base1-4', 'xx1-1']);
    expect(sorted(SearchSort.oldest), ['base1-4', 'sv03-20', 'sv03-125', 'xx1-1']);
  });
  test('price: cards without one last either way', () {
    expect(sorted(SearchSort.priceHigh), ['base1-4', 'sv03-125', 'xx1-1', 'sv03-20']);
    expect(sorted(SearchSort.priceLow), ['xx1-1', 'sv03-125', 'base1-4', 'sv03-20']);
  });
}
