import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/prices/exchange_rates.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';

import '../helpers.dart';

CatalogCard _card(String name, CardLanguage lang) =>
    CatalogCard.fromTcgdex(jsonDecode(fixture(name)) as Map<String, dynamic>, lang);

void main() {
  group('Cardmarket prices from TCGdex', () {
    test('English card: trend per variant, reverse uses the foil prices', () {
      final p = _card('tcgdex_en_card_sv03.5-025_priced.json', CardLanguage.en).prices!;
      expect(p.forVariant(CardVariant.normal), 0.18);
      expect(p.forVariant(CardVariant.reverse), 0.61);
      expect(p.forVariant(CardVariant.holo), 0.18, reason: 'holo rare: base fields are the holo card');
      expect(p.statsFor(CardVariant.reverse), (avg1: 0.3, avg7: 0.79, avg30: 0.67, low: 0.04));
      expect(p.statsFor(CardVariant.normal), (avg1: 0.14, avg7: 0.14, avg30: 0.2, low: 0.02));
      expect(p.updated, DateTime.utc(2026, 12, 7, 15, 42, 7, 66));
    });

    test('Japanese card has Cardmarket prices too', () {
      final p = _card('tcgdex_ja_card_SV2a-025_priced.json', CardLanguage.ja).prices!;
      expect(p.forVariant(CardVariant.normal), 0.46);
      expect(p.forVariant(CardVariant.reverse), 3.01);
    });

    test('no pricing, or zeros, is no price', () {
      expect(_card('tcgdex_en_card_swsh3-136.json', CardLanguage.en).prices, isNull);
      expect(CardPrices.fromTcgdex({'cardmarket': {'trend': 0, 'avg30': 0}}), isNull);
      expect(CardPrices.fromTcgdex({'cardmarket': null, 'tcgplayer': {}}), isNull);
    });

    test('falls back to the 30-day average, then the other kind', () {
      expect(const CardPrices(avg30: 2).forVariant(CardVariant.normal), 2);
      expect(const CardPrices(trend: 1).forVariant(CardVariant.reverse), 1);
      expect(const CardPrices(trendHolo: 5).forVariant(CardVariant.normal), 5);
    });
  });

  group('ECB rates', () {
    test('parses the daily feed', () {
      final r = parseEcbXml(fixture('ecb_eurofxref_daily.xml'));
      expect(r.day, DateTime(2026, 12, 7));
      expect(r.perEur['CAD'], 1.5447);
      expect(r.perEur, hasLength(29));
      expect(r.currencies, contains('EUR'));
      expect(r.convert(10, 'CAD'), closeTo(15.447, 1e-9));
      expect(r.convert(10, 'EUR'), 10);
      expect(r.convert(10, 'XXX'), isNull);
    });

    test('bad answers are FxExceptions', () async {
      expect(() => parseEcbXml('<html>maintenance</html>'), throwsA(isA<FxException>()));
      final down = EcbRates(MockClient((_) async => http.Response('', 503)));
      await expectLater(down.latest(), throwsA(isA<FxException>()));
    });

    test('ratesOn picks that day or the latest before it', () {
      final h = [
        FxRates(DateTime(2026, 12, 1), const {'CAD': 1.4}),
        FxRates(DateTime(2026, 12, 5), const {'CAD': 1.5}),
      ];
      expect(ratesOn(h, DateTime(2026, 11, 20))!.perEur['CAD'], 1.4, reason: 'before first: earliest');
      expect(ratesOn(h, DateTime(2026, 12, 3))!.perEur['CAD'], 1.4);
      expect(ratesOn(h, DateTime(2026, 12, 5))!.perEur['CAD'], 1.5);
      expect(ratesOn(h, DateTime(2026, 12, 9))!.perEur['CAD'], 1.5);
      expect(ratesOn(const [], DateTime(2026)), isNull);
    });
  });

  group('Money', () {
    final rates = [FakeRates.rates];

    test('region currency from the locale', () {
      expect(localeCurrency('en_CA'), 'CAD');
      expect(localeCurrency('fr_CA'), 'CAD');
      expect(localeCurrency('de_DE'), 'EUR');
      expect(localeCurrency('ja_JP'), 'JPY');
    });

    test('converts and formats in the wanted currency', () {
      final m = Money(wanted: 'CAD', locale: 'en_CA', rates: rates);
      expect(m.currency, 'CAD');
      expect(m.format(2), r'$3.00');
      expect(m.format(null), isNull);
      expect(m.short(100), r'$150');
      expect(Money(wanted: 'JPY', locale: 'en_CA', rates: rates).format(1), contains('170'));
      expect(Money(wanted: 'USD', locale: 'en_CA', rates: rates).format(1), r'$1.10', reason: 'own symbol (user)');
      expect(Money(wanted: 'USD', locale: 'en_US', rates: rates).format(1), r'$1.10');
      expect(Money(wanted: 'EUR', locale: 'en_CA', rates: rates).format(1), '€1.00');
    });

    test('EUR until rates exist, or when the currency is unknown', () {
      expect(Money(wanted: 'CAD', locale: 'en_CA', rates: const []).currency, 'EUR');
      expect(Money(wanted: 'XYZ', locale: 'en_CA', rates: rates).currency, 'EUR');
      expect(Money(wanted: null, locale: 'zz_ZZ', rates: rates).format(1), contains('1.00'));
    });

    test('history converts at the rate of each day', () {
      final m = Money(
        wanted: 'CAD',
        locale: 'en_CA',
        rates: [
          FxRates(DateTime(2026, 12, 1), const {'CAD': 1.4}),
          FxRates(DateTime(2026, 12, 7), const {'CAD': 1.5}),
        ],
      );
      expect(m.convert(10, on: DateTime(2026, 12, 2)), closeTo(14, 1e-9));
      expect(m.convert(10), closeTo(15, 1e-9));
    });
  });

  test('summarize counts unpriced copies separately', () {
    final s = summarize([(eur: 2.0, quantity: 3), (eur: null, quantity: 2), (eur: 0.5, quantity: 1)]);
    expect(s.eur, 6.5);
    expect(s.priced, 4);
    expect(s.unpriced, 2);
  });

  test('sort by price: highest first, unpriced last', () {
    OwnedCard o(int id, String localId) => OwnedCard(
      id: id,
      collectionId: 1,
      ref: CardRef(cardId: 'sv1-$localId', language: CardLanguage.en, name: 'C$id', localId: localId, setId: 'sv1'),
      variant: CardVariant.normal,
      quantity: 1,
      setName: 'S',
      addedAt: DateTime(2026),
    );
    final cards = [o(1, '1'), o(2, '2'), o(3, '3'), o(4, '4')];
    final price = {1: 0.5, 2: null, 3: 9.0, 4: null};
    final sorted = sortCards(cards, CardSort.price, priceOf: (c) => price[c.id]);
    expect(sorted.map((c) => c.id), [3, 1, 2, 4]);
  });
}
