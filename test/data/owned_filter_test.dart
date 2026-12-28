import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/data/owned_filter.dart';

OwnedCard owned(int id, String name, String localId, String setName, {CardLanguage lang = CardLanguage.en}) =>
    OwnedCard(
      id: id,
      collectionId: 1,
      ref: CardRef(cardId: 'x-$localId', language: lang, name: name, localId: localId),
      variant: CardVariant.normal,
      quantity: 1,
      setName: setName,
      setOfficialCount: 165,
      addedAt: DateTime(2026),
    );

void main() {
  final cards = [
    owned(1, 'Pikachu', '25', '151'),
    owned(2, 'Raichu', '26', '151'),
    owned(3, 'Furret', '136', 'Darkness Ablaze'),
    owned(4, 'ピカチュウ', '025', 'ポケモンカード151', lang: CardLanguage.ja),
  ];
  List<int> ids(String q) => filterOwned(cards, q).map((c) => c.id).toList();

  test('name, any case, part of a word', () {
    expect(ids('pika'), [1]);
    expect(ids('FURR'), [3]);
  });
  test('Japanese name', () => expect(ids('ピカ'), [4]));
  test('set name', () => expect(ids('darkness'), [3]));
  test('number alone or with the set size; not a part of another number', () {
    expect(ids('25'), [1]);
    expect(ids('26/165'), [2]);
    expect(ids('2'), isEmpty);
  });
  test('every word must match', () {
    expect(ids('pikachu 25'), [1]);
    expect(ids('pikachu 26'), isEmpty);
  });
  test('empty query finds nothing', () => expect(ids('  '), isEmpty));
}
