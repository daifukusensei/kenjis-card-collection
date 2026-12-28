import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/catalog/tcgdex_catalog.dart';

import '../helpers.dart';

Map<String, dynamic> _json(String f) => jsonDecode(fixture(f)) as Map<String, dynamic>;

void main() {
  group('CatalogCard.fromTcgdex', () {
    test('card text for the card page: kind, HP, attacks, in the card\'s language', () {
      final ja = CatalogCard.fromTcgdex(
        jsonDecode(fixture('tcgdex_ja_card_SV2a-025_priced.json')) as Map<String, dynamic>,
        CardLanguage.ja,
      ).text!;
      expect((ja.category, ja.stage, ja.hp, ja.regulationMark), ('Pokemon', 'Basic', 60, 'G'));
      expect(ja.types, ['Lightning']);
      expect(ja.abilities, isEmpty);
      expect([for (final a in ja.attacks) (a.name, a.cost.length, a.damage)], [
        ('じゅうでん', 1, null),
        ('ピカパンチ', 3, '50'),
      ]);
      expect(ja.attacks.first.effect, startsWith('自分の山札から'));

      final en = CatalogCard.fromTcgdex(
        jsonDecode(fixture('tcgdex_en_card_swsh3-136.json')) as Map<String, dynamic>,
        CardLanguage.en,
      ).text!;
      expect((en.stage, en.hp, en.evolvesFrom), ('Stage1', 110, 'Sentret'));
      expect(en.attacks, isEmpty);
      expect(CardText.fromTcgdex(const {'id': 'x'}), isNull, reason: 'nothing to say');
    });

    test('weakness, resistance, retreat, Pokédex entry and set size, and back from the phone\'s copy', () {
      final en = CatalogCard.fromTcgdex(_json('tcgdex_en_card_swsh3-136.json'), CardLanguage.en);
      final ja = CatalogCard.fromTcgdex(_json('tcgdex_ja_card_SV2a-025_priced.json'), CardLanguage.ja);
      expect((en.setTotalCount, ja.setTotalCount), (201, 210));
      expect(ja.text!.weaknesses, ['Fighting ×2'], reason: 'Japanese cards have a plain x');
      for (final text in [en.text!, CardText.fromJson(jsonDecode(jsonEncode(en.text!.toJson())) as Map<String, Object?>)]) {
        expect(text.weaknesses, ['Fighting ×2']);
        expect(text.resistances, isEmpty);
        expect(text.retreat, 1);
        expect(text.dexIds, [162]);
        expect(text.flavour, 'Flavour text.');
      }
      expect(CardText.fromTcgdex(const {'category': 'Pokemon', 'resistances': [{'type': 'Fighting', 'value': '-30'}]})!.resistances, ['Fighting −30']);
      // Saved by 0.46: none of it.
      expect(CardText.fromJson(const {'category': 'Pokemon'}).weaknesses, isEmpty);
    });

    test('a set\'s series and release date', () async {
      final catalog = TcgdexCatalog(MockClient((r) async {
        expect(r.url.path, '/v2/en/sets/swsh3');
        return http.Response('{"id":"swsh3","releaseDate":"2020-08-14","serie":{"id":"swsh","name":"Sword & Shield"},"cardCount":{"total":201,"official":189}}', 200);
      }));
      final s = await catalog.setInfo('swsh3', CardLanguage.en);
      expect((s.series, s.released, s.totalCount), ('Sword & Shield', DateTime(2020, 8, 14), 201));
      expect(SetInfo.fromTcgdex(const {}).released, isNull);
    });

    test('English card with variants and set count', () {
      final c = CatalogCard.fromTcgdex(_json('tcgdex_en_card_swsh3-136.json'), CardLanguage.en);
      expect(c.ref.cardId, 'swsh3-136');
      expect(c.ref.name, 'Furret');
      expect(c.ref.setId, 'swsh3');
      expect(c.setName, 'Darkness Ablaze');
      expect(c.numberLabel, '136/189');
      expect(c.rarity, 'Uncommon');
      expect(c.variants, [CardVariant.normal, CardVariant.reverse]);
      expect(c.ref.highUrl, 'https://assets.tcgdex.net/en/swsh/swsh3/136/high.webp');
    });

    test('Japanese promo without image: no image URL, no set count', () {
      final c = CatalogCard.fromTcgdex(_json('tcgdex_ja_card_SV-P-001.json'), CardLanguage.ja);
      expect(c.ref.name, 'ピカチュウ');
      expect(c.ref.imageBase, isNull);
      expect(c.ref.highUrl, isNull);
      expect(c.setOfficialCount, isNull, reason: 'promo set has official 0');
      expect(c.numberLabel, '001');
      expect(c.ref.key, 'ja:SV-P-001');
    });

    test('rarity "None" is treated as unknown', () {
      final c = CatalogCard.fromTcgdex(_json('tcgdex_ja_card_SV4a-045.json'), CardLanguage.ja);
      expect(c.rarity, isNull);
      expect(c.ref.imageBase, isNotNull);
    });
  });

  group('TcgdexCatalog', () {
    test('search builds the URL and parses briefs, also without images', () async {
      late Uri seen;
      final catalog = TcgdexCatalog(MockClient((req) async {
        seen = req.url;
        return http.Response.bytes(utf8.encode(fixture('tcgdex_en_search_pikachu.json')), 200);
      }));
      final hits = await catalog.search(' pikachu ', CardLanguage.en);
      expect(seen.path, '/v2/en/cards');
      expect(seen.queryParameters['name'], 'pikachu');
      expect(seen.queryParameters.keys, ['name'], reason: 'every hit: no pagination cap (0.16.0)');
      expect(hits.map((h) => h.ref.cardId), ['basep-1', 'fut2020-1', 'tk-hs-r-2']);
      expect(hits.last.ref.thumbUrl, isNull);
      expect(hits.first.ref.effectiveSetId, 'basep');
    });

    test('empty query makes no request', () async {
      final catalog = TcgdexCatalog(MockClient((_) async => fail('no request expected')));
      expect(await catalog.search('  ', CardLanguage.ja), isEmpty);
    });

    test('Japanese card by id decodes UTF-8', () async {
      final catalog = TcgdexCatalog(MockClient((req) async {
        expect(req.url.path, '/v2/ja/cards/SV-P-001');
        return http.Response.bytes(utf8.encode(fixture('tcgdex_ja_card_SV-P-001.json')), 200);
      }));
      final c = await catalog.card('SV-P-001', CardLanguage.ja);
      expect(c.ref.name, 'ピカチュウ');
    });

    test('retries a 503, then succeeds', () async {
      var calls = 0;
      final catalog = TcgdexCatalog(
        MockClient((_) async => ++calls < 3
            ? http.Response('busy', 503)
            : http.Response.bytes(utf8.encode(fixture('tcgdex_en_search_pikachu.json')), 200)),
        retryDelays: const [Duration.zero, Duration.zero],
      );
      expect(await catalog.search('pikachu', CardLanguage.en), hasLength(3));
      expect(calls, 3);
    });

    test('a 404 is not retried', () async {
      var calls = 0;
      final catalog = TcgdexCatalog(
        MockClient((_) async {
          calls++;
          return http.Response('', 404);
        }),
        retryDelays: const [Duration.zero],
      );
      await expectLater(catalog.card('x-1', CardLanguage.en), throwsA(isA<CatalogException>()));
      expect(calls, 1);
    });

    test('HTTP errors become CatalogException with the status', () async {
      final catalog = TcgdexCatalog(
        MockClient((_) async => http.Response('x', 503)),
        retryDelays: const [Duration.zero],
      );
      expect(
        () => catalog.card('x-1', CardLanguage.en),
        throwsA(isA<CatalogException>().having((e) => e.message, 'message', contains('503'))),
      );
    });
  });

  group('findImageBase', () {
    CardRef ref(String id, String number, CardLanguage l) =>
        CardRef(cardId: id, language: l, name: 'x', localId: number);

    test('builds unlisted asset URLs (each checked live 2026-12-12)', () {
      String url(String id, String n, String series, [CardLanguage l = CardLanguage.en]) =>
          unlistedImageBase(ref(id, n, l), series);
      const root = 'https://assets.tcgdex.net';
      expect(url('SM10-001', '001', 'SM', CardLanguage.ja), '$root/ja/SM/SM10/001');
      expect(url('mep-010', '010', 'me'), '$root/en/me/mep/010');
      expect(url('swsh12.5gg-GG45', 'GG45', 'swsh'), '$root/en/swsh/swsh12.5/GG45');
      expect(url('swsh9tg-TG17', 'TG17', 'swsh'), '$root/en/swsh/swsh9/TG17');
      expect(url('swsh4.5sv-SV006', 'SV006', 'swsh'), '$root/en/swsh/swsh4.5/SV006');
      expect(url('cel25cc-CC004', 'CC004', 'swsh'), '$root/en/swsh/cel25cc/CC004',
          reason: 'cel25/4 is a different card');
    });

    test('asks for the card, then its set once; a listed image wins', () async {
      final paths = <String>[];
      final catalog = TcgdexCatalog(MockClient((req) async {
        paths.add(req.url.path);
        final body = switch (req.url.pathSegments) {
          [_, _, 'sets', _] => {'serie': {'id': 'SM'}},
          [_, _, _, final id] => {
              'id': id,
              'name': 'x',
              'localId': id.split('-').last,
              'set': {'id': 'SM10', 'name': 's'},
              if (id == 'SM10-003') 'image': 'https://listed',
            },
          _ => throw StateError('${req.url}'),
        };
        return http.Response(jsonEncode(body), 200);
      }), retryDelays: const []);
      const ja = CardLanguage.ja;
      expect(await catalog.findImageBase(ref('SM10-001', '001', ja)), endsWith('/ja/SM/SM10/001'));
      expect(await catalog.findImageBase(ref('SM10-002', '002', ja)), endsWith('/ja/SM/SM10/002'));
      expect(await catalog.findImageBase(ref('SM10-003', '003', ja)), 'https://listed');
      expect(paths.where((p) => p.contains('/sets/')), hasLength(1));
    });

    test('no unlisted file for the Japanese MEGA series (M1S ones show other cards)', () async {
      final catalog = TcgdexCatalog(MockClient((req) async {
        final body = req.url.path.contains('/sets/')
            ? {'serie': {'id': 'M'}}
            : {'id': 'M1S-059', 'name': 'x', 'localId': '059', 'set': {'id': 'M1S', 'name': 's'}};
        return http.Response(jsonEncode(body), 200);
      }), retryDelays: const []);
      expect(await catalog.findImageBase(ref('M1S-059', '059', CardLanguage.ja)), isNull);
    });

    test('null for an unknown card; throws when TCGdex is down', () async {
      TcgdexCatalog answering(int status) =>
          TcgdexCatalog(MockClient((_) async => http.Response('', status)), retryDelays: const []);
      final card = ref('x-1', '1', CardLanguage.en);
      expect(await answering(404).findImageBase(card), isNull);
      await expectLater(answering(503).findImageBase(card), throwsA(isA<CatalogException>()));
    });
  });
}
