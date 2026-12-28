import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_search.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';

import '../helpers.dart';

void main() {
  group('SearchQuery.parse', () {
    test('ids, set + number, number/total, names', () {
      expect(SearchQuery.parse('swsh3-136'), isA<SetNumberQuery>().having((q) => q.set, 'set', 'swsh3'));
      expect(SearchQuery.parse('sv03.5-025'), isA<SetNumberQuery>().having((q) => q.number, 'n', '025'));
      expect(SearchQuery.parse('SV-P-001'), isA<SetNumberQuery>().having((q) => q.set, 'set', 'SV-P'));
      expect(SearchQuery.parse(' SV4a 045 '), isA<SetNumberQuery>().having((q) => q.set, 'set', 'SV4a'));
      expect(SearchQuery.parse('swsh12tg #TG05'), isA<SetNumberQuery>().having((q) => q.number, 'n', 'TG05'));
      expect(SearchQuery.parse('136/189'), isA<NumberQuery>().having((q) => q.total, 'total', 189));
      expect(SearchQuery.parse('Pikachu'), isA<NameQuery>());
      expect(SearchQuery.parse('Mr. Mime'), isA<NameQuery>());
      expect(SearchQuery.parse('ピカチュウ'), isA<NameQuery>());
    });

    test('candidate ids cover the usual casing and padding', () {
      final ids = (SearchQuery.parse('sv4a 45') as SetNumberQuery).candidateIds();
      expect(ids, containsAll(['SV4a-045', 'sv4a-45']));
      final en = (SearchQuery.parse('SWSH3 136') as SetNumberQuery).candidateIds();
      expect(en, contains('swsh3-136'));
    });
  });

  group('CardSearch', () {
    final search = CardSearch(FakeCatalog([
      testCard(),
      testCard(id: 'swsh3-36', localId: '36', name: 'Sentret'),
      testCard(id: 'SV4a-045', localId: '045', name: 'ウミトリオ', language: CardLanguage.ja),
      testCard(id: 'mew-2', localId: '2', name: 'Mewtwo 2'),
    ]));
    List<String> ids(List<CardBrief> b) => [for (final x in b) x.ref.cardId];

    test('set + number finds the exact card in either language', () async {
      expect(ids(await search.run('sv4a 45', CardLanguage.ja)), ['SV4a-045']);
      expect(ids(await search.run('SWSH3 136', CardLanguage.en)), ['swsh3-136']);
    });

    test('number/total checks the number exactly', () async {
      expect(ids(await search.run('36/189', CardLanguage.en)), ['swsh3-36']);
    });

    test('names, and a name that looks like set + number', () async {
      expect(ids(await search.run('furr', CardLanguage.en)), ['swsh3-136']);
      expect(ids(await search.run('Mewtwo 2', CardLanguage.en)), ['mew-2']);
    });
  });
}
