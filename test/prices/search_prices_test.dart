import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/prices/search_prices.dart';

import '../helpers.dart';

void main() {
  final cheap = testCard(id: 'a-1', localId: '1', prices: const CardPrices(trend: 1.5));
  final holo = testCard(
    id: 'a-2',
    localId: '2',
    variants: const [CardVariant.holo],
    prices: const CardPrices(trend: 9, trendHolo: 2),
  );
  final none = testCard(id: 'a-3', localId: '3');
  final gone = testCard(id: 'a-4', localId: '4').ref; // not in the catalog

  test('prices of the first variant; asked for once', () async {
    final catalog = FakeCatalog([cheap, holo, none]);
    final prices = SearchPrices(catalog, parallel: 2);
    final progress = <int>[];
    final error = await prices.load([cheap.ref, holo.ref, none.ref, gone], onProgress: (d, _) => progress.add(d));
    expect(error, isNull);
    expect(prices.known, {cheap.ref.key: 1.5, holo.ref.key: 9, none.ref.key: null, gone.key: null});
    expect(progress, [1, 2, 3, 4]);
    await prices.load([cheap.ref, holo.ref]);
    expect(catalog.cardRequests, hasLength(4), reason: 'known prices are not asked again');
  });

  test('offline: the reason, and the cards stay unknown for the next try', () async {
    final catalog = FakeCatalog([cheap])..failWith = CatalogException('TCGdex unreachable: x');
    final prices = SearchPrices(catalog);
    final error = await prices.load([cheap.ref]);
    expect('$error', contains('unreachable'));
    expect(prices.known, isEmpty);
    catalog.failWith = null;
    expect(await prices.load([cheap.ref]), isNull);
    expect(prices.known[cheap.ref.key], 1.5);
  });

  test('a lost connection that never answers ends with an error, not a hang (0.15.1)', () async {
    final prices = SearchPrices(_SilentCatalog([cheap]), patience: const Duration(milliseconds: 50));
    final error = await prices.load([cheap.ref, holo.ref]);
    expect('$error', contains('unreachable'));
    expect(prices.known, isEmpty);
  });
}

/// Asked for a card, never answers (the phone lost its connection mid-request).
class _SilentCatalog extends FakeCatalog {
  _SilentCatalog(super.cards);

  @override
  Future<CatalogCard> card(String cardId, CardLanguage language) => Completer<CatalogCard>().future;
}
