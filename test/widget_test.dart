import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/ui/card_detail_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/data/search_sort.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/search_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

void main() {
  late Database db;
  late CollectionRepository repo;
  late ProviderScope app;

  setUp(() async {
    SearchScreen.lastTab = SearchScreen.allCardsTab;
    SearchScreen.lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    final noNetwork = MockClient((_) async => http.Response('', 404));
    app = ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        catalogProvider.overrideWithValue(FakeCatalog([
          testCard(),
          testCard(id: 'SV4a-045', name: 'ウミトリオ', localId: '045', language: CardLanguage.ja),
        ])),
        imageStoreProvider.overrideWithValue(ImageStore(
          directory: Directory.systemTemp.createTempSync('widget_images'),
          client: noNetwork,
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
      ],
      child: const CardTrackerApp(),
    );
  });
  tearDown(() => db.close());

  void phoneScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }

  testWidgets('create a collection, add cards by search, change quantity, remove', (tester) async {
    phoneScreen(tester);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(find.text('No collections yet'), findsOneWidget);

    // Create.
    await tester.tap(find.text('New collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Binder');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Binder'), findsOneWidget);
    expect(find.text('Empty'), findsOneWidget);

    // Open and search in English.
    await tester.tap(find.text('Binder'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find & add cards'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'furr');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('swsh3-136'));
    await tester.pumpAndSettle();

    // Confirm with variant and quantity: ⋮ Add… (0.18.5), the variant
    // picked on the page picked in the dialog too.
    await tester.ensureVisible(find.text('Reverse holo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reverse holo'));
    await tester.pumpAndSettle();
    await addOnCardPage(tester, count: 2);
    expect(find.byKey(const ValueKey('add-variant')), findsOneWidget);
    // Asks where, this collection picked (user, 0.38.0).
    expect(find.text('Pick a collection'), findsNothing);
    await pickAndAdd(tester, 'Binder');

    // The card page stays (user, 0.20.5), now owned: Back to search, Back
    // to the collection; switch to the list view.
    expect(find.byType(CardDetailScreen), findsOneWidget);
    expect(barEnabled(tester, 'bar-move'), isTrue, reason: 'owned now');
    // Undo: the page stays, not owned again; add once more.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.byType(CardDetailScreen), findsOneWidget);
    expect(await repo.cards(1), isEmpty);
    expect(barEnabled(tester, 'bar-move'), isFalse, reason: 'not owned again: there, disabled');
    await addOnCardPage(tester, count: 2);
    await pickAndAdd(tester, 'Binder');
    await leavePage(tester);
    await tester.pumpAndSettle();
    await leavePage(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Display options'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reverse holo'), findsOneWidget);
    final row = (await repo.cards(1)).single;
    expect(row.quantity, 2);
    expect(row.variant, CardVariant.reverse);

    // List has no stepper (user, 0.31.0): removing is on the card page.
    expect(find.byTooltip('One less'), findsNothing);
    expect(find.text('Reverse holo · EN · ×2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // the message over the row
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Furret'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove').last);
    await tester.pumpAndSettle();
    expect(find.text('No cards yet'), findsOneWidget);
  });

  for (final still in [false, true]) {
    testWidgets('a new collection is scrolled to and highlighted for a moment${still ? ', animations off' : ''}', (tester) async {
      phoneScreen(tester);
      if (still) {
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      }
      for (var i = 0; i < 20; i++) {
        await repo.createCollection('C$i');
      }
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      Color? tile(String name) => tester.widget<ListTile>(find.widgetWithText(ListTile, name)).tileColor;
      expect(find.text('C19'), findsNothing);

      await tester.tap(find.text('New collection'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 900); // the keyboard
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Newest');
      await tester.tap(find.text('Create'));
      tester.view.viewInsets = FakeViewPadding.zero;
      Color? lit;
      for (var i = 0; i < 40 && lit == null; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('Newest').hitTestable().evaluate().isNotEmpty) lit = tile('Newest');
      }
      expect(lit, isNotNull);
      await tester.pump(const Duration(milliseconds: 500));
      final scheme = Theme.of(tester.element(find.text('Newest'))).colorScheme;
      expect(tile('Newest'), scheme.secondaryContainer);
      expect(tile('C19'), isNull);
      expect(
        tester.getRect(find.widgetWithText(ListTile, 'Newest')).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('bottom-bar'))).top),
      );
      await tester.pumpAndSettle();
      expect(tile('Newest'), isNull);

      // Once only: not again as the list is loaded again.
      await tester.drag(find.byType(ReorderableListView), const Offset(0, 3000));
      await tester.pumpAndSettle();
      ProviderScope.containerOf(tester.element(find.byType(ReorderableListView))).invalidate(collectionsProvider);
      await tester.pumpAndSettle();
      expect(find.text('C0'), findsOneWidget);
    });
  }

  testWidgets('the first collection is highlighted too', (tester) async {
    phoneScreen(tester);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.text('New collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'First');
    await tester.tap(find.text('Create'));
    var seen = false;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      final row = find.widgetWithText(ListTile, 'First').evaluate();
      if (row.isNotEmpty) seen |= (row.single.widget as ListTile).tileColor != null;
    }
    expect(seen, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('Japanese search', (tester) async {
    phoneScreen(tester);
    await repo.createCollection('JP');
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.text('JP'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find & add cards'));
    await tester.pumpAndSettle();
    // No language switch: Japanese text searches Japanese cards.
    await tester.enterText(find.byType(TextField), 'ウミ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.textContaining('SV4a-045'), findsOneWidget);
  });

  testWidgets('a card added from Find stays owned on its page while any copy is left (user, 0.20.6)', (tester) async {
    phoneScreen(tester);
    await repo.createCollection('Binder');
    final trades = await repo.createCollection('Trades');
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find & add cards'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'furr');
    await tester.pump(SearchScreen.typingPause);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('swsh3-136'));
    await tester.pumpAndSettle();
    // The bar's buttons that can be tapped (user, 0.23.0; were in ⋮); not
    // owned, Remove and Move or copy are there but disabled (0.27.2).
    Future<List<String>> menu() async {
      await tester.pumpAndSettle();
      return [
        for (final t in ['Remove', 'Move or copy', 'Add'])
          if (barEnabled(tester, 'bar-${t.split(' ').first.toLowerCase()}')) t,
      ];
    }

    expect(await menu(), ['Add']);
    await addOnCardPage(tester, to: 'Binder');
    await addOnCardPage(tester, to: 'Trades');
    expect(await menu(), ['Remove', 'Move or copy', 'Add']);
    // Remove the Binder copy (the first row): Trades still has one.
    await removeOnCardPage(tester);
    expect(find.byType(CardDetailScreen), findsOneWidget);
    expect((await repo.cards(trades)).single.quantity, 1);
    expect(await menu(), ['Remove', 'Move or copy', 'Add'], reason: 'still owned in Trades');
    expect(find.text('Own ×1'), findsWidgets);
    // The last copy: not owned, the page stays.
    await removeOnCardPage(tester);
    expect(find.byType(CardDetailScreen), findsOneWidget);
    expect(await menu(), ['Add']);
    expect(find.text('Not in a collection'), findsOneWidget);
  });

  testWidgets('search from Home: own cards, TCGdex with owned badge, add to a picked collection', (tester) async {
    phoneScreen(tester);
    final binder = await repo.createCollection('Binder');
    final trades = await repo.createCollection('Trades');
    await repo.addCard(binder, testCard(), CardVariant.normal, quantity: 2);
    await repo.addCard(trades, testCard(), CardVariant.reverse);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find & add cards'));
    await tester.pumpAndSettle();
    expect(find.text('Find cards you own, or those on TCGdex to add to a collection'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'furr');
    await tester.pump(SearchScreen.typingPause);
    await tester.pumpAndSettle();
    expect(find.text('TCGdex · English'), findsOneWidget, reason: 'opens on All cards');
    expect(find.text('×3'), findsOneWidget, reason: 'badge: all copies of the print');
    await tester.tap(find.text('My cards'));
    await tester.pumpAndSettle();
    // One tile per card with all copies, like All cards (user, 0.18.7).
    expect(find.text('All collections'), findsOneWidget, reason: 'from Home: every collection (0.19.7)');
    expect(find.text('×3'), findsOneWidget, reason: 'one tile, every copy');
    await tester.tap(find.text('All cards'));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('swsh3-136'));
    await tester.pumpAndSettle();
    expect(find.text('Own ×3'), findsOneWidget);
    // Owned, from All cards: the owned page's Move or copy and Remove (user, 0.18.7).
    expect(find.byKey(const ValueKey('bar-move')), findsOneWidget);
    expect(find.byKey(const ValueKey('bar-remove')), findsOneWidget);
    // Which variant is where: the "Own 3×" popup.
    await tester.tap(find.byKey(const ValueKey('own-total')));
    await tester.pumpAndSettle();
    expect(
      [for (final t in tester.widgetList<Text>(find.descendant(of: find.byKey(const ValueKey('own-popup')), matching: find.byType(Text)))) t.data],
      ['Normal', '×2', 'Binder', '×2', 'Reverse holo', '×1', 'Trades', '×1'],
    );
    // The page dims behind the popup, as behind a dialog (user, 0.19.6); a
    // tap on it closes the popup and reaches nothing behind.
    expect(find.byKey(const ValueKey('own-dim')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('own-total')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('own-popup')), findsNothing);
    expect(find.byKey(const ValueKey('own-dim')), findsNothing);
    // From Home: ⋮ Add… asks variant, how many and where, nothing picked
    // at first (0.18.5).
    await addOnCardPage(tester, count: 2);
    expect(find.text('Add Furret'), findsOneWidget);
    FilledButton addButton() => tester.widget<FilledButton>(
      find.descendant(of: find.byType(AlertDialog), matching: find.byWidgetPredicate((w) => w is FilledButton)),
    );
    expect(addButton().onPressed, isNull, reason: 'nothing picked yet');
    await tester.tap(find.byKey(const ValueKey('add-to')));
    await tester.pumpAndSettle();
    expect(find.text('×2'), findsWidgets, reason: 'Binder has 2 of the card');
    await tester.tap(find.text('Trades').last);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
    await tester.pumpAndSettle();
    expect(find.text('Added Furret ×2 to Trades'), findsOneWidget);
    expect((await repo.cards(trades)).map((c) => c.quantity), unorderedEquals([1, 2]));
    // The card page stays (user, 0.20.5); back in Find the badge follows.
    expect(find.byType(CardDetailScreen), findsOneWidget);
    await leavePage(tester);
    await tester.pumpAndSettle();
    expect(find.text('×5'), findsOneWidget, reason: 'the badge follows');
  });

  testWidgets('Home: no second collection of a name, new or renamed', (tester) async {
    phoneScreen(tester);
    await repo.createCollection('Binder');
    await repo.createCollection('Trades');
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
    bool can(String action) =>
        tester.widget<FilledButton>(inDialog(find.widgetWithText(FilledButton, action))).onPressed != null;
    final field = inDialog(find.byType(TextField));
    await tester.tap(find.text('New collection'));
    await tester.pumpAndSettle();
    await tester.enterText(field, 'trades ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('You already have a collection named “Trades”'), findsOneWidget);
    expect(can('Create'), isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    // The label only turns red: Flutter's own error text shakes it sideways,
    // which looked like it swelled (user, 0.41.0).
    final label = inDialog(find.text('Name'));
    final at = tester.getRect(label);
    await tester.enterText(field, 'Trades');
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = tester.getRect(label);
      expect((now.left, now.width), (at.left, at.width), reason: 'frame $i');
    }
    await tester.pumpAndSettle();
    expect(can('Rename'), isFalse);
    await tester.enterText(field, 'BINDER');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect([for (final c in await repo.collections()) c.name], ['BINDER', 'Trades'], reason: 'its own name in capitals');
  });

  testWidgets('add from search with no collection: To asks for a new one\'s name', (tester) async {
    phoneScreen(tester);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Find & add cards'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'furr');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.text('My cards'));
    await tester.pumpAndSettle();
    expect(find.text('None of your cards match.'), findsOneWidget);
    await tester.tap(find.text('All cards'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('swsh3-136'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('own-total')), findsNothing);
    await addOnCardPage(tester);
    final add = find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add'));
    final name = find.byKey(const ValueKey('new-collection-name'));
    expect(name, findsOneWidget);
    expect(find.byTooltip('Pick from the list'), findsNothing, reason: 'no list');
    expect(tester.testTextInput.isVisible, isFalse, reason: 'the keyboard waits for a tap');
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    await tester.enterText(name, ' Binder ');
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('Added Furret ×1 to Binder'), findsOneWidget);
    final made = (await repo.collections()).single;
    expect((made.name, made.totalCards), ('Binder', 1));
  });

  test('search language follows the text; own results: this collection first', () {
    expect(searchLanguage('pika'), CardLanguage.en);
    expect(searchLanguage('ピカ'), CardLanguage.ja);
    expect(searchLanguage('ピカチュウV'), CardLanguage.ja);
    expect(searchLanguage('Mr. Mime'), CardLanguage.en);
    OwnedCard owned(int id, int col, String name, int q) => OwnedCard(
      id: id,
      collectionId: col,
      ref: testCard(id: 'x-$id', name: name, localId: '$id').ref,
      setName: 'Set',
      variant: CardVariant.normal,
      quantity: q,
      addedAt: DateTime(2026),
    );
    final cards = [owned(1, 1, 'Pikachu', 1), owned(2, 2, 'Pichu', 2), owned(3, 2, 'Pikachu', 1)];
    expect(ownedSearchResults(cards, 'pi', 2).map((c) => c.id), [2, 3, 1]);
    expect(ownedSearchResults(cards, 'pi', null).map((c) => c.id), [2, 1, 3]);
    expect(ownedSearchResults(cards, '', null), isEmpty);
    expect(ownedTotals([...cards, owned(4, 1, 'Pikachu', 5)]), {'en:x-1': 1, 'en:x-2': 2, 'en:x-3': 1, 'en:x-4': 5});
  });

  testWidgets('catalog search runs while typing, once per pause', (tester) async {
    phoneScreen(tester);
    final catalog = _CountingCatalog([testCard()]);
    final col = await repo.createCollection('Binder');
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        catalogProvider.overrideWithValue(catalog),
        imageStoreProvider.overrideWithValue(ImageStore(
          directory: Directory.systemTemp.createTempSync('widget_images'),
          client: MockClient((_) async => http.Response('', 404)),
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
      ],
      child: MaterialApp(home: SearchScreen(collectionId: col)),
    ));
    await tester.pumpAndSettle();
    // Typing f, fu, fur, furr quickly: no request yet.
    for (final t in ['f', 'fu', 'fur', 'furr']) {
      await tester.enterText(find.byType(TextField), t);
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(catalog.searches, isEmpty);
    await tester.pump(SearchScreen.typingPause);
    await tester.pumpAndSettle();
    expect(catalog.searches, ['furr'], reason: 'one request, for the last text');
    expect(find.textContaining('swsh3-136'), findsOneWidget, reason: 'no Enter needed');
    // Enter on the same text doesn't wait, and a single letter doesn't search.
    await tester.enterText(find.byType(TextField), 'f');
    await tester.pump(SearchScreen.typingPause * 2);
    expect(catalog.searches, ['furr']);

    // Set + number is off for now: one name search, no card-id lookups.
    await tester.enterText(find.byType(TextField), 'swsh3 136');
    await tester.pump(SearchScreen.typingPause);
    await tester.pumpAndSettle();
    expect(catalog.searches.last, 'swsh3 136');
    expect(catalog.cardLookups, 0);
  });

  test('worth searching: 2 letters, or 1 Japanese character', () {
    expect(worthSearching('f'), isFalse);
    expect(worthSearching('fu'), isTrue);
    expect(worthSearching('ミ'), isTrue);
    expect(worthSearching('鋼'), isTrue);
    expect(worthSearching(''), isFalse);
  });
}

class _CountingCatalog extends FakeCatalog {
  _CountingCatalog(super.cards);

  final searches = <String>[];
  int cardLookups = 0;

  @override
  Future<CatalogCard> card(String cardId, CardLanguage language) {
    cardLookups++;
    return super.card(cardId, language);
  }

  @override
  Future<List<CardBrief>> search(String query, CardLanguage language) {
    searches.add(query);
    return super.search(query, language);
  }
}
