import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/display.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/prices/price_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// Counts card requests; [failIds] throw like a TCGdex 503.
class CountingCatalog extends FakeCatalog {
  CountingCatalog(super.cards, {this.failIds = const {}});

  final Set<String> failIds;
  final requested = <String>[];

  /// No connection: every request throws like the TCGdex client offline.
  bool offline = false;

  @override
  Future<CatalogCard> card(String cardId, CardLanguage language) async {
    requested.add(cardId);
    if (offline) throw CatalogException('TCGdex unreachable: SocketException');
    if (failIds.contains(cardId)) throw CatalogException('TCGdex: HTTP 503');
    return super.card(cardId, language);
  }
}

void main() {
  late Database db;
  late CollectionRepository repo;
  late DateTime now;
  late CountingCatalog catalog;
  late FakeRates rates;
  late PriceService service;
  late int col;

  final furret = testCard(prices: const CardPrices(trend: 0.2, trendHolo: 1.0, avg7: 0.25));
  final pika = testCard(id: 'sv1-25', localId: '25', name: 'Pikachu', prices: const CardPrices(trend: 3));
  final noPrice = testCard(id: 'sv1-99', localId: '99', name: 'Rare thing');
  final ja = testCard(id: 'SV2a-025', localId: '025', name: 'ピカチュウ', language: CardLanguage.ja,
      prices: const CardPrices(trend: 0.5));

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    now = DateTime(2026, 12, 7, 10);
    repo = CollectionRepository(db, clock: () => now);
    catalog = CountingCatalog([furret, pika, noPrice, ja], failIds: {});
    rates = FakeRates();
    service = PriceService(catalog: catalog, rates: rates, repo: repo.prices, clock: () => now);
    col = await repo.createCollection('Binder');
    await repo.addCard(col, furret, CardVariant.normal, quantity: 2);
    await repo.addCard(col, furret, CardVariant.reverse);
    await repo.addCard(col, pika, CardVariant.normal);
    await repo.addCard(col, noPrice, CardVariant.normal);
    await repo.addCard(col, ja, CardVariant.normal);
  });
  tearDown(() => db.close());

  test('refresh fetches each print once and stores value and history', () async {
    final cards = await repo.cards(col);
    final progress = <String>[];
    final r = await service.refresh(col, cards, onProgress: (d, t) => progress.add('$d/$t'));
    expect(r.checked, 4, reason: 'furret normal + reverse is one request');
    expect(r.failed, 0);
    expect(catalog.requested, hasLength(4));
    expect(progress.first, '0/4');
    expect(progress.last, '4/4');

    final prices = await repo.prices.latest(cards.map((c) => c.ref.key));
    expect(prices.keys, hasLength(4));
    expect(prices['en:sv1-99'], isNull, reason: 'checked, no price');
    final v = valueOf(cards, prices);
    expect(v.eur, closeTo(2 * 0.2 + 1.0 + 3 + 0.5, 1e-9));
    expect(v.unpriced, 1);
    expect((await repo.prices.valueHistory(col)).single.eur, closeTo(4.9, 1e-9));
    final h = await repo.prices.history('en:swsh3-136');
    expect(h.single.day, DateTime(2026, 12, 7));
    expect(h.single.forVariant(CardVariant.reverse), 1.0);
    expect(await repo.prices.history('en:sv1-99'), isEmpty);
  });

  test('within 24 h nothing is fetched again; after, everything; force always', () async {
    final cards = await repo.cards(col);
    await service.refresh(col, cards);
    catalog.requested.clear();

    now = now.add(const Duration(hours: 23));
    expect((await service.refresh(col, cards)).checked, 0);
    expect(catalog.requested, isEmpty);

    expect((await service.refresh(col, cards, force: true)).checked, 4);

    now = now.add(const Duration(hours: 25));
    catalog.requested.clear();
    expect((await service.refresh(col, cards)).checked, 4);
    // 7th (first), 8th (forced), 9th: one point per day.
    expect(await repo.prices.history('en:sv1-25'), hasLength(3));
    expect(await repo.prices.valueHistory(col), hasLength(3));
  });

  test('an update keeps each card\'s details; a card without them is due again (0.17.3)', () async {
    final cards = await repo.cards(col);
    await service.refresh(col, cards);
    expect((await repo.prices.details(cards.map((c) => c.ref.key))).keys, unorderedEquals(cards.map((c) => c.ref.key).toSet()));
    catalog.requested.clear();
    // As after updating from 0.17.2: prices fresh, details never kept.
    await db.delete('card_details', where: 'card_key = ?', whereArgs: ['en:sv1-25']);
    await service.refresh(col, cards);
    expect(catalog.requested, ['sv1-25']);
  });

  test('a card added later is fetched on its own', () async {
    await service.refresh(col, await repo.cards(col));
    catalog.requested.clear();
    final extra = testCard(id: 'sv1-7', localId: '7', name: 'New', prices: const CardPrices(trend: 1));
    catalog.cards.add(extra);
    await repo.addCard(col, extra, CardVariant.normal);
    await service.refresh(col, await repo.cards(col));
    expect(catalog.requested, ['sv1-7']);
  });

  test('a failing card is counted and retried next time', () async {
    final failing = CountingCatalog(catalog.cards, failIds: {'sv1-25'});
    final s = PriceService(catalog: failing, rates: rates, repo: repo.prices, clock: () => now);
    final cards = await repo.cards(col);
    final r = await s.refresh(col, cards);
    expect(r.failed, 1);
    expect(r.error, contains('Pikachu'));
    failing.requested.clear();
    await s.refresh(col, cards);
    expect(failing.requested, ['sv1-25']);
  });

  test('offline: stops at the first card, then retries only the cards left (user, 0.22.2)', () async {
    final cards = await repo.cards(col);
    catalog.offline = true;
    final progress = <String>[];
    final r = await service.refresh(col, cards, onProgress: (d, t) => progress.add('$d/$t'));
    expect(catalog.requested, hasLength(1), reason: 'no point asking for every card');
    expect(r.offline, isTrue);
    expect(r.failed, 4);
    expect(r.left, hasLength(4));
    expect(progress, ['0/4']);
    catalog
      ..offline = false
      ..requested.clear();
    final again = await service.refresh(col, cards, force: true, only: {r.left.first});
    expect(catalog.requested, hasLength(1));
    expect(again.offline, isFalse);
    expect(again.failed, 0);
  });

  test('offline half way: the cards not yet asked are left', () async {
    final cards = await repo.cards(col);
    final s = PriceService(catalog: catalog, rates: rates, repo: repo.prices, clock: () => now, parallel: 1);
    var n = 0;
    final r = await s.refresh(col, cards, onProgress: (d, _) {
      if (d > 0 && ++n == 2) catalog.offline = true;
    });
    expect(r.offline, isTrue);
    expect(r.left, hasLength(2));
    expect(catalog.requested, hasLength(3));
  });

  test('rates: fetched once a day; an error is returned, not thrown', () async {
    expect(await service.refreshRates(), isNull);
    expect(await service.refreshRates(), isNull);
    expect(rates.calls, 1);
    final h = await repo.prices.rateHistory();
    expect(h.single.perEur['CAD'], 1.5);

    now = now.add(const Duration(days: 1));
    rates.fail = true;
    expect(await service.refreshRates(), contains('HTTP 500'));
    expect(await repo.prices.rateHistory(), hasLength(1), reason: 'old rates kept');
  });

  test('deleting a collection deletes its value history', () async {
    await service.refresh(col, await repo.cards(col));
    await repo.deleteCollection(col);
    expect(await db.query('value_history'), isEmpty);
  });

  test('a backup from before 0.30.0 with "Show prices" off still imports', () async {
    final old = await repo.exportBackup();
    for (final c in (old['collections'] as List).cast<Map<String, Object?>>()) {
      expect(c.containsKey('showPrices'), isFalse, reason: 'the setting is gone');
      c['showPrices'] = false;
    }
    await repo.importBackup(old);
    expect((await repo.collections()).single.display.shown(GalleryView.grid), contains(CardDetail.price));
  });

  group('backup', () {
    Future<CollectionRepository> newPhone() async {
      final db2 = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
      addTearDown(db2.close);
      return CollectionRepository(db2, clock: () => now);
    }

    test('price history, values, rates and latest prices move to a new phone', () async {
      final cards = await repo.cards(col);
      await service.refreshRates();
      await service.refresh(col, cards);
      now = now.add(const Duration(days: 1));
      await service.refresh(col, cards, force: true);
      final backup = jsonDecode(jsonEncode(await repo.exportBackup())) as Map<String, Object?>;

      final phone = await newPhone();
      await phone.importBackup(backup);
      final newCol = (await phone.collections()).single.id;
      final newCards = await phone.cards(newCol);
      expect(await phone.prices.history('en:swsh3-136'), hasLength(2));
      expect(await phone.prices.valueHistory(newCol), hasLength(2));
      expect((await phone.prices.rateHistory()).single.perEur['CAD'], 1.5);
      final prices = await phone.prices.latest(newCards.map((c) => c.ref.key));
      expect(valueOf(newCards, prices).eur, closeTo(4.9, 1e-9), reason: 'value shows offline right away');
      final checked = await phone.prices.checkedAt(['en:sv1-25']);
      expect(checked['en:sv1-25'], now, reason: 'not refetched for a day');
    });

    test('prices the phone has are kept; bad price rows are skipped', () async {
      await service.refresh(col, await repo.cards(col));
      final backup = jsonDecode(jsonEncode(await repo.exportBackup())) as Map<String, Object?>;
      final prices = backup['prices'] as Map<String, Object?>;
      (prices['history'] as List)
        ..add(['en:sv1-25', '2026-12-01', 2.0, null])
        ..add(['broken'])
        ..add(['en:sv1-25', 'yesterday', 1.0, null]);
      (prices['history'] as List).add(['en:sv1-25', '2026-12-07', 99.0, null]); // same day as local

      await repo.importBackup(backup);
      final h = await repo.prices.history('en:sv1-25');
      expect(h.map((p) => p.trend), [2.0, 3.0], reason: '12-01 added; local 12-07 kept; bad rows skipped');
    });

    test('a backup without prices (0.4/0.5.1) still restores', () async {
      final backup = jsonDecode(jsonEncode(await repo.exportBackup())) as Map<String, Object?>;
      backup.remove('prices');
      for (final c in (backup['collections'] as List).cast<Map<String, Object?>>()) {
        c.remove('valueHistory');
      }
      final phone = await newPhone();
      await phone.importBackup(backup);
      expect((await phone.collections()).single.totalCards, 6);
    });

    test('a year of history for 150 cards restores in reasonable time', () async {
      final history = [
        for (var c = 0; c < 150; c++)
          for (var d = 0; d < 365; d++)
            ['en:x-$c', dayKey(DateTime(2026).add(Duration(days: d))), 1.0 + d / 100, null],
      ];
      final backup = jsonDecode(jsonEncode(await repo.exportBackup())) as Map<String, Object?>;
      (backup['prices'] as Map<String, Object?>)['history'] = history;
      final phone = await newPhone();
      final watch = Stopwatch()..start();
      await phone.importBackup(backup);
      expect(await phone.prices.history('en:x-149'), hasLength(365));
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)), reason: 'took ${watch.elapsed}');
    });
  });
}
