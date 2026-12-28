import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/search_sort.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/prices/search_prices.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/gallery/card_viewer.dart';
import 'package:kenjis_card_collection/ui/search_screen.dart';
import 'package:kenjis_card_collection/ui/catalog_offline.dart';
import 'package:kenjis_card_collection/ui/widgets/offline_band.dart';
import 'package:kenjis_card_collection/ui/widgets/error_view.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kenjis_card_collection/ui/card_detail_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// Find's tabs and sort.
void main() {
  late Database db;
  late CollectionRepository repo;
  late FakeCatalog catalog;
  final cheap = testCard(id: 'sv03-125', localId: '125', name: 'Charizard ex', prices: const CardPrices(trend: 1.5));
  final dear = testCard(id: 'base1-4', localId: '4', name: 'Charizard', prices: const CardPrices(trend: 412));
  final mid = testCard(id: 'pl4-1', localId: '1', name: 'Charizard', prices: const CardPrices(trend: 23));

  setUp(() async {
    SearchScreen.lastTab = SearchScreen.allCardsTab;
    SearchScreen.lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    catalog = FakeCatalog([cheap, dear, mid])..releaseOrder = const ['sv03', 'pl4', 'base1'];
  });
  tearDown(() => db.close());

  Future<void> open(WidgetTester tester, {int? collectionId}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          collectionRepositoryProvider.overrideWithValue(repo),
          catalogProvider.overrideWithValue(catalog),
          imageStoreProvider.overrideWithValue(
            ImageStore(
              directory: Directory.systemTemp.createTempSync('search_images'),
              client: MockClient((_) async => http.Response('', 404)),
              catalog: FakeCatalog(const []),
              misses: repo,
            ),
          ),
        ],
        child: MaterialApp(home: SearchScreen(collectionId: collectionId)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'chari');
    await tester.pump(SearchScreen.typingPause);
    await tester.pumpAndSettle();
  }

  /// Card ids of the tiles, in reading order.
  List<String> order(WidgetTester tester) {
    final tiles = find.textContaining(RegExp(r'\n')).evaluate().map((e) => e.widget as Text).toList();
    final ids = [for (final t in tiles) t.data!.split('\n').last];
    final pos = {for (final id in ids) id: tester.getTopLeft(find.textContaining('\n$id'))};
    return ids..sort((a, b) {
      final c = pos[a]!.dy.compareTo(pos[b]!.dy);
      return c != 0 ? c : pos[a]!.dx.compareTo(pos[b]!.dx);
    });
  }

  Future<void> sortBy(WidgetTester tester, SearchSort s) async {
    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<SearchSort>, s.label));
    await tester.pumpAndSettle();
  }

  testWidgets('best match asks TCGdex for no card pages; price sort does, once', (tester) async {
    await open(tester);
    expect(order(tester), ['sv03-125', 'base1-4', 'pl4-1']);
    expect(catalog.cardRequests, isEmpty, reason: 'prices only for the price sort');
    expect(find.textContaining('1.50'), findsNothing, reason: 'no prices shown');

    await sortBy(tester, SearchSort.priceHigh);
    expect(order(tester), ['base1-4', 'pl4-1', 'sv03-125']);
    expect(find.textContaining('1.50'), findsOneWidget);
    expect(catalog.cardRequests, hasLength(3));

    await sortBy(tester, SearchSort.priceLow);
    expect(order(tester), ['sv03-125', 'pl4-1', 'base1-4']);
    expect(catalog.cardRequests, hasLength(3), reason: 'prices are kept');

    await sortBy(tester, SearchSort.newest);
    expect(order(tester), ['sv03-125', 'pl4-1', 'base1-4']);
    await sortBy(tester, SearchSort.oldest);
    expect(order(tester), ['base1-4', 'pl4-1', 'sv03-125']);
    expect(SearchScreen.lastSort[SearchScreen.allCardsTab], SearchSort.oldest, reason: 'remembered for the next search');
  });

  testWidgets('the sort stays in place while the cards scroll (user, 0.23.2)', (tester) async {
    catalog = FakeCatalog([
      for (var i = 0; i < 40; i++) testCard(id: 'sv03-${100 + i}', localId: '${100 + i}', name: 'Charizard'),
    ]);
    await open(tester);
    final sort = find.byTooltip('Sort');
    final before = tester.getRect(sort);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getRect(sort), before, reason: 'not scrolled away');
    expect(find.text('TCGdex · English'), findsOneWidget);
  });

  testWidgets('My cards and All cards keep their own sort (user, 0.23.2)', (tester) async {
    final binder = await repo.createCollection('Binder');
    await repo.addCard(binder, cheap, CardVariant.normal);
    await repo.addCard(binder, dear, CardVariant.normal);
    await open(tester);
    await sortBy(tester, SearchSort.priceHigh);
    expect(order(tester), ['base1-4', 'pl4-1', 'sv03-125']);

    await tester.tap(find.text('My cards'));
    await tester.pumpAndSettle();
    expect(find.text(SearchSort.bestMatch.label), findsOneWidget, reason: 'All cards\' price sort stays there');
    expect(find.text(SearchSort.priceHigh.label), findsNothing);
    await sortBy(tester, SearchSort.newest);
    expect(order(tester), ['sv03-125', 'base1-4']);

    await tester.tap(find.text('All cards'));
    await tester.pumpAndSettle();
    expect(find.text(SearchSort.priceHigh.label), findsOneWidget, reason: 'My cards\' sort left All cards alone');
    expect(order(tester), ['base1-4', 'pl4-1', 'sv03-125']);
    expect(SearchScreen.lastSort, [SearchSort.newest, SearchSort.priceHigh], reason: 'both remembered');
  });

  testWidgets('My cards: the same grid, sorted the same way, one tile per card (0.18.7)', (tester) async {
    final binder = await repo.createCollection('Binder');
    await repo.addCard(binder, cheap, CardVariant.normal, quantity: 2);
    await repo.addCard(binder, dear, CardVariant.normal);
    await open(tester, collectionId: binder);
    expect(find.text('All cards'), findsOneWidget);
    await tester.tap(find.text('My cards'));
    await tester.pumpAndSettle();
    expect(order(tester), ['base1-4', 'sv03-125'], reason: 'best match: by name');
    expect(find.text('×2'), findsOneWidget);
    // "Binder" only on the collection picker: where each copy is stays on
    // the card page (user, 0.18.7).
    expect(find.descendant(of: find.byType(TabBarView), matching: find.text('Binder')), findsOneWidget, reason: 'the picker only');
    expect(find.descendant(of: find.byKey(const ValueKey('collection-picker')), matching: find.text('Binder')), findsOneWidget,
        reason: 'starts on the collection it was opened from (0.19.7)');
    await sortBy(tester, SearchSort.newest);
    expect(order(tester), ['sv03-125', 'base1-4']);
    expect(SearchScreen.lastTab, SearchScreen.myCardsTab, reason: 'opens there next time');
  });

  testWidgets('My cards opens the card page: no bottom bar, ⋮ Add… on the collection Find was opened in (0.38.0)', (tester) async {
    final binder = await repo.createCollection('Binder');
    await repo.addCard(binder, cheap, CardVariant.normal, quantity: 2);
    await open(tester, collectionId: binder);
    await tester.tap(find.text('My cards'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('\nsv03-125'));
    await tester.pumpAndSettle();
    expect(find.byType(CardDetailScreen), findsOneWidget);
    expect(find.text('Quantity'), findsNothing);
    expect(find.text('Add to collection…'), findsNothing);
    await addOnCardPage(tester);
    expect(find.text('Pick a collection'), findsNothing);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
    await tester.pumpAndSettle();
    expect((await repo.cards(binder)).single.quantity, 3);
  });

  group('card pages from Find step through the tab\'s results (user, 0.21.0)', () {
    String shown(WidgetTester tester) => tester.widget<Text>(
      find.descendant(of: find.byType(AppBar), matching: find.byType(Text)).first,
    ).data!;

    Finder page(String n) => find.descendant(of: find.byType(CardDetailScreen), matching: find.text(n));

    testWidgets('All cards: in the tab\'s order, owned cards as owned, Back on the card stepped to', (tester) async {
      final binder = await repo.createCollection('Binder');
      await repo.addCard(binder, dear, CardVariant.normal);
      await open(tester);
      expect(order(tester), ['sv03-125', 'base1-4', 'pl4-1']);
      await tester.tap(find.textContaining('\nsv03-125'));
      await tester.pumpAndSettle();
      expect((shown(tester), page('1 of 3').evaluate().length), ('Charizard ex', 1));
      expect(find.byKey(const ValueKey('bar-add')), findsOneWidget);
      expect(barEnabled(tester, 'bar-move'), isFalse, reason: 'not owned: there, disabled (0.27.2)');
      expect(barEnabled(tester, 'bar-remove'), isFalse);
      // One bar over the pages: it stays put while they slide (user, 0.23.1).
      final barAt = tester.getRect(find.byKey(const ValueKey('bar-add')));
      await tester.tap(find.byTooltip('Next card'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('bar-add')), findsOneWidget, reason: 'one bar, mid-slide');
      expect(tester.getRect(find.byKey(const ValueKey('bar-add'))).bottom, barAt.bottom);
      expect(tester.getRect(find.byKey(const ValueKey('bar-add'))).right, barAt.right);
      await tester.pumpAndSettle();
      expect(page('2 of 3'), findsOneWidget);
      // base1-4 is owned: Remove and Move or copy turn on; Add stays put
      // (0.27.2; they grew in before).
      expect(barEnabled(tester, 'bar-move'), isTrue);
      expect(tester.getRect(find.byKey(const ValueKey('bar-add'))), barAt);
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
      await tester.pumpAndSettle();
      expect(page('3 of 3'), findsOneWidget);
      final next = find.ancestor(of: find.byTooltip('Next card').hitTestable(), matching: find.byType(IconButton));
      expect(tester.widget<IconButton>(next).onPressed, isNull, reason: 'greyed at the last');
      await leavePage(tester);
      await tester.pumpAndSettle();
      expect(find.byType(CardDetailScreen), findsNothing);
      expect(find.byType(SearchScreen), findsOneWidget);
    });

    testWidgets('the bar\'s Add tapped mid-slide acts on the card that lands (user, 0.23.1)', (tester) async {
      await open(tester);
      await tester.tap(find.textContaining('\nsv03-125'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next card'));
      await tester.pump(const Duration(milliseconds: 60));
      final add = tester.widget<FilledButton>(find.byKey(const ValueKey('bar-add')));
      expect(add.onPressed, isNotNull, reason: 'never greyed while sliding');
      await tester.tap(find.byKey(const ValueKey('bar-add')));
      await tester.pumpAndSettle();
      expect(find.text('Add Charizard'), findsOneWidget, reason: 'the card that landed (base1-4)');
    });

    testWidgets('My cards: in the tab\'s order', (tester) async {
      final binder = await repo.createCollection('Binder');
      await repo.addCard(binder, cheap, CardVariant.normal);
      await repo.addCard(binder, dear, CardVariant.normal);
      await open(tester, collectionId: binder);
      await tester.tap(find.text('My cards'));
      await tester.pumpAndSettle();
      expect(order(tester), ['base1-4', 'sv03-125']);
      await tester.tap(find.textContaining('\nbase1-4'));
      await tester.pumpAndSettle();
      expect((shown(tester), page('1 of 2').evaluate().length), ('Charizard', 1));
      await tester.tap(find.byTooltip('Next card'));
      await tester.pumpAndSettle();
      expect((shown(tester), page('2 of 2').evaluate().length), ('Charizard ex', 1));
    });

    testWidgets('one result: no arrows, no count', (tester) async {
      final binder = await repo.createCollection('Binder');
      await repo.addCard(binder, cheap, CardVariant.normal);
      await open(tester, collectionId: binder);
      await tester.tap(find.text('My cards'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('\nsv03-125'));
      await tester.pumpAndSettle();
      expect(find.byType(CardDetailScreen), findsOneWidget);
      expect(find.byTooltip('Next card'), findsNothing);
      expect(find.byKey(const ValueKey('page-position')), findsNothing);
      expect(find.byType(CloseButton), findsOneWidget);
    });

    testWidgets('Back after stepping far shows that card in the grid', (tester) async {
      catalog = FakeCatalog([
        for (var i = 1; i <= 40; i++) testCard(id: 'sv1-$i', localId: '$i', name: 'Charizard $i'),
      ]);
      await open(tester);
      await tester.tap(find.textContaining('\nsv1-1').first);
      await tester.pumpAndSettle();
      for (var i = 1; i < 40; i++) {
        await tester.tap(find.byTooltip('Next card').hitTestable());
        await tester.pumpAndSettle();
      }
      expect(page('40 of 40'), findsOneWidget);
      await leavePage(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('\nsv1-40').hitTestable(), findsOneWidget, reason: 'the grid scrolled to it');
    });
  });

  testWidgets('price sort offline: one short line in place of the progress, Try again (0.15.1)', (tester) async {
    await open(tester);
    catalog.failWith = CatalogException('TCGdex unreachable: SocketException');
    await sortBy(tester, SearchSort.priceHigh);
    expect(find.text('Error. Check internet connection.'), findsOneWidget);
    expect(find.textContaining("Can't reach"), findsNothing, reason: 'the short form only');
    // The card page's offline band, red text (user, 0.21.2).
    final band = find.byKey(const ValueKey('sort-error'));
    expect(tester.getSize(band).height, OfflineBand.height, reason: 'same height as the progress line');
    expect(tester.getSize(band).width, tester.view.physicalSize.width / tester.view.devicePixelRatio, reason: 'full width');
    final scheme = Theme.of(tester.element(band)).colorScheme;
    expect(tester.widget<Text>(find.text('Error. Check internet connection.')).style!.color, scheme.error);
    double size(String t) => tester.widget<Text>(find.text(t)).style!.fontSize!;
    expect(size('Try again'), size('Error. Check internet connection.'), reason: 'same size, one line (0.15.2)');
    expect(tester.getCenter(find.text('Try again')).dy,
        closeTo(tester.getCenter(find.text('Error. Check internet connection.')).dy, 1));
    expect(order(tester), ['sv03-125', 'base1-4', 'pl4-1'], reason: 'best match: never a price order over missing prices (0.16.0)');
    catalog.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Error. Check internet connection.'), findsNothing);
    expect(order(tester), ['base1-4', 'pl4-1', 'sv03-125']);
  });

  testWidgets('price sort offline: tries again by itself every ${CatalogOffline.retryEvery.inSeconds} s, the band up meanwhile (user, 0.21.2)', (tester) async {
    await open(tester);
    catalog.failWith = CatalogException('TCGdex unreachable: SocketException');
    await sortBy(tester, SearchSort.priceHigh);
    final band = find.byKey(const ValueKey('sort-error'));
    expect(band, findsOneWidget);
    final asked = catalog.cardRequests.length;
    await tester.pump(CatalogOffline.retryEvery);
    await tester.pump();
    expect(catalog.cardRequests.length, greaterThan(asked), reason: 'asked again, no tap');
    await tester.pumpAndSettle();
    expect(band, findsOneWidget, reason: 'still offline');
    catalog.failWith = null;
    final gate = Completer<void>();
    catalog.cardGate = gate.future;
    await tester.pump(CatalogOffline.retryEvery);
    await tester.pump(const Duration(milliseconds: 100));
    expect(band, findsOneWidget, reason: 'stays while asking: no flicker');
    catalog.cardGate = null;
    gate.complete();
    await tester.pumpAndSettle();
    expect(band, findsNothing);
    expect(order(tester), ['base1-4', 'pl4-1', 'sv03-125'], reason: 'sorted once the prices came');
  });

  testWidgets('All cards offline: a card nobody owns, never opened: the full-page error; it fills in by itself (user, 0.21.4)', (tester) async {
    await open(tester);
    catalog.failWith = CatalogException('TCGdex unreachable: SocketException');
    await tester.tap(find.textContaining('\nsv03-125'));
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.text('Details'), findsNothing, reason: 'no connection: Try again only (user, 0.21.6)');
    expect(find.text('Try again'), findsOneWidget);
    catalog.failWith = null;
    await tester.pump(CatalogOffline.retryEvery);
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsNothing);
    expect(find.descendant(of: find.byType(CardHeader), matching: find.textContaining('Darkness Ablaze')), findsOneWidget);
  });

  testWidgets('a card opened earlier, offline now: "Offline" on Price, owned or not, also on the first card (user, 0.21.4)', (tester) async {
    final binder = await repo.createCollection('Binder');
    await repo.addCard(binder, dear, CardVariant.normal);
    await open(tester, collectionId: binder);
    final band = find.byKey(const ValueKey('price-offline')).hitTestable();
    // Online: both pages get TCGdex's answer, kept for the session.
    for (final id in ['sv03-125', 'base1-4']) {
      await tester.tap(find.textContaining('\n$id'));
      await tester.pumpAndSettle();
      expect(band, findsNothing);
      await leavePage(tester);
      await tester.pumpAndSettle();
    }
    catalog.failWith = CatalogException('TCGdex unreachable: SocketException');
    // Not owned, drawn from the kept answer: the band, once its quiet ask fails.
    await tester.tap(find.textContaining('\nsv03-125'));
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsNothing);
    expect(band, findsOneWidget);
    // Owned, the next page: the band too.
    await tester.tap(find.byTooltip('Next card').hitTestable());
    await tester.pumpAndSettle();
    expect(band, findsOneWidget);
    // Back online: the next automatic try clears it, no tap.
    catalog.failWith = null;
    await tester.pump(CatalogOffline.retryEvery);
    await tester.pumpAndSettle();
    expect(band, findsNothing);
  });

  testWidgets('pulled down offline: a card nobody owns stays, "Offline" on Price, also opened again (user, 0.48.1)', (tester) async {
    await open(tester);
    final band = find.byKey(const ValueKey('price-offline')).hitTestable();
    await tester.tap(find.textContaining('\nsv03-125'));
    await tester.pumpAndSettle();
    catalog.failWith = CatalogException('TCGdex unreachable: SocketException');
    await tester.fling(find.byType(CardHeader), const Offset(0, 400), 1500);
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsNothing);
    expect(band, findsOneWidget);
    await leavePage(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('\nsv03-125'));
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsNothing);
    expect(band, findsOneWidget);
    catalog.failWith = null;
    await tester.pump(CatalogOffline.retryEvery);
    await tester.pumpAndSettle();
    expect(band, findsNothing);
  });

  testWidgets('Find\'s band sits as far from the sort\'s text as from the cards (user, 0.21.3)', (tester) async {
    final binder = await repo.createCollection('Binder');
    await repo.addCard(binder, cheap, CardVariant.normal);
    await open(tester, collectionId: binder);
    catalog.failWith = CatalogException('TCGdex unreachable: SocketException');
    await sortBy(tester, SearchSort.priceHigh);
    final band = tester.getRect(find.byKey(const ValueKey('sort-error')));
    final above = band.top - tester.getRect(find.text(SearchSort.priceHigh.label)).bottom;
    final below = tester.getRect(find.byType(CardImage).first).top - band.bottom;
    expect(above, closeTo(below, 0.5));
  });

  testWidgets('the full-page error: Details for other errors, not for no connection (user, 0.21.6)', (tester) async {
    Future<void> show(Object e) => tester.pumpWidget(MaterialApp(home: Scaffold(body: ErrorView(error: e, onRetry: () {}))));
    await show(CatalogException('TCGdex: HTTP 503'));
    expect(find.text('Details'), findsOneWidget);
    await show(CatalogException('TCGdex unreachable: SocketException'));
    expect(find.text('Details'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('over ${SearchPrices.maxSorted} results: no partial price sort, asks to type more (0.16.0)', (tester) async {
    catalog = FakeCatalog([
      for (var i = 0; i <= SearchPrices.maxSorted; i++)
        testCard(id: 'sv03-$i', localId: '$i', name: 'Charizard $i', prices: CardPrices(trend: i.toDouble())),
    ]);
    await open(tester);
    expect(find.text('${SearchPrices.maxSorted + 1}'), findsOneWidget, reason: 'every result, no cap');
    await sortBy(tester, SearchSort.priceHigh);
    expect(catalog.cardRequests, isEmpty);
    expect(find.text('Over ${SearchPrices.maxSorted} cards: narrow search to sort by price'), findsOneWidget);
    expect(order(tester).first, 'sv03-0', reason: 'best match order');
  });

  group('a new search or sort while prices load (user, 0.16.0: the bar went janky)', () {
    Future<void> search(WidgetTester tester, String q) async {
      await tester.enterText(find.byType(TextField), q);
      await tester.pump(SearchScreen.typingPause);
      await tester.pump();
      await tester.pump();
    }

    final bar = find.byType(LinearProgressIndicator);

    testWidgets('a narrower search mid-load ends with one finished sort', (tester) async {
      await open(tester);
      final gate = Completer<void>();
      catalog.cardGate = gate.future;
      await sortBy(tester, SearchSort.priceHigh);
      expect(find.text('Prices 0 of 3'), findsOneWidget);
      await search(tester, 'charizard ex');
      expect(find.text('Prices 0 of 1'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(order(tester), ['sv03-125']);
      expect(find.textContaining('1.50'), findsOneWidget);
      expect(catalog.cardRequests.where((id) => id == 'sv03-125'), hasLength(1), reason: 'not fetched twice');
    });

    testWidgets('back to a search whose prices are all known: no bar left over', (tester) async {
      await open(tester);
      await search(tester, 'charizard ex');
      await tester.pumpAndSettle();
      await sortBy(tester, SearchSort.priceHigh);
      expect(bar, findsNothing);
      final gate = Completer<void>();
      catalog.cardGate = gate.future;
      await search(tester, 'chari');
      expect(find.text('Prices 0 of 2'), findsOneWidget);
      await search(tester, 'charizard ex');
      await tester.pumpAndSettle();
      expect(bar, findsNothing, reason: 'its prices are known');
      expect(find.textContaining('1.50'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
    });

    testWidgets('another sort mid-load: no frozen bar', (tester) async {
      await open(tester);
      final gate = Completer<void>();
      catalog.cardGate = gate.future;
      await sortBy(tester, SearchSort.priceHigh);
      expect(bar, findsOneWidget);
      await sortBy(tester, SearchSort.name);
      expect(bar, findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      await sortBy(tester, SearchSort.priceLow);
      expect(order(tester), ['sv03-125', 'pl4-1', 'base1-4'], reason: 'the rest load, then sort');
    });
  });

  testWidgets('the picture on a card page opens it full screen (0.15.1)', (tester) async {
    await open(tester);
    await tester.tap(find.textContaining('\nbase1-4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show full screen'));
    await tester.pumpAndSettle();
    expect(find.byType(PictureViewer), findsOneWidget);
    // Not owned and no picture anywhere: its own photo can still be added
    // (user, 0.19.7).
    expect(find.descendant(of: find.byKey(const ValueKey('photo-replace')), matching: find.text('Replace')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(PictureViewer), matching: find.byTooltip('Close')));
    await tester.pumpAndSettle();
    expect(find.byType(PictureViewer), findsNothing);
    expect(find.text('Charizard'), findsWidgets, reason: 'back on the card page');
  });
}
