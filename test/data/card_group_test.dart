import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/models.dart';

import '../helpers.dart';

void main() {
  var id = 0;
  OwnedCard row(String cardId, CardVariant v, {int n = 1, CardLanguage lang = CardLanguage.en}) => OwnedCard(
    id: ++id,
    collectionId: 1,
    ref: testCard(id: cardId, name: cardId, language: lang).ref,
    variant: v,
    quantity: n,
    setName: 'Set',
    addedAt: DateTime(2026),
  );

  test('variants of a card come together, where its first one is; EN and JA stay apart', () {
    final a = row('s-1', CardVariant.reverse, n: 3), b = row('s-2', CardVariant.normal);
    final a2 = row('s-1', CardVariant.normal), ja = row('s-1', CardVariant.normal, lang: CardLanguage.ja);
    final groups = groupByCard([a, b, a2, ja]);
    expect([for (final g in groups) [for (final c in g.rows) c.id]], [[a.id, a2.id], [b.id], [ja.id]]);
    expect(groups.first.first, a);
    expect(groups.first.copies, 4);
  });

  test('picked rows in words', () {
    final a = row('s-1', CardVariant.reverse), a2 = row('s-1', CardVariant.normal), b = row('s-2', CardVariant.normal);
    expect(cardsLabel([a]), 's-1');
    expect(cardsLabel([a, a2]), 's-1 (2 variants)');
    expect(cardsLabel([a, b]), '2 cards');
    expect(cardsLabel([a, a2, b]), '2 cards (3 variants)');
  });
}
