import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/display.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/gallery/list_gallery.dart';
import 'package:kenjis_card_collection/ui/gallery/card_tile.dart';
import 'package:kenjis_card_collection/ui/prices/price_widgets.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/ui/card_detail_screen.dart';
import 'package:kenjis_card_collection/ui/catalog_offline.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:kenjis_card_collection/ui/widgets/quantity_badge.dart';
import 'package:kenjis_card_collection/ui/widgets/messages.dart';
import 'package:kenjis_card_collection/ui/collection_screen.dart';
import 'package:kenjis_card_collection/ui/home_screen.dart';
import 'package:kenjis_card_collection/ui/widgets/pull_area.dart';
import 'package:kenjis_card_collection/ui/prices/price_chart.dart';
import 'package:kenjis_card_collection/ui/prices/price_screens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// Reading every owned card takes 50 ms.
class _SlowOwned extends CollectionRepository {
  _SlowOwned(super.db);

  @override
  Future<List<OwnedCard>> allCards() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return super.allCards();
  }
}

void main() {
  late Database db;
  late CollectionRepository repo;
  late SettingsRepository settingsRepo;
  late int col;
  late FakeRates rates;

  // EUR: Furret 0.20 (×2), Pikachu 3.00, one card without price.
  // CAD at 1.5: 0.30, 4.50; value 3.40 EUR = 5.10 CAD.
  final furret = testCard(prices: const CardPrices(trend: 0.2, avg7: 0.25, avg30: 0.22));
  final pika = testCard(id: 'sv1-25', localId: '25', name: 'Pikachu', prices: const CardPrices(trend: 3));
  final noPrice = testCard(id: 'sv1-99', localId: '99', name: 'Rare thing');

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    settingsRepo = SettingsRepository(db);
    rates = FakeRates();
    col = await repo.createCollection('Binder');
    await repo.addCard(col, furret, CardVariant.normal, quantity: 2);
    await repo.addCard(col, pika, CardVariant.normal);
    await repo.addCard(col, noPrice, CardVariant.normal);
  });
  tearDown(() => db.close());

  Future<void> pump(WidgetTester tester, Widget home, {String locale = 'en_CA', FakeCatalog? catalog, bool settle = true}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final noNetwork = MockClient((_) async => http.Response('', 404));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        initialSettingsProvider.overrideWithValue(await settingsRepo.load()),
        catalogProvider.overrideWithValue(catalog ?? FakeCatalog([furret, pika, noPrice])),
        exchangeRateSourceProvider.overrideWithValue(rates),
        deviceLocaleProvider.overrideWithValue(locale),
        imageStoreProvider.overrideWithValue(ImageStore(
          directory: Directory.systemTemp.createTempSync('price_images'),
          client: noNetwork,
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
      ],
      child: home,
    ));
    if (!settle) {
      // A spinner never settles: just let the first frames and local reads in.
      for (var k = 0; k < 5; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      return;
    }
    await tester.pumpAndSettle();
  }

  Widget collectionScreen() => MaterialApp(home: CollectionScreen(collectionId: col));

  testWidgets('opening a collection fetches prices and shows its value in the phone currency',
      (tester) async {
    await pump(tester, collectionScreen());
    expect(rates.calls, 1);
    expect(find.text(r'$5.10 · 1 without price', findRichText: true), findsOneWidget);
    expect((await repo.prices.valueHistory(col)).single.eur, closeTo(3.4, 1e-9));
  });

  testWidgets('the value line: small and grey as "1 of 27", parts joined with · (user, 0.26.0)', (tester) async {
    await pump(tester, collectionScreen());
    final line = tester.widget<RichText>(find.descendant(of: find.byKey(const ValueKey('collection-value')), matching: find.byType(RichText)).first);
    final context = tester.element(find.byKey(const ValueKey('collection-value')));
    TextSpan? amount;
    line.text.visitChildren((span) => (amount = span is TextSpan && span.text != null ? span : null) == null);
    expect(amount!.text, r'$5.10');
    expect(amount!.style!.fontSize, Theme.of(context).textTheme.labelMedium!.fontSize);
    expect(amount!.style!.color, Theme.of(context).colorScheme.onSurfaceVariant);
    expect(find.text(r'$5.10 · 1 without price', findRichText: true), findsOneWidget);
    expect(find.textContaining('Value'), findsNothing);
    expect(find.byTooltip('Update prices'), findsNothing, reason: 'pull down instead');
  });

  for (final view in [GalleryView.binder, GalleryView.single, GalleryView.coverFlow]) {
    testWidgets('${view.name}: a pull down updates every price (user, 0.26.0)', (tester) async {
      await repo.updateGallerySettings(col, view: view);
      final catalog = FakeCatalog([furret, pika, noPrice]);
      await pump(tester, collectionScreen(), catalog: catalog);
      catalog.cardRequests.clear();
      await tester.fling(find.byType(PullArea), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(catalog.cardRequests, hasLength(3));
    });
  }

  for (final how in ['tap', 'back']) {
    testWidgets('a pull dims the page, fills the bar, counts in the title line; $how stops it (user, 0.26.2/0.26.5)', (tester) async {
      await repo.updateGallerySettings(col, view: GalleryView.binder);
      final catalog = FakeCatalog([furret, pika, noPrice]);
      await pump(tester, collectionScreen(), catalog: catalog);
      final gate = Completer<void>();
      catalog
        ..cardRequests.clear()
        ..cardGate = gate.future;
      await tester.fling(find.byType(PullArea), const Offset(0, 400), 1000);
      double dim() => tester
          .widget<FadeTransition>(find.descendant(of: find.byKey(const ValueKey('price-pull-dim')), matching: find.byType(FadeTransition)))
          .opacity
          .value;
      final seen = <double>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        if (find.byKey(const ValueKey('price-pull-dim')).evaluate().isNotEmpty) seen.add(dim());
      }
      expect(seen.any((o) => o > 0 && o < 1), isTrue, reason: 'the dim fades in (user, 0.26.3: it jumped in): $seen');
      expect(seen.last, 1);
      expect(find.byKey(const ValueKey('price-pull-dim')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\$5.10 · Updating 0/3$'), findRichText: true), findsOneWidget, reason: 'the count is in the title line (user, 0.26.5)');
      expect(find.textContaining('Updating prices'), findsNothing, reason: 'no pill under the spinner');
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(catalog.cardRequests, hasLength(1), reason: 'the first card is asked alone');

      if (how == 'tap') {
        await tester.tap(find.byKey(const ValueKey('price-pull-dim')));
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(dim(), inExclusiveRange(0, 1), reason: 'and fades out');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('price-pull-dim')), findsNothing);
      expect(find.byType(CollectionScreen), findsOneWidget, reason: 'Back stopped the update, not the page');
      expect(catalog.cardRequests, hasLength(1), reason: 'no card asked after stopping');
      expect(find.textContaining('Updating'), findsNothing);
    });
  }

  testWidgets('the automatic update on opening says nothing; the prices just appear (user, 0.30.0)', (tester) async {
    final gate = Completer<void>();
    final catalog = FakeCatalog([furret, pika, noPrice])..cardGate = gate.future;
    await pump(tester, collectionScreen(), catalog: catalog, settle: false);
    expect(catalog.cardRequests, hasLength(1), reason: 'it is running');
    expect(find.textContaining('Updating', findRichText: true), findsNothing);
    expect(find.byKey(const ValueKey('price-pull-dim')), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining(r'$5.10', findRichText: true), findsOneWidget);
  });

  testWidgets('a pull while the automatic update runs unseen dims, counts and asks every card (0.30.0)', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.binder);
    final gate = Completer<void>();
    final catalog = FakeCatalog([furret, pika, noPrice])..cardGate = gate.future;
    await pump(tester, collectionScreen(), catalog: catalog, settle: false);
    expect(catalog.cardRequests, hasLength(1));
    await tester.fling(find.byType(PullArea), const Offset(0, 400), 1000);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.byKey(const ValueKey('price-pull-dim')), findsOneWidget, reason: 'waits, not over at once');
    expect(find.textContaining('Updating', findRichText: true), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(catalog.cardRequests, hasLength(4), reason: 'the automatic one stopped after its first; then all 3');
    expect(find.byKey(const ValueKey('price-pull-dim')), findsNothing);
    expect(find.textContaining('Updating', findRichText: true), findsNothing);
  });

  testWidgets('a pull over the automatic update, stopped at once, asks no other card (0.30.0)', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.binder);
    final gate = Completer<void>();
    final catalog = FakeCatalog([furret, pika, noPrice])..cardGate = gate.future;
    await pump(tester, collectionScreen(), catalog: catalog, settle: false);
    await tester.fling(find.byType(PullArea), const Offset(0, 400), 1000);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    await tester.tap(find.byKey(const ValueKey('price-pull-dim')));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(catalog.cardRequests, hasLength(1));
    expect(find.textContaining('Updating', findRichText: true), findsNothing);
  });

  test('an automatic update cut off offline retries silently too (0.30.0)', () async {
    final catalog = FakeCatalog([furret, pika, noPrice])..failAfter = 1;
    final c = ProviderContainer(overrides: [
      collectionRepositoryProvider.overrideWithValue(repo),
      settingsRepositoryProvider.overrideWithValue(settingsRepo),
      initialSettingsProvider.overrideWithValue(await settingsRepo.load()),
      catalogProvider.overrideWithValue(catalog),
      exchangeRateSourceProvider.overrideWithValue(rates),
    ]);
    addTearDown(c.dispose);
    final running = <bool>[];
    c.listen(priceRefreshProvider(col), (_, s) => s.running ? running.add(s.silent) : null);
    await c.read(priceRefreshProvider(col).notifier).refresh();
    expect(c.read(priceRefreshProvider(col)).result!.failed, 2);
    catalog.failAfter = null;
    c.read(catalogOfflineProvider.notifier).tryAgain();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(c.read(priceRefreshProvider(col)).result!.failed, 0);
    expect(running, isNotEmpty);
    expect(running, everyElement(isTrue));
  });

  testWidgets('Home: a pull down updates every collection\'s prices (user, 0.26.0)', (tester) async {
    final catalog = FakeCatalog([furret, pika, noPrice]);
    await pump(tester, const MaterialApp(home: HomeScreen()), catalog: catalog);
    catalog.cardRequests.clear();
    await tester.fling(find.text('Binder'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(catalog.cardRequests, hasLength(3));
  });

  testWidgets('Home: the pull counts every collection\'s cards; a tap stops it (user, 0.26.2)', (tester) async {
    final other = await repo.createCollection('Other');
    await repo.addCard(other, pika, CardVariant.normal);
    final catalog = FakeCatalog([furret, pika, noPrice]);
    await pump(tester, const MaterialApp(home: HomeScreen()), catalog: catalog);
    final gate = Completer<void>();
    catalog
      ..cardRequests.clear()
      ..cardGate = gate.future;
    await tester.fling(find.text('Binder'), const Offset(0, 400), 1000);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Binder's 4 copies and Other's 1 (user, 0.26.6: value · cards, then
    // the count).
    expect(find.descendant(of: find.byType(AppBar), matching: find.textContaining(RegExp(r' · 5 cards · Updating 0/4$'))), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('price-pull-dim')));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('price-pull-dim')), findsNothing);
    expect(find.textContaining('Updating'), findsNothing, reason: 'the line is back to value and cards');
    expect(find.textContaining(RegExp(r'^\$[\d.]+ · 5 cards$')), findsOneWidget);
    expect(catalog.cardRequests, hasLength(1), reason: 'no other card or collection asked after stopping');
  });

  testWidgets('Home offline: the pull stops at the first collection and says so (user, 0.26.4)', (tester) async {
    final zubat = testCard(id: 'sv1-41', localId: '41', name: 'Zubat', prices: const CardPrices(trend: 1));
    final other = await repo.createCollection('Other');
    await repo.addCard(other, zubat, CardVariant.normal);
    final catalog = FakeCatalog([furret, pika, noPrice, zubat]);
    await pump(tester, MaterialApp(builder: (_, child) => MessageHost(child: child!), home: const HomeScreen()), catalog: catalog);
    catalog
      ..cardRequests.clear()
      ..failWith = CatalogException('TCGdex unreachable: no route');
    await tester.fling(find.text('Binder'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(catalog.cardRequests, isNot(contains('sv1-41')), reason: 'no other collection asked');
    expect(find.byKey(const ValueKey('price-pull-dim')), findsNothing);
    // Red on Home's line as a collection's, no snack bar (user, 0.26.7):
    // Binder's 3 prints and Other's 1.
    expect(find.textContaining("Can't reach the card database"), findsNothing);
    expect(find.descendant(of: find.byType(AppBar), matching: find.byKey(const ValueKey('value-offline'))), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.textContaining(RegExp(r' · 5 cards · .*4 not updated$'), findRichText: true)), findsOneWidget);
    // Back online: Binder's retry on the offline tick gets its first card
    // and Home takes over, counting on from where it stopped, of the same
    // 4, no pull, no dim; no card asked twice (user, 0.26.9: it started
    // over from 0 and asked Binder's cards again).
    catalog
      ..failWith = null
      ..cardRequests.clear();
    final container = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
    final updates = <HomeUpdate>[];
    container.listen(homeUpdateProvider, (_, u) => u == null ? null : updates.add(u));
    container.read(catalogOfflineProvider.notifier).tryAgain();
    await tester.pumpAndSettle();
    expect(updates, isNotEmpty, reason: 'Home took over');
    expect(updates.every((u) => u.total == 4), isTrue, reason: 'the same count goes on: $updates');
    expect([for (final u in updates) u.doneBefore], orderedEquals([0, 0, 3]), reason: 'Binder\'s 3 left, then Other: $updates');
    expect(catalog.cardRequests.toSet(), hasLength(catalog.cardRequests.length), reason: 'none twice: ${catalog.cardRequests}');
    expect(catalog.cardRequests, contains('sv1-41'), reason: 'Other, never asked, is updated now');
    expect(find.byKey(const ValueKey('price-pull-dim')), findsNothing);
    expect(find.byKey(const ValueKey('value-offline')), findsNothing);
    expect(find.textContaining('Updating', findRichText: true), findsNothing);
  });

  testWidgets('value lines: amount and status share one baseline (user, 0.26.7)', (tester) async {
    await pump(tester, collectionScreen(), catalog: FakeCatalog([furret, pika, noPrice])..failWith = CatalogException('No connection'));
    final line = find.byKey(const ValueKey('collection-value'));
    expect(find.descendant(of: line, matching: find.byKey(const ValueKey('value-offline'))), findsOneWidget);
    // The cloud is a WidgetSpan: its Icon draws one more RichText inside.
    final paragraphs = find.descendant(of: line, matching: find.byType(RichText));
    final texts = [for (final e in paragraphs.evaluate()) (e.widget as RichText).text.toPlainText()];
    expect(texts.where((t) => t.startsWith(r'$') && t.contains('3 not updated')), hasLength(1), reason: 'one paragraph: $texts');
  });

  testWidgets('card page: a pull down asks for the card again and saves its price (user, 0.26.0)', (tester) async {
    final owned = (await repo.cards(col)).firstWhere((c) => c.ref.name == 'Pikachu');
    final catalog = FakeCatalog([furret, testCard(id: 'sv1-25', localId: '25', name: 'Pikachu', prices: const CardPrices(trend: 4)), noPrice]);
    await pump(tester, MaterialApp(home: CardDetailScreen.owned(owned)), catalog: catalog);
    catalog.cardRequests.clear();
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(catalog.cardRequests, ['sv1-25']);
    expect((await repo.prices.latest([owned.ref.key]))[owned.ref.key]!.trend, 4);
  });

  testWidgets('prices not updated: the value bar shows the cloud (user, 0.21.0)', (tester) async {
    await pump(tester, collectionScreen(), catalog: FakeCatalog([furret, pika, noPrice])..failWith = CatalogException('No connection'));
    expect(find.textContaining('not updated'), findsOneWidget);
    expect(find.byKey(const ValueKey('value-offline')), findsOneWidget);
    // Cut (the test font is wide): one ⌄ for the whole status, not one per
    // part (user, 0.26.4).
    expect(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.expand_more)), findsOneWidget);
  });

  test('offline: one request, then the cards left are asked again on the offline ticks (user, 0.22.2)', () async {
    final catalog = FakeCatalog([furret, pika, noPrice])..failWith = CatalogException('TCGdex unreachable: no route');
    final c = ProviderContainer(overrides: [
      collectionRepositoryProvider.overrideWithValue(repo),
      settingsRepositoryProvider.overrideWithValue(settingsRepo),
      initialSettingsProvider.overrideWithValue(await settingsRepo.load()),
      catalogProvider.overrideWithValue(catalog),
      exchangeRateSourceProvider.overrideWithValue(rates),
    ]);
    addTearDown(c.dispose);
    final refresh = c.read(priceRefreshProvider(col).notifier);
    await refresh.refresh();
    expect(catalog.cardRequests, hasLength(1));
    expect(c.read(priceRefreshProvider(col)).result!.failed, 3);
    expect(c.read(catalogOfflineProvider), 0);

    // Still offline: a quiet try, nothing changes on screen.
    catalog.cardRequests.clear();
    final before = c.read(priceRefreshProvider(col));
    c.read(catalogOfflineProvider.notifier).tryAgain();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(catalog.cardRequests, hasLength(1));
    expect(identical(c.read(priceRefreshProvider(col)), before), isTrue);

    // Back online: the three cards are fetched and the offline state ends.
    catalog
      ..failWith = null
      ..cardRequests.clear();
    c.read(catalogOfflineProvider.notifier).tryAgain();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(catalog.cardRequests, hasLength(3));
    expect(c.read(priceRefreshProvider(col)).result!.failed, 0);
    expect(c.read(catalogOfflineProvider), isNull);
  });

  test('back online midway: a collection counts on from where it stopped, "2/3" not "1/2" (user, 0.26.10)', () async {
    final catalog = FakeCatalog([furret, pika, noPrice])..failAfter = 1;
    final c = ProviderContainer(overrides: [
      collectionRepositoryProvider.overrideWithValue(repo),
      settingsRepositoryProvider.overrideWithValue(settingsRepo),
      initialSettingsProvider.overrideWithValue(await settingsRepo.load()),
      catalogProvider.overrideWithValue(catalog),
      exchangeRateSourceProvider.overrideWithValue(rates),
    ]);
    addTearDown(c.dispose);
    await c.read(priceRefreshProvider(col).notifier).refresh(force: true);
    final left = c.read(priceRefreshProvider(col)).result!.failed;
    expect(left, inInclusiveRange(1, 2));
    catalog.failAfter = null;
    final seen = <(int, int)>[];
    c.listen(priceRefreshProvider(col), (_, s) => s.running ? seen.add((s.done, s.total)) : null);
    c.read(catalogOfflineProvider.notifier).tryAgain();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(c.read(priceRefreshProvider(col)).result!.failed, 0);
    expect(seen, isNotEmpty);
    expect(seen.every((s) => s.$2 == 3 && s.$1 > 3 - left), isTrue, reason: '$seen');
    expect(seen.last, (3, 3));
  });

  testWidgets('a card nobody owns, offline: Add is never greyed; a tap says why it can\'t (user, 0.23.1)', (tester) async {
    final catalog = FakeCatalog([furret, pika, noPrice])..failWith = CatalogException('TCGdex unreachable: no route');
    await pump(tester, MaterialApp(builder: (_, child) => MessageHost(child: child!), home: CardDetailScreen(card: testCard(id: 'sv1-41', localId: '41', name: 'Zubat').ref)),
        catalog: catalog);
    final add = tester.widget<FilledButton>(find.byKey(const ValueKey('bar-add')));
    expect(add.onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('bar-add')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining("Can't reach the card database"), findsWidgets);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('prices updated: no cloud in the value bar', (tester) async {
    await pump(tester, collectionScreen());
    expect(find.byKey(const ValueKey('value-offline')), findsNothing);
  });

  testWidgets('sort by price puts the most valuable first', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.list, sort: CardSort.price);
    await pump(tester, collectionScreen());
    final y = {
      for (final n in ['Pikachu', 'Furret', 'Rare thing']) n: tester.getTopLeft(find.text(n)).dy,
    };
    expect(y['Pikachu']! < y['Furret']! && y['Furret']! < y['Rare thing']!, isTrue, reason: '$y');
    expect(find.text(r'$4.50'), findsOneWidget, reason: 'price in the list row, on its own line');
  });

  /// All a view can show off at once, or on again: what Minimize was.
  Future<void> toggleMinimize(WidgetTester tester, {bool settle = true}) async {
    final c = (await repo.collections()).single;
    final off = c.display.shown(c.view).isEmpty;
    await repo.updateGallerySettings(col, display: c.display.withShown(c.view, off ? CardDetail.of(c.view) : const {}));
    ProviderScope.containerOf(tester.element(find.byType(CollectionScreen))).invalidate(collectionsProvider);
    if (settle) await tester.pumpAndSettle();
  }

  /// [measure] on each frame after all is turned off (the read is real IO:
  /// let in between frames).
  Future<List<double>> glide(WidgetTester tester, double Function() measure) async {
    await toggleMinimize(tester, settle: false);
    final seen = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 20));
      seen.add(measure());
    }
    await tester.pumpAndSettle();
    return seen;
  }

  testWidgets('prices show in every view until turned off (user, 0.30.0)', (tester) async {
    await db.execute('UPDATE collections SET show_prices = 0'); // turned off before 0.30.0
    for (final v in GalleryView.values) {
      await repo.updateGallerySettings(col, view: v, sort: CardSort.price);
      await pump(tester, KeyedSubtree(key: ValueKey(v), child: collectionScreen()));
      expect(find.textContaining(r'$4.50'), findsWidgets, reason: '$v');
      await tester.tap(find.byTooltip('Display options'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Price')).selected, isTrue, reason: '$v');
      expect(find.text('Minimize'), findsNothing);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
    }
  });

  Future<void> chip(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(FilterChip, label));
    await tester.pumpAndSettle();
  }

  testWidgets('each view of each collection keeps its own Show and Size (user)', (tester) async {
    final other = await repo.createCollection('Other', view: GalleryView.list);
    await repo.addCard(other, pika, CardVariant.normal);
    await repo.updateGallerySettings(col, view: GalleryView.list);
    await pump(tester, collectionScreen());
    await tester.tap(find.byTooltip('Display options'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Large'));
    // Two taps with no time to save between them: both count.
    await tester.tap(find.widgetWithText(FilterChip, 'Price'));
    await tester.tap(find.widgetWithText(FilterChip, 'Rarity'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CardTile).first).width, 96, reason: 'changes behind the open sheet');
    expect(find.text(r'$4.50'), findsNothing);
    await tester.tap(find.byTooltip('Single card'));
    await tester.pumpAndSettle();
    expect(find.text('View: Single card'), findsOneWidget, reason: 'the sheet stays open');
    expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Price')).selected, isTrue);
    final cols = await repo.collections();
    expect(cols.first.display.shown(GalleryView.list), {CardDetail.set, CardDetail.variant});
    expect(cols.first.display.shown(GalleryView.single), CardDetail.of(GalleryView.single));
    expect(cols.last.display.toJson(), const Display().toJson(), reason: 'the other collection as it was');
  });

  testWidgets('the sheet glides to its new height as the view changes, up and down (user, 0.39.1)', (tester) async {
    await pump(tester, collectionScreen());
    // Room for List's whole sheet: at its greatest height it stops short.
    tester.view.physicalSize = const Size(1080, 3400);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Display options'));
    await tester.pumpAndSettle();
    double top() => tester.getRect(find.byType(BottomSheet)).top;
    for (final to in ['List', 'Grid']) {
      final before = top();
      await tester.tap(find.byTooltip(to));
      final seen = <double>[];
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 20));
        seen.add(top());
      }
      await tester.pumpAndSettle();
      final after = top();
      expect(tester.takeException(), isNull);
      expect((after - before).abs(), greaterThan(20), reason: to);
      final low = before < after ? before : after, high = before < after ? after : before;
      expect(seen.where((t) => t > low + 1 && t < high - 1).length, greaterThan(2), reason: '$to, not snapped: $seen');
      final steps = [before, ...seen];
      for (var i = 1; i < steps.length; i++) {
        expect((steps[i] - steps[i - 1]) * (after - before), greaterThanOrEqualTo(-1e-6), reason: '$to, one way only: $seen');
      }
    }
  });

  for (final v in GalleryView.values) {
    testWidgets('${v.label}: Page number only where there are pages; turned off, the rest stays (user)', (tester) async {
      await repo.updateGallerySettings(col, view: v, sort: CardSort.price);
      await pump(tester, collectionScreen());
      final count = v == GalleryView.binder ? '1 of 1' : '1 of 3';
      final paged = v != GalleryView.grid && v != GalleryView.list;
      expect(find.text(count), paged ? findsOneWidget : findsNothing);
      await tester.tap(find.byTooltip('Display options'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, 'Page number'), paged ? findsOneWidget : findsNothing);
      if (!paged) return;
      await chip(tester, 'Page number');
      expect(find.text(count), findsNothing);
      expect(find.byTooltip(RegExp('^Next')), findsNothing, reason: 'its arrows go too');
      expect(find.text(r'$4.50'), findsOneWidget);
    });
  }

  for (final landscape in [false, true]) {
    for (final view in [GalleryView.single, GalleryView.coverFlow, GalleryView.list]) {
      testWidgets('${view.label}${landscape ? ', landscape' : ''}: each line goes on its own, one or several variants', (tester) async {
        await repo.addCard(col, furret, CardVariant.reverse);
        await repo.updateGallerySettings(col, view: view, sort: CardSort.name);
        await pump(tester, collectionScreen());
        if (landscape) {
          tester.view.physicalSize = const Size(2400, 1080);
          await tester.pumpAndSettle();
        }
        for (final size in view == GalleryView.list ? ListSize.values : [ListSize.medium]) {
          for (final d in CardDetail.of(view)) {
            for (final shown in [{d}, CardDetail.of(view).difference({d})]) {
              await repo.updateGallerySettings(col, display: Display(listSize: size).withShown(view, shown));
              ProviderScope.containerOf(tester.element(find.byType(CollectionScreen))).invalidate(collectionsProvider);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: '$size $shown');
              final price = find.textContaining(r'$0.30');
              expect(price, shown.contains(CardDetail.price) ? findsOneWidget : findsNothing, reason: '$size $shown');
              if (size != ListSize.details) {
                expect(find.textContaining('136/189'), shown.contains(CardDetail.set) ? findsOneWidget : findsNothing, reason: '$size $shown');
                expect(find.textContaining('2 variants'), shown.contains(CardDetail.variant) ? findsOneWidget : findsNothing, reason: '$size $shown');
              }
            }
          }
        }
      });
    }
  }

  group('settings glide, not snap (user, 0.39.2)', () {
    /// [measure] on each frame after [display] is saved.
    Future<List<double>> change(WidgetTester tester, Display display, double Function() measure) async {
      await repo.updateGallerySettings(col, display: display);
      ProviderScope.containerOf(tester.element(find.byType(CollectionScreen))).invalidate(collectionsProvider);
      final seen = [measure()];
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull);
        seen.add(measure());
      }
      await tester.pumpAndSettle();
      return seen;
    }

    void glided(List<double> seen) {
      final a = seen.first, b = seen.last, low = a < b ? a : b, high = a < b ? b : a;
      expect(high - low, greaterThan(5), reason: '$seen');
      expect(seen.where((v) => v > low + 0.5 && v < high - 0.5).length, greaterThan(2), reason: 'not snapped: $seen');
      for (var i = 1; i < seen.length; i++) {
        expect((seen[i] - seen[i - 1]) * (b - a), greaterThanOrEqualTo(-1e-6), reason: 'one way only: $seen');
      }
    }

    Future<void> many() async {
      for (var i = 0; i < 60; i++) {
        await repo.addCard(col, testCard(id: 'sv2-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
      }
    }

    testWidgets('List: every size to the next', (tester) async {
      await repo.updateGallerySettings(col, view: GalleryView.list);
      await pump(tester, collectionScreen());
      double width() => tester.getSize(find.byType(CardTile).first).width;
      for (final size in [ListSize.large, ListSize.extraLarge, ListSize.details, ListSize.small, ListSize.medium]) {
        glided(await change(tester, Display(listSize: size), width));
        expect(width(), size.picture);
      }
    });

    testWidgets('List, scrolled down: the top card stays at the top', (tester) async {
      await many();
      await repo.updateGallerySettings(col, view: GalleryView.list, display: const Display(listSize: ListSize.small));
      await pump(tester, collectionScreen());
      tester.widget<ListView>(find.byType(ListView)).controller!.jumpTo(1500);
      await tester.pumpAndSettle();
      final list = tester.getRect(find.byType(ListView));
      final top = tester.widgetList<ListCardRow>(find.byType(ListCardRow)).firstWhere(
        (r) => tester.getRect(find.byWidget(r)).top >= list.top,
      ).card.first.id;
      Finder row() => find.byWidgetPredicate((w) => w is ListCardRow && w.card.first.id == top);
      final seen = await change(tester, const Display(listSize: ListSize.large), () => tester.getRect(row()).top - list.top);
      expect(seen.every((y) => y >= 0 && y < 160), isTrue, reason: 'a row lower at most: $seen');
    });

    testWidgets('Grid: tiles glide to their new places; scrolled down, the top card stays in view', (tester) async {
      await many();
      await pump(tester, collectionScreen());
      double width() => tester.getSize(find.byType(CardTile).first).width;
      glided(await change(tester, const Display(gridSize: GridSize.extraLarge), width));
      glided(await change(tester, const Display(gridSize: GridSize.small), width));
      tester.widget<GridView>(find.byType(GridView)).controller!.jumpTo(300);
      await tester.pumpAndSettle();
      final grid = tester.getRect(find.byType(GridView));
      final top = tester.widgetList<CardTile>(find.byType(CardTile)).firstWhere(
        (t) => tester.getRect(find.byWidget(t)).bottom > grid.top + 1,
      ).card.id;
      await change(tester, const Display(gridSize: GridSize.large), () => 0);
      final now = tester.getRect(find.byWidgetPredicate((w) => w is CardTile && w.card.id == top));
      expect(now.overlaps(grid), isTrue);
      await tester.drag(find.byType(GridView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'scrolls on from there');
    });

    for (final view in [GalleryView.list, GalleryView.single, GalleryView.coverFlow]) {
      testWidgets('${view.label}: Set and number fades out beside the rarity', (tester) async {
        final rare = testCard(id: 'sv3-7', localId: '7', name: 'A rare one');
        await repo.addCard(col, CatalogCard(ref: rare.ref, setName: 'Obsidian', setOfficialCount: 197, rarity: 'Uncommon', variants: rare.variants), CardVariant.normal);
        await repo.updateGallerySettings(col, view: view, sort: CardSort.name);
        await pump(tester, collectionScreen());
        double opacity() {
          final old = find.textContaining('Obsidian');
          if (old.evaluate().isEmpty) return 0;
          return tester.widget<FadeTransition>(find.ancestor(of: old, matching: find.byType(FadeTransition)).first).opacity.value;
        }
        final seen = await change(tester, const Display().withShown(view, CardDetail.of(view).difference({CardDetail.set})), opacity);
        expect(seen.first, 1);
        expect(seen.last, 0);
        expect(seen.where((v) => v > 0.05 && v < 0.95).length, greaterThan(2), reason: '$seen');
        expect(find.text('Uncommon'), findsOneWidget);
      });
    }

    testWidgets('a new order fades in, as a new view does', (tester) async {
      await pump(tester, collectionScreen());
      double opacity() => tester.widget<FadeTransition>(find.descendant(of: find.byType(RevealGroup), matching: find.byType(FadeTransition)).first).opacity.value;
      expect(opacity(), 1);
      await repo.updateGallerySettings(col, sort: CardSort.name);
      final seen = await change(tester, const Display(), opacity);
      expect(seen.where((v) => v < 0.9).length, greaterThan(5), reason: '$seen');
      expect(seen.last, 1);
    });
  });

  testWidgets('Grid: sizes; a pinch to one picks it, to another lasts until one is picked', (tester) async {
    await pump(tester, collectionScreen());
    double width() => tester.getSize(find.byType(CardTile).first).width;
    Future<void> pinch(double from, double to) async {
      final centre = tester.getCenter(find.byType(GridView));
      final a = await tester.startGesture(centre - Offset(from, 0), pointer: 7);
      final b = await tester.startGesture(centre + Offset(from, 0), pointer: 8);
      for (var i = 1; i <= 10; i++) {
        final x = from + (to - from) * i / 10;
        await a.moveTo(centre - Offset(x, 0));
        await b.moveTo(centre + Offset(x, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
    }
    Future<GridSize> saved() async => (await repo.collections()).single.display.gridSize;

    final medium = width();
    await pinch(40, 140);
    expect(await saved(), GridSize.extraLarge);
    expect(width(), greaterThan(medium * 1.9));
    await pinch(140, 40);
    expect(await saved(), GridSize.extraLarge, reason: 'six across is none of the sizes');
    expect(width(), lessThan(medium));
    await tester.tap(find.byTooltip('Display options'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Extra large')).selected, isFalse);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Extra large'));
    await tester.pumpAndSettle();
    expect(width(), greaterThan(medium * 1.9));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Medium'));
    await tester.pumpAndSettle();
    expect(width(), medium);
  });

  testWidgets('Grid: Minimize hides price and quantity badges (user, 0.30.0)', (tester) async {
    await pump(tester, collectionScreen());
    expect(find.text('×2'), findsOneWidget);
    await toggleMinimize(tester);
    expect(find.text('×2'), findsNothing);
    expect(find.byType(PriceBadge), findsNothing);
    expect(find.textContaining(r'$5.10', findRichText: true), findsOneWidget, reason: 'the collection value stays');
    await toggleMinimize(tester);
    expect(find.text('×2'), findsOneWidget);
    expect(find.text(r'$4.50'), findsOneWidget);
  });

  testWidgets('price and quantity badges are as large as their card, and glide with it (user, 0.40.0)', (tester) async {
    await pump(tester, collectionScreen());
    double card() => tester.getSize(find.ancestor(of: find.text('×2'), matching: find.byType(CardTile))).width;
    double height(Finder f) => tester.getRect(f).height;
    final copies = find.byType(QuantityBadge), price = find.ancestor(of: find.text(r'$0.30'), matching: find.byType(PriceBadge));
    final medium = (card: card(), copies: height(copies), price: height(price));
    Future<void> size(GridSize s) async {
      await repo.updateGallerySettings(col, display: Display(gridSize: s));
      ProviderScope.containerOf(tester.element(find.byType(CollectionScreen))).invalidate(collectionsProvider);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final by = (card() / 96).clamp(0.85, 2.0) / (medium.card / 96);
        expect(height(copies), closeTo(medium.copies * by, 0.5), reason: '$s, frame $i');
        expect(height(price), closeTo(medium.price * by, 0.5), reason: '$s, frame $i');
      }
      await tester.pumpAndSettle();
    }

    await size(GridSize.extraLarge);
    expect(height(copies), greaterThan(medium.copies * 1.8));
    await size(GridSize.small);
    expect(height(copies), closeTo(medium.copies * 0.85 / (medium.card / 96), 0.5), reason: 'still legible');
  });

  testWidgets('Binder: Minimize hides badges and the page count, the page gliding (user, 0.30.0)', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.binder);
    await pump(tester, collectionScreen());
    double top() => tester.getRect(find.byType(CardTile).first).top;
    expect(find.text('1 of 1'), findsOneWidget);
    final before = top();
    final seen = await glide(tester, top);
    final after = top();
    for (final s in ['1 of 1', '×2', r'$4.50']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.byTooltip('Next page'), findsNothing);
    expect(after, greaterThan(before), reason: 'centred in the room the count left');
    expect(seen.where((t) => t > before + 1 && t < after - 1), isNotEmpty, reason: 'not snapped: $seen');
  });

  testWidgets('List: Minimize leaves the picture, as large, and the name, gliding (user, 0.31.1)', (tester) async {
    await repo.addCard(col, furret, CardVariant.reverse);
    await repo.updateGallerySettings(col, view: GalleryView.list);
    await pump(tester, collectionScreen());
    expect(find.byTooltip('One more'), findsNothing, reason: 'no stepper (user)');
    double width() => tester.getSize(find.byType(CardTile).first).width;
    expect(width(), 64);
    double height() => tester.getSize(find.byType(ListCardRow).first).height;
    final before = height();
    final seen = await glide(tester, height);
    expect(width(), 64);
    expect(height(), lessThan(before));
    expect(seen.where((h) => h > height() + 1 && h < before - 1), isNotEmpty, reason: 'not snapped: $seen');
    for (final s in [r'$4.50', '2 variants', 'Darkness', 'Normal']) {
      expect(find.textContaining(s), findsNothing, reason: s);
    }
    expect(find.text('Furret'), findsOneWidget);
    await tester.tap(find.text('Pikachu'));
    await tester.pumpAndSettle();
    expect(find.byType(CardDetailScreen), findsOneWidget);
  });

  testWidgets('List: a card in several variants is one row; the popup is Cover flow\'s; picking takes them all', (tester) async {
    await repo.addCard(col, testCard(prices: const CardPrices(trend: 0.2, avg7: 0.25, avg30: 0.22, trendHolo: 2)), CardVariant.reverse);
    final catalog = FakeCatalog([testCard(prices: const CardPrices(trend: 0.2, trendHolo: 2)), pika, noPrice]);
    List<String> popupTexts() => [
      for (final t in tester.widgetList<Text>(find.descendant(of: find.byKey(const ValueKey('variants-popup')), matching: find.byType(Text)))) t.data!,
    ];
    final seen = <GalleryView, List<String>>{};
    for (final v in [GalleryView.coverFlow, GalleryView.single, GalleryView.list]) {
      await repo.updateGallerySettings(col, view: v, sort: CardSort.name);
      await pump(tester, KeyedSubtree(key: ValueKey(v), child: collectionScreen()), catalog: catalog);
      expect(find.text(r'$0.30 – $3.00 each'), findsOneWidget, reason: '$v');
      await tester.tapAt(tester.getCenter(find.text('2 variants · ×3')));
      await tester.pumpAndSettle();
      seen[v] = popupTexts();
      await tester.tapAt(const Offset(20, 700));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('variants-popup')), findsNothing);
    }
    expect(seen[GalleryView.list], seen[GalleryView.coverFlow]);
    expect(seen[GalleryView.list], seen[GalleryView.single]);
    expect(seen[GalleryView.list], containsAllInOrder(['Variant', 'Copies', 'Price each']));
    expect(find.text('Furret'), findsOneWidget);
    await tester.longPress(find.text('Furret'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('select-remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove').last);
    await tester.pumpAndSettle();
    expect((await repo.cards(col)).map((c) => c.ref.name), isNot(contains('Furret')));
  });

  testWidgets('Single card, landscape: Minimize glides the card to the middle (user, 0.30.0)', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.single, sort: CardSort.price);
    await pump(tester, collectionScreen());
    tester.view.physicalSize = const Size(2400, 1080);
    await tester.pumpAndSettle();
    double x() => tester.getCenter(find.byType(CardTile).first).dx;
    final before = x();
    final seen = await glide(tester, x);
    final after = x();
    expect(tester.takeException(), isNull);
    expect(find.text('1 of 3'), findsNothing);
    expect(after, closeTo(2400 / tester.view.devicePixelRatio / 2, 1));
    expect(seen.where((v) => v > before + 1 && v < after - 1).length, greaterThan(3), reason: 'not snapped: $seen');
    await toggleMinimize(tester);
    expect(x(), closeTo(before, 0.5));
  });

  for (final view in [GalleryView.single, GalleryView.coverFlow]) {
    testWidgets('${view.label}: a card in several variants shows once; a tap opens the breakdown', (tester) async {
      await repo.addCard(
        col,
        testCard(prices: const CardPrices(trend: 0.2, avg7: 0.25, avg30: 0.22, trendHolo: 2)),
        CardVariant.reverse,
      );
      await repo.updateGallerySettings(col, view: view, sort: CardSort.name);
      final catalog = FakeCatalog([testCard(prices: const CardPrices(trend: 0.2, trendHolo: 2)), pika, noPrice]);
      await pump(tester, collectionScreen(), catalog: catalog);
      expect(find.text('1 of 3'), findsOneWidget, reason: 'Furret counts once');
      expect(
        tester.getRect(find.text('1 of 3')).top - tester.getRect(find.byType(OwnedPriceLine)).bottom,
        greaterThanOrEqualTo(12),
        reason: 'set apart from the details (user)',
      );
      expect(find.textContaining('· 136/189 · EN'), findsOneWidget);
      expect(find.text(r'$0.30 – $3.00 each'), findsOneWidget);
      final line = find.text('2 variants · ×3');
      await tester.tapAt(tester.getCenter(line));
      await tester.pumpAndSettle();
      final popup = find.byKey(const ValueKey('variants-popup'));
      Finder inPopup(String s) => find.descendant(of: popup, matching: find.text(s));
      for (final s in ['Variant', 'Copies', 'Price each', 'Normal', '×2', r'$0.30', 'Reverse holo', '×1', r'$3.00']) {
        expect(inPopup(s), findsOneWidget, reason: s);
      }
      expect(tester.getCenter(popup).dx, closeTo(tester.view.physicalSize.width / tester.view.devicePixelRatio / 2, 1));
      expect(find.byType(CardDetailScreen), findsNothing);
      await tester.tapAt(const Offset(20, 300));
      await tester.pumpAndSettle();
      expect(popup, findsNothing);
      expect(find.byType(CardDetailScreen), findsNothing, reason: 'the tap only closed the popup');
      // The rest of the text still opens the card page.
      await tester.tapAt(tester.getCenter(find.text('Furret').first));
      await tester.pumpAndSettle();
      expect(find.byType(CardDetailScreen), findsOneWidget);
    });

    testWidgets('${view.label}: one variant says "each" only for several copies; no link', (tester) async {
      await repo.updateGallerySettings(col, view: view, sort: CardSort.price);
      await pump(tester, collectionScreen());
      expect(find.text(r'$4.50'), findsOneWidget, reason: 'one Pikachu');
      expect(find.widgetWithText(TextButton, r'$4.50'), findsNothing);
      tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(1);
      await tester.pumpAndSettle();
      expect(find.text(r'$0.30 each'), findsOneWidget, reason: 'two Furret');
      expect(find.textContaining('Normal · EN · ×2'), findsOneWidget);
    });

    testWidgets('${view.label}: Minimize hides all text and is kept', (tester) async {
      await repo.updateGallerySettings(col, view: view, sort: CardSort.price);
      await pump(tester, collectionScreen());
      double cardWidth() => tester.getSize(find.byType(CardImage).last).width;
      final before = cardWidth();
      await toggleMinimize(tester);
      expect((await repo.collections()).single.display.shown(view), isEmpty);
      for (final s in ['Pikachu', r'$4.50', '1 of 3']) {
        expect(find.text(s), findsNothing, reason: s);
      }
      if (view == GalleryView.coverFlow) expect(cardWidth(), greaterThan(before), reason: 'larger cards (user)');
      await toggleMinimize(tester);
      expect(find.text('1 of 3'), findsOneWidget);
    });
  }

  testWidgets('Cover flow stays on its card when the phone turns', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.coverFlow, sort: CardSort.name);
    await pump(tester, collectionScreen());
    tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(1);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(2400, 1080);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('2 of 3'), findsOneWidget);
    // Minimize glides the cards without a new pager.
    final pager = tester.widget<PageView>(find.byType(PageView)).controller;
    await toggleMinimize(tester);
    expect(tester.widget<PageView>(find.byType(PageView)).controller, same(pager));
    await toggleMinimize(tester);
    expect(find.text('2 of 3'), findsOneWidget);
  });

  testWidgets('Single card, portrait: Minimize glides the card to its new size (0.25.1)', (tester) async {
    await repo.updateGallerySettings(col, view: GalleryView.single, sort: CardSort.price);
    await pump(tester, collectionScreen());
    double cardTop() => tester.getRect(find.byType(CardTile).first).top;
    expect(find.text(r'$4.50'), findsOneWidget, reason: 'just the price');
    expect(
      tester.getCenter(find.byType(OwnedPriceLine)).dx,
      closeTo(tester.getCenter(find.byType(CardTile).first).dx, 1),
      reason: 'centred under the card',
    );
    final before = cardTop();
    final tops = await glide(tester, cardTop);
    final after = cardTop();
    expect(tops.where((t) => t > before + 1 && t < after - 1), isNotEmpty, reason: 'on its way, not snapped: $tops');
  });

  testWidgets('value screen lists the most valuable cards; a card opens its card page with its history', (tester) async {
    await pump(tester, collectionScreen());
    // The amount, at the line's start: View and Sort beside the title cut
    // the rest in the test font.
    await tester.tapAt(tester.getRect(find.byKey(const ValueKey('collection-value'))).centerLeft + const Offset(4, 0));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionValueScreen), findsOneWidget);
    expect(find.text('Most valuable'), findsOneWidget);
    expect(find.text(r'$0.60'), findsOneWidget, reason: 'Furret ×2');
    await tester.tap(find.text('Pikachu'));
    await tester.pumpAndSettle();
    expect(find.byType(CardDetailScreen), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('headline-price'))).data, r'$4.50');
    await tester.tap(find.text('Since you added it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('fills in as prices are saved'), findsOneWidget, reason: 'one day only');
    // The tab is kept, for every card and across launches (user, 0.19.6).
    expect((await settingsRepo.load()).priceHistoryTab, isTrue);
    await leavePage(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pikachu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('fills in as prices are saved'), findsOneWidget, reason: 'opens on the kept tab');
    await tester.tap(find.text('Market, last 30 days'));
    await tester.pumpAndSettle();
    expect((await settingsRepo.load()).priceHistoryTab, isFalse);
  });

  testWidgets('the card page shows the price even when the collection is minimized', (tester) async {
    await repo.updateGallerySettings(col, display: Display.minimized);
    await pump(tester, collectionScreen());
    expect(find.text(r'$4.50'), findsNothing);
    await tester.tap(find.bySemanticsLabel(RegExp('^Pikachu')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('headline-price'))).data, r'$4.50');
  });

  testWidgets('card page offline: the stored price, "Offline" on Price\'s header; it fades in and out, a tap explains; nothing moves (user, 0.21.5, 0.37.12)', (tester) async {
    await pump(tester, collectionScreen());
    final catalog = FakeCatalog([furret, pika, noPrice])..failWith = CatalogException('No connection');
    final owned = (await repo.cards(col)).firstWhere((c) => c.ref.name == 'Pikachu');
    // One scope: the page shares TCGdex answers through catalogCardProvider,
    // which a nested scope's catalog would not reach (0.18.1).
    await pump(tester, MaterialApp(builder: (_, child) => MessageHost(child: child!), home: CardDetailScreen.owned(owned)), catalog: catalog);
    expect(tester.widget<Text>(find.byKey(const ValueKey('headline-price'))).data, r'$4.50');
    expect(find.textContaining('need a connection'), findsNothing);
    final chip = find.byKey(const ValueKey('price-offline'));
    expect(chip, findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('section-price')), matching: chip), findsOneWidget, reason: 'on Price\'s header');
    expect(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.cloud_off)), findsNothing);
    final headerHeight = tester.getSize(find.byKey(const ValueKey('section-price'))).height;
    final priceTop = tester.getTopLeft(find.byKey(const ValueKey('headline-price'))).dy;
    expect(find.byKey(const ValueKey('bar-add')), findsOneWidget);
    await tester.tap(chip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Offline: showing saved price data'), findsOneWidget);
    expect(find.text('Try again'), findsNothing, reason: 'pulling down does that');
    double opacity() => tester
        .widget<FadeTransition>(find.ancestor(of: chip, matching: find.byType(FadeTransition)).first)
        .opacity
        .value;
    final container = ProviderScope.containerOf(tester.element(find.byType(CardDetailScreen)));
    Future<void> fades(String when) async {
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(opacity(), allOf(greaterThan(0), lessThan(1)), reason: when);
      await tester.pumpAndSettle();
    }

    catalog.failWith = null;
    container.read(catalogOfflineProvider.notifier).tryAgain();
    await fades('going');
    expect(chip, findsNothing);
    catalog.failWith = CatalogException('No connection');
    container.read(catalogOfflineProvider.notifier).failed();
    await fades('coming');
    expect(opacity(), 1);
    catalog.failWith = null;
    container.read(catalogOfflineProvider.notifier).answered();
    await tester.pumpAndSettle();
    expect(chip, findsNothing, reason: 'back online: the chip goes');
    expect(tester.getSize(find.byKey(const ValueKey('section-price'))).height, headerHeight, reason: 'the header kept its height');
    expect(tester.getTopLeft(find.byKey(const ValueKey('headline-price'))).dy, priceTop, reason: 'nothing moved');
  });

  testWidgets('owned card page draws whole before TCGdex answers: kept variants and prices (user, 0.18.1)', (tester) async {
    await pump(tester, collectionScreen());
    final owned = (await repo.cards(col)).firstWhere((c) => c.ref.name == 'Pikachu');
    await repo.prices.saveDetails(testCard(
      id: 'sv1-25',
      localId: '25',
      name: 'Pikachu',
      variants: const [CardVariant.normal, CardVariant.reverse],
    ));
    final waiting = Completer<void>();
    final catalog = FakeCatalog([furret, pika, noPrice])..cardGate = waiting.future;
    await pump(tester, MaterialApp(home: CardDetailScreen.owned(owned)), catalog: catalog);
    expect(find.byKey(const ValueKey('variant-reverse')), findsOneWidget, reason: 'both variants, from the phone');
    expect(tester.widget<Text>(find.byKey(const ValueKey('headline-price'))).data, r'$4.50');
    waiting.complete();
    await tester.pumpAndSettle();
  });

  for (final history in [false, true]) {
    testWidgets('first card page after launch is whole in its first frame${history ? ', on Since you added it' : ''} (user, 0.36.2)', (tester) async {
      await pump(tester, collectionScreen());
      await repo.addCard(col, pika, CardVariant.reverse);
      await settingsRepo.save(const AppSettings().copyWith(priceHistoryTab: history));
      await tester.pumpWidget(const SizedBox());
      // A new launch: nothing has read every owned card yet, and reading
      // them takes a few frames, as on the phone.
      repo = _SlowOwned(db);
      await pump(tester, collectionScreen());
      await tester.tap(find.byWidgetPredicate((w) => w is CardTile && w.card.ref.name == 'Pikachu').first);
      final page = find.byType(CardDetailScreen);
      for (var k = 0; k < 200 && page.evaluate().isEmpty; k++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      Set<String> texts() => {
        for (final e in find.descendant(of: page.first, matching: find.byType(RichText)).evaluate())
          // Not the picture's placeholder: no network here.
          if (e.findAncestorWidgetOfExactType<CardImage>() == null) (e.widget as RichText).text.toPlainText(),
      };
      expect(page, findsWidgets);
      final first = texts();
      final charts = find.descendant(of: page.first, matching: find.byType(PriceChart));
      final points = history ? tester.widget<PriceChart>(charts).points.length : 0;
      expect(first, contains('Own ×2'));
      expect(first, isNot(contains('Not in a collection')));
      await tester.pumpAndSettle();
      expect(texts(), first, reason: 'nothing on the page changes after it');
      if (history) expect(points, tester.widget<PriceChart>(charts).points.length);
    });
  }

  testWidgets('variants not known yet: a spinner, not a guess that could change (user, 0.18.3)', (tester) async {
    await pump(tester, collectionScreen());
    final owned = (await repo.cards(col)).firstWhere((c) => c.ref.name == 'Pikachu');
    // Details kept before schema v9 have no variants.
    await db.update('card_details', {'variants': null});
    final waiting = Completer<void>();
    final catalog = FakeCatalog([furret, pika, noPrice])..cardGate = waiting.future;
    await pump(tester, MaterialApp(home: CardDetailScreen.owned(owned)), catalog: catalog, settle: false);
    expect(find.byKey(const ValueKey('own-waiting')), findsOneWidget, reason: 'before TCGdex answers');
    expect(find.byKey(const ValueKey('variants-waiting')), findsOneWidget);
    expect(find.byKey(const ValueKey('own-total')), findsNothing);
    waiting.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('own-total')), findsOneWidget);
    expect(find.byKey(ValueKey('own-${owned.variant.id}')), findsOneWidget, reason: 'pika has two variants');
    expect(find.byKey(const ValueKey('own-waiting')), findsNothing);
  });

  testWidgets('Collections list shows values; currency can be changed in Settings', (tester) async {
    await pump(tester, const CardTrackerApp());
    // Prices are fetched when the collection opens.
    await tester.tap(find.text('Binder'));
    await tester.pumpAndSettle();
    await leavePage(tester);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(ReorderableListView), matching: find.textContaining(r'$5.10')), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text(r'$5.10 · 4 cards')), findsOneWidget, reason: 'every collection\'s value and copies (0.26.6)');

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    // Below Appearance since 0.19.6: off the test's small screen (and not
    // built until scrolled to since 0.25.0's bar switch).
    await tester.scrollUntilVisible(find.text('Phone region (CAD)'), 200);
    await tester.pumpAndSettle();
    expect(find.textContaining('Showing'), findsNothing, reason: 'the dropdown says it (user, 0.38.1)');
    await tester.tap(find.text('Phone region (CAD)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USD').last);
    await tester.pumpAndSettle();
    expect((await settingsRepo.load()).currency, 'USD');
    expect(find.textContaining('Showing'), findsNothing);
    await leavePage(tester);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(ReorderableListView), matching: find.textContaining(r'$3.74')), findsOneWidget, reason: '3.40 EUR × 1.1, own symbol');
  });

  testWidgets('Settings says so while the picked currency has no rates yet', (tester) async {
    await pump(tester, const CardTrackerApp());
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Phone region (CAD)'), 200);
    expect(find.text('Showing EUR until CAD rates are downloaded'), findsOneWidget);
  });

  testWidgets('without rates (offline first start) prices show in euros', (tester) async {
    rates.fail = true;
    await pump(tester, collectionScreen());
    expect(find.textContaining('€3.40', findRichText: true), findsOneWidget);
  });

  testWidgets('card page: each variant row has its price; the chosen one is large, against the 30-day average',
      (tester) async {
    final card = testCard(
      id: 'sv1-77',
      localId: '77',
      prices: const CardPrices(trend: 0.2, avg1: 0.21, avg7: 0.22, avg30: 0.25, trendHolo: 1),
    );
    await repo.prices.saveRates(FakeRates.rates);
    var variant = CardVariant.normal;
    final facts = CardFacts.ofCatalog(card);
    await pump(
      tester,
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ListView(
              children: cardSections(facts: facts, variant: variant, onVariant: (v) => setState(() => variant = v)),
            ),
          ),
        ),
      ),
    );
    // Variant rows carry no price (user, 0.18.10).
    expect(find.byKey(const ValueKey('variant-reverse')), findsOneWidget);
    expect(find.text(r'$1.50'), findsNothing);
    String headline() => tester.widget<Text>(find.byKey(const ValueKey('headline-price'))).data!;
    expect(headline(), r'$0.30');
    expect(find.text('−20% vs 30-day avg'), findsOneWidget);
    expect(find.text('Normal · Cardmarket trend'), findsOneWidget, reason: 'one line (user, option B)');
    // The market chart for every card: four bars, the last the price now.
    expect(find.byType(PriceBars), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    // Not owned: no tab for saved prices (user).
    expect(find.text('Since you added it'), findsNothing);
    expect(find.text('Market, last 30 days'), findsOneWidget);
    // Variant rows carry no copies: the header's chips do.
    expect(find.text('None owned'), findsNothing);

    await tester.tap(find.text('Reverse holo'));
    await tester.pumpAndSettle();
    expect(headline(), r'$1.50');
    expect(find.text('Reverse holo · Cardmarket trend'), findsOneWidget);
  });

  testWidgets('card page of an owned card: copies by collection, and its saved prices', (tester) async {
    await repo.prices.saveRates(FakeRates.rates);
    await pump(
      tester,
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: cardSections(
              facts: CardFacts.ofCatalog(furret),
              variant: CardVariant.normal,
              onVariant: (_) {},
            ),
          ),
        ),
      ),
    );
    // Every copy of the card, not one row's.
    expect(find.text('Your 2 copies'), findsOneWidget);
    // No 1-day average stored: its slot is there anyway, so nothing jumps in later (user, 0.17.2).
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.descendant(of: find.byType(PriceBars), matching: find.text('–')), findsOneWidget);
    await tester.tap(find.text('Since you added it'));
    await tester.pumpAndSettle();
    expect(find.byType(PriceChart), findsOneWidget);
  });
}
