import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/data/search_sort.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/scan/ocr_service.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/images/own_photos.dart';
import 'package:kenjis_card_collection/images/photo_crop.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/ui/widgets/add_dialog.dart';
import 'package:kenjis_card_collection/ui/widgets/messages.dart';
import 'package:kenjis_card_collection/scan/card_matcher.dart';
import 'package:kenjis_card_collection/scan/ocr_page.dart';
import 'package:kenjis_card_collection/scan/scan_parser.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/scan/scan_service.dart';
import 'package:kenjis_card_collection/ui/card_detail_screen.dart';
import 'package:kenjis_card_collection/ui/photo_adjust_screen.dart';
import 'package:kenjis_card_collection/ui/scan_photo_screen.dart';
import 'package:kenjis_card_collection/ui/widgets/bottom_bar.dart';
import 'package:kenjis_card_collection/ui/gallery/card_viewer.dart';
import 'package:kenjis_card_collection/ui/scan_result_screen.dart';
import 'package:kenjis_card_collection/ui/search_screen.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:kenjis_card_collection/ui/widgets/match_strip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

void main() {
  late Database db;
  late CollectionRepository repo;
  late int collectionId;
  bool? popped;
  final furret = testCard();
  final sentret = testCard(id: 'swsh3-135', name: 'Sentret', localId: '135');

  setUp(() async {
    SearchScreen.lastTab = SearchScreen.allCardsTab;
    SearchScreen.lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
    popped = null;
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    collectionId = await repo.createCollection('C');
  });
  tearDown(() => db.close());

  Future<void> pump(WidgetTester tester, List<ScanMatch> matches, {
    ImageStore? images,
    CardPhoto? photo,
    Future<CardPhoto?> Function()? onRetake,
    List<Override> extra = const [],
    bool fromHome = false,
    CatalogException? lookupError,
    CardCatalog? catalog,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final noNetwork = MockClient((_) async => http.Response('', 404));
    final outcome = ScanOutcome(
      File('test/fixtures/scan_photo.jpg').absolute.path,
      const OcrPage([]),
      const ScanClues(language: CardLanguage.en, number: '136', total: 189, name: 'Furret'),
      matches,
      lookupError: lookupError,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        catalogProvider.overrideWithValue(catalog ?? FakeCatalog([furret, sentret])),
        imageStoreProvider.overrideWithValue(images ?? ImageStore(
          directory: Directory.systemTemp.createTempSync('scan_images'),
          client: noNetwork,
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
        ...extra,
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => ScanResultScreen(
                  outcome: outcome,
                  collectionId: fromHome ? null : collectionId,
                  photo: photo,
                  onRetake: onRetake,
                ),
              ));
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    if (images == null) {
      await tester.pumpAndSettle();
    } else {
      // The loading spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
  }

  for (final hidden in [false, true]) {
    testWidgets('Add asks for the variant as on the card page, Variants ${hidden ? 'hidden' : 'shown'} (0.43.1)', (tester) async {
      await pump(tester, [ScanMatch(furret, 9, const ['number'])], extra: [
        settingsRepositoryProvider.overrideWithValue(SettingsRepository(db)),
        initialSettingsProvider.overrideWithValue(AppSettings(hiddenSections: {if (hidden) 'variants'})),
      ]);
      expect(find.byType(VariantList), hidden ? findsNothing : findsOneWidget);
      if (!hidden) {
        await tester.ensureVisible(find.byKey(const ValueKey('variant-reverse')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('variant-reverse')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('scan-add')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('add-variant'));
      // The page's variant is picked at first; the dialog's choice is saved.
      expect(find.descendant(of: field, matching: find.text(hidden ? 'Normal' : 'Reverse holo')).hitTestable(), findsOneWidget);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(hidden ? 'Reverse holo' : 'Normal').last);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
      await tester.pumpAndSettle();
      expect((await repo.cards(collectionId)).single.variant, hidden ? CardVariant.reverse : CardVariant.normal);
    });
  }

  testWidgets('Edit sections works from the scan result', (tester) async {
    await pump(tester, [ScanMatch(furret, 9, const ['number'])], extra: [
      settingsRepositoryProvider.overrideWithValue(SettingsRepository(db)),
      initialSettingsProvider.overrideWithValue(const AppSettings(hiddenSections: {'variants'})),
    ]);
    final edit = find.byKey(const ValueKey('edit-sections'));
    await tester.ensureVisible(edit);
    await tester.pumpAndSettle();
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('show-variants')));
    await tester.pumpAndSettle();
    expect(find.byType(VariantList, skipOffstage: false), findsOneWidget);
    expect((await SettingsRepository(db).load()).hiddenSections, isEmpty);
  });

  group('the page is the card page (user, 0.48.0)', () {
    Future<void> see(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
    }

    Future<void> writeNote(WidgetTester tester, String key, String text) async {
      await see(tester, find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('note-field')), text);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    Future<void> add(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('scan-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
      await tester.pumpAndSettle();
    }

    testWidgets('an owned card: its note, edited at once, and the owned variant', (tester) async {
      await repo.addCard(collectionId, furret, CardVariant.reverse);
      await repo.saveNote('en:swsh3-136', 'From Leo');
      await pump(tester, [ScanMatch(furret, 9, const ['number'])]);
      expect(tester.widget<VariantList>(find.byType(VariantList, skipOffstage: false)).selected, CardVariant.reverse);
      expect(find.text('From Leo', skipOffstage: false), findsOneWidget);
      await writeNote(tester, 'edit-note', 'From Mia');
      expect(await repo.note('en:swsh3-136'), 'From Mia');
    });

    testWidgets('not owned: the note waits for Add, through swipes, each match its own', (tester) async {
      await pump(tester, [ScanMatch(furret, 9, const ['number']), ScanMatch(sentret, 8, const ['number'])]);
      await writeNote(tester, 'add-note', 'Mint');
      expect(find.text('Mint'), findsOneWidget);
      expect(await repo.note('en:swsh3-136'), isNull);
      await tester.tap(find.byTooltip('Next result'));
      await tester.pumpAndSettle();
      expect(find.text('Mint'), findsNothing);
      await tester.tap(find.byTooltip('Previous result'));
      await tester.pumpAndSettle();
      expect(find.text('Mint', skipOffstage: false), findsOneWidget);
      await add(tester);
      expect(popped, isTrue);
      expect(await repo.note('en:swsh3-136'), 'Mint');
      expect(await repo.note('en:swsh3-135'), isNull);
    });

    testWidgets('left without adding: the note is dropped; its bin offers Undo', (tester) async {
      await pump(tester, [ScanMatch(furret, 9, const ['number'])], extra: [
        initialSettingsProvider.overrideWithValue(const AppSettings()),
        settingsRepositoryProvider.overrideWithValue(SettingsRepository(db)),
      ]);
      await writeNote(tester, 'add-note', 'Mint');
      final container = ProviderScope.containerOf(tester.element(find.byType(ScanResultScreen)));
      await tester.tap(find.byKey(const ValueKey('remove-note')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('add-note')), findsOneWidget);
      final messages = container.read(messagesProvider);
      await container.read(messagesProvider.notifier).undo(messages.single);
      await tester.pumpAndSettle();
      expect(find.text('Mint'), findsOneWidget);
      await tester.tap(find.text('Scan again'));
      await tester.pumpAndSettle();
      expect(container.read(noteDraftsProvider), isEmpty);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Mint', skipOffstage: false), findsNothing);
      await add(tester);
      expect(await repo.note('en:swsh3-136'), isNull);
    });

    testWidgets("Find's page: the note is saved on Add, and back on the page after Undo", (tester) async {
      await pump(tester, const []);
      final container = ProviderScope.containerOf(tester.element(find.byType(ScanResultScreen)));
      Navigator.of(tester.element(find.byType(ScanResultScreen))).push(
        MaterialPageRoute<void>(builder: (_) => CardDetailScreen(card: furret.ref, addTo: collectionId)),
      );
      await tester.pumpAndSettle();
      await writeNote(tester, 'add-note', 'Mint');
      await tester.tap(find.byKey(const ValueKey('bar-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
      await tester.pumpAndSettle();
      expect(await repo.note('en:swsh3-136'), 'Mint');
      expect(container.read(noteDraftsProvider), isEmpty);
      expect(find.text('Mint'), findsOneWidget);
      await container.read(messagesProvider.notifier).undo(container.read(messagesProvider).single);
      await tester.pumpAndSettle();
      expect(await repo.allCards(), isEmpty);
      expect(await repo.note('en:swsh3-136'), isNull);
      expect(find.text('Mint'), findsOneWidget);
    });

    testWidgets('pulling down asks again; Offline shows on Price until TCGdex is back', (tester) async {
      CatalogCard priced(double eur) => testCard(prices: CardPrices(trend: eur));
      final catalog = FakeCatalog([priced(7)]);
      await repo.addCard(collectionId, furret, CardVariant.normal);
      await pump(tester, [ScanMatch(priced(3), 9, const ['number'])], catalog: catalog);
      Text headline() => tester.widget<Text>(find.byKey(const ValueKey('headline-price')));
      final before = headline().data;
      Future<void> pull() async {
        await tester.fling(find.byType(CardHeader), const Offset(0, 400), 1500);
        await tester.pumpAndSettle();
      }

      await pull();
      expect(headline().data, isNot(before));
      expect((await repo.prices.latest(['en:swsh3-136']))['en:swsh3-136']!.trend, 7);
      final chip = find.byKey(const ValueKey('price-offline'));
      expect(chip, findsNothing);
      catalog.failWith = CatalogException('TCGdex unreachable: timeout');
      await pull();
      expect(chip, findsOneWidget);
      expect(headline().data, isNot(before));
      catalog.failWith = null;
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
    });
  });

  testWidgets('one page per match: ‹ › step through; Add… adds the match shown', (tester) async {
    await pump(tester, [
      ScanMatch(furret, 9, const ['number', 'set size', 'name']),
      ScanMatch(sentret, 3, const ['set size']),
    ]);
    expect(find.text('Is this your card?'), findsOneWidget);
    expect(find.text('Scan result 1 of 2'), findsOneWidget);
    expect(find.descendant(of: find.byType(CardHeader), matching: find.text('Furret')), findsOneWidget);
    expect(find.text('Your photo'), findsNothing, reason: 'user: too verbose');
    expect(find.text('All matches'), findsNothing, reason: 'the strip has no title');
    expect(find.textContaining('search instead'), findsNothing, reason: 'user, 2026-12-19');
    expect(find.byTooltip('More'), findsNothing, reason: 'no ⋮ on the scan result');
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left)).onPressed, isNull,
        reason: 'greyed at the first result');

    await tester.tap(find.byTooltip('Next result'));
    await tester.pumpAndSettle();
    expect(find.text('Scan result 2 of 2'), findsOneWidget);
    expect(find.descendant(of: find.byType(CardHeader), matching: find.text('Sentret')), findsOneWidget);
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_right)).onPressed, isNull);

    await tester.ensureVisible(find.text('Reverse holo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reverse holo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('scan-add')));
    await tester.pumpAndSettle();
    expect(find.byType(AddDialog), findsOneWidget);
    expect(find.text('Add Sentret'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('add-which')), matching: find.text('135/189')), findsOneWidget,
        reason: 'the dialog names the card with its number');
    expect(find.byKey(const ValueKey('add-variant')), findsOneWidget, reason: 'as on the card page (user, 0.43.1)');
    expect(find.text('Pick a collection'), findsNothing, reason: 'the collection scanned from (0.38.0)');
    await pickAndAdd(tester, 'C');
    expect(find.byType(ScanResultScreen), findsNothing);
    final rows = await repo.cards(collectionId);
    expect(rows.single.ref.cardId, 'swsh3-135');
    expect(rows.single.variant, CardVariant.reverse);
  });

  testWidgets('a swipe moves to the next result; the bar stays', (tester) async {
    await pump(tester, [ScanMatch(furret, 9, const []), ScanMatch(sentret, 3, const [])]);
    final bar = tester.getRect(find.byType(BottomBar));
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Scan result 2 of 2'), findsOneWidget);
    expect(find.descendant(of: find.byType(CardHeader), matching: find.text('Sentret')), findsOneWidget);
    expect(tester.getRect(find.byType(BottomBar)), bar);
  });

  group('the strip of matches', () {
    final many = [
      for (var i = 1; i <= 8; i++)
        ScanMatch(testCard(id: 'swsh3-$i', name: 'Card $i', localId: '$i', setName: 'Set $i'), 9.0 - i, const []),
    ];
    int shown(WidgetTester tester) => tester.widget<MatchStrip>(find.byType(MatchStrip)).index;

    testWidgets('one match: no strip', (tester) async {
      await pump(tester, [ScanMatch(furret, 9, const [])]);
      expect(find.byType(MatchStrip), findsNothing);
    });

    testWidgets('sits on the bar; a tap goes to that match and Add adds it', (tester) async {
      await pump(tester, many);
      final strip = tester.getRect(find.byType(MatchStrip));
      expect(strip.bottom, tester.getRect(find.byKey(const ValueKey('bottom-bar'))).top);
      await tester.tap(find.byKey(const ValueKey('match-3')));
      final seen = <int>{};
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        seen.add(shown(tester));
      }
      await tester.pumpAndSettle();
      expect(seen, {3}, reason: 'pages passed on the way do not light up');
      expect(find.text('Scan result 4 of 8'), findsOneWidget);
      expect(find.descendant(of: find.byType(CardHeader), matching: find.text('Card 4')), findsOneWidget);
      expect(tester.getRect(find.byType(MatchStrip)), strip, reason: 'never moves');
      await tester.tap(find.byKey(const ValueKey('scan-add')));
      await tester.pumpAndSettle();
      expect(find.text('Add Card 4'), findsOneWidget);
    });

    testWidgets('follows swipes and arrows, scrolling to the match shown', (tester) async {
      await pump(tester, many);
      expect(find.byKey(const ValueKey('match-7')).hitTestable(), findsNothing);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      expect(shown(tester), 1);
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.byTooltip('Next result'));
        await tester.pumpAndSettle();
      }
      expect(shown(tester), 7);
      expect(find.byKey(const ValueKey('match-7')).hitTestable(), findsOneWidget);
    });

    testWidgets('a finger that stops the slide decides the match', (tester) async {
      await pump(tester, many);
      await tester.tap(find.byKey(const ValueKey('match-3')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final finger = await tester.startGesture(tester.getCenter(find.byType(PageView)));
      await finger.moveBy(const Offset(200, 0));
      await tester.pump();
      await finger.moveBy(const Offset(200, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.up();
      await tester.pumpAndSettle();
      final page = tester.widget<PageView>(find.byType(PageView)).controller!.page!.round();
      expect(page, isNot(3));
      expect(shown(tester), page);
      expect(find.text('Scan result ${page + 1} of 8'), findsOneWidget);
    });

    testWidgets('the page ends above the strip; large text and landscape fit', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, many);
      expect(tester.takeException(), isNull);
      final list = find.byKey(const PageStorageKey('en:swsh3-1'));
      await tester.drag(list, const Offset(0, -5000));
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
      expect(position.pixels, position.maxScrollExtent);
      final padding = tester.widget<ListView>(list).padding! as EdgeInsets;
      expect(padding.bottom, greaterThanOrEqualTo(BottomBar.height + tester.getSize(find.byType(MatchStrip)).height));
      tester.view.physicalSize = const Size(2400, 1080);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.descendant(of: find.byType(MatchStrip), matching: find.text('Set 1')), findsNothing, reason: 'pictures only');
    });
  });

  testWidgets('Add tapped while a page still slides acts on the page that lands (user, 2026-12-19)', (tester) async {
    await pump(tester, [ScanMatch(furret, 9, const []), ScanMatch(sentret, 3, const [])]);
    await tester.tap(find.byTooltip('Next result'));
    await tester.pump(const Duration(milliseconds: 60));
    final add = tester.widget<FilledButton>(find.descendant(of: find.byKey(const ValueKey('scan-add')), matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(add.onPressed, isNotNull, reason: 'never greyed while sliding');
    await tester.tap(find.byKey(const ValueKey('scan-add')));
    await tester.pumpAndSettle();
    expect(find.text('Add Sentret'), findsOneWidget);
  });

  testWidgets('the sections start at the same height on every result; cut lines open in place', (tester) async {
    final long = testCard(
      id: 'swsh3-135',
      name: 'Sentret',
      localId: '135',
      setName: 'World Championships 2023 Yokohama Deck: Pikachu, a very long set name',
    );
    await pump(tester, [ScanMatch(furret, 9, const []), ScanMatch(long, 3, const [])]);
    final top = tester.getTopLeft(find.text('Variants')).dy;
    await tester.tap(find.byTooltip('Next result'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Variants')).dy, top);
    expect(find.text(' · 135/189'), findsOneWidget, reason: 'the number is never cut');
    await tester.tap(find.byIcon(Icons.expand_more).first);
    await tester.pumpAndSettle();
    final full = find.descendant(of: find.byKey(const ValueKey('header-facts')), matching: find.textContaining('a very long set name · 135/189'));
    expect(full, findsOneWidget);
    await tester.tapAt(const Offset(5, 500));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('header-facts')), findsNothing);
    expect(tester.getTopLeft(find.text('Variants')).dy, top);
  });

  testWidgets('from Home: price first, "Add…" asks how many and where (0.18.6)', (tester) async {
    final priced = testCard(prices: const CardPrices(trend: 2, avg30: 1.6));
    await pump(tester, [ScanMatch(priced, 9, const ['number'])], fromHome: true);
    expect(find.byKey(const ValueKey('headline-price')), findsOneWidget);
    expect(find.text('+25% vs 30-day avg'), findsOneWidget);
    expect(find.text('Quantity'), findsNothing);
    expect(find.text('Scan again'), findsOneWidget);
    expect(find.byKey(const ValueKey('page-position')), findsNothing, reason: 'one match: no count');
    expect(find.byTooltip('Next result'), findsNothing, reason: 'one match: no arrows');

    await tester.tap(find.byKey(const ValueKey('scan-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanResultScreen), findsOneWidget, reason: 'Cancel: just a price check');

    await tester.tap(find.byKey(const ValueKey('scan-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byTooltip('One more')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('add-to')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C').last);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
    await tester.pumpAndSettle();
    expect(find.byType(ScanResultScreen), findsNothing);
    expect(popped, isTrue);
    final messages = ProviderScope.containerOf(tester.element(find.text('open'))).read(messagesProvider);
    expect(messages.single.text, 'Added Furret ×2 to C');
    expect(messages.single.onUndo, isNotNull, reason: 'Undo after adding, on by default (0.18.8)');
    expect((await repo.cards(collectionId)).single.quantity, 2);
  });

  testWidgets('the bottom buttons are never cut off, even with large text (user, 0.14.0)', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final fromHome in [true, false]) {
      await pump(tester, [ScanMatch(furret, 9, const ['number'])], fromHome: fromHome);
      for (final label in ['Add', 'Scan again']) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
        expect(paragraph.didExceedMaxLines, isFalse, reason: label);
        expect(
          paragraph.getMaxIntrinsicHeight(paragraph.size.width),
          lessThanOrEqualTo(paragraph.size.height + 0.5),
          reason: '$label: all its lines are shown',
        );
      }
      await tester.tap(find.text('Scan again'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Scan again goes back to the camera without adding', (tester) async {
    await pump(tester, [ScanMatch(furret, 9, const ['number'])]);
    await tester.tap(find.text('Scan again'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanResultScreen), findsNothing);
    expect(popped, isNull);
    expect(await repo.cards(collectionId), isEmpty);
  });

  group('own photo', () {
    const corners = [Offset(.1, .1), Offset(.9, .1), Offset(.9, .9), Offset(.1, .9)];
    const message = 'TCGdex has no picture of this card.\nThis photo will be used instead.';
    late Directory dir;
    late List<String> cropped;
    late OwnPhotoStore store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('own_scan');
      store = OwnPhotoStore(dir);
      cropped = [];
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<void> open(
      WidgetTester tester, {
      required _FixedPictures images,
      List<ScanMatch>? matches,
      CardPhoto photo = const CardPhoto('first', corners),
    }) => pump(
      tester,
      matches ?? [ScanMatch(furret, 9, const [])],
      images: images,
      photo: photo,
      onRetake: () async => const CardPhoto('second', corners),
      extra: [
        ownPhotoStoreProvider.overrideWithValue(store),
        photoCropperProvider.overrideWithValue((path, _) async {
          cropped.add(path);
          return Uint8List.fromList([...File('assets/icon/app_icon.png').readAsBytesSync(), cropped.length]);
        }),
      ],
    );

    Future<void> add(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('scan-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-to')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('C').last);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
      // Saving writes a real file.
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ScanResultScreen), findsNothing);
      expect(await repo.cards(collectionId), hasLength(1));
    }

    final link = find.byKey(const ValueKey('photo-link'));

    testWidgets('no picture: placeholder and a link; the photo page has Retake and Adjust; adding saves the photo', (tester) async {
      await open(tester, images: _FixedPictures(repo, none: {'en:swsh3-136'}));
      expect(link, findsOneWidget);
      expect(find.descendant(of: link, matching: find.textContaining('your photo will be used instead', findRichText: true)), findsOneWidget);
      expect(find.text('Retake'), findsNothing, reason: 'on the photo page only (user, 2026-12-19)');
      expect(cropped, ['first']);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(ScanPhotoScreen), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      await tester.tap(find.text('Retake'));
      await tester.pump();
      await tester.pump();
      expect(cropped, ['first', 'second']);
      expect(dir.listSync(), isEmpty, reason: 'nothing kept before the card is added');
      await leavePage(tester);
      await tester.pumpAndSettle();
      expect(find.text('Is this your card?'), findsOneWidget, reason: 'same match, not identified again');
      await add(tester);
      final photos = await tester.runAsync(() => store.load(owned: {'en:swsh3-136'}));
      expect(photos!['en:swsh3-136']!.readAsBytesSync().last, 2, reason: 'the second photo');
    });

    testWidgets('the placeholder opens the photo page too', (tester) async {
      await open(tester, images: _FixedPictures(repo, none: {'en:swsh3-136'}));
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Your photo'));
      await tester.pumpAndSettle();
      expect(find.byType(ScanPhotoScreen), findsOneWidget);
    });

    void expectNotMentioned() {
      expect(link, findsNothing);
      expect(find.textContaining('TCGdex'), findsNothing);
    }

    testWidgets('never mentioned when there is a picture, or when that is unknown', (tester) async {
      await open(tester, images: _FixedPictures(repo, found: {'en:swsh3-136'}));
      expectNotMentioned();
      expect(cropped, isEmpty);
      await add(tester);
      expect(dir.listSync(), isEmpty);
    });

    testWidgets('never mentioned when the lookup failed (offline)', (tester) async {
      await open(tester, images: _FixedPictures(repo));
      expectNotMentioned();
    });

    testWidgets('decided for each match; the sections stay put', (tester) async {
      await open(
        tester,
        images: _FixedPictures(repo, none: {'en:swsh3-136'}, found: {'en:swsh3-135'}),
        matches: [ScanMatch(furret, 9, const []), ScanMatch(sentret, 3, const [])],
      );
      expect(link, findsOneWidget);
      final top = tester.getTopLeft(find.text('Variants')).dy;
      await tester.tap(find.byTooltip('Next result'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expectNotMentioned();
      expect(tester.getTopLeft(find.text('Variants')).dy, top);
      // Real time to decode the page's and the strip's picture: their loading
      // boxes never settle. None may be left, the placeholder's either (0.42.0).
      for (var i = 0; i < 100 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await add(tester);
      expect(dir.listSync(), isEmpty, reason: 'the added card has a picture');
    });

    testWidgets('a photo without corners (gallery) is used too: same link, the photo page opens (user, 0.22.0)', (tester) async {
      await open(tester, images: _FixedPictures(repo, none: {'en:swsh3-136'}), photo: const CardPhoto('gallery'));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PhotoAdjustScreen), findsNothing, reason: 'never opened unasked (user, 0.14.4)');
      expect(find.descendant(of: link, matching: find.textContaining('your photo will be used instead', findRichText: true)), findsOneWidget);
      expect(find.textContaining('use your photo instead', findRichText: true), findsNothing);
      expect(cropped, ['gallery'], reason: 'cut out from a starting frame');
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(ScanPhotoScreen), findsOneWidget, reason: 'the photo page, not Adjust');
      expect(find.byType(PhotoAdjustScreen), findsNothing);
      expect(find.text('Adjust'), findsOneWidget);
    });
  });

  testWidgets('no match: offers search prefilled with the name read', (tester) async {
    await pump(tester, const []);
    expect(find.text('No match'), findsOneWidget);
    expect(find.textContaining('Read:'), findsNothing, reason: 'user: removed in 0.8.5');
    await tester.tap(find.text('Search by name'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Furret'), findsOneWidget);
    expect(find.textContaining('swsh3-136'), findsOneWidget, reason: 'search ran on open');
  });

  testWidgets('offline: says so, and looks the same photo up again (0.15.0)', (tester) async {
    final catalog = FakeCatalog([furret, sentret])..failWith = CatalogException('TCGdex unreachable: SocketException');
    await pump(
      tester,
      const [],
      lookupError: catalog.failWith,
      extra: [scanServiceProvider.overrideWithValue(ScanService(_NoOcr(), catalog))],
    );
    expect(find.text('No connection'), findsOneWidget);
    expect(find.text("Can't reach the card database. Check the internet connection."), findsOneWidget);
    expect(find.text("Couldn't identify this card."), findsNothing);
    // Two buttons on the bar (user, 0.45.1; was one under the message).
    for (final label in ['Scan again', 'Look up again']) {
      expect(find.descendant(of: find.byKey(const ValueKey('bottom-bar')), matching: find.text(label)), findsOneWidget);
    }

    await tester.tap(find.text('Look up again'));
    await tester.pumpAndSettle();
    expect(find.text('No connection'), findsOneWidget, reason: 'still offline');

    catalog.failWith = null;
    await tester.tap(find.text('Look up again'));
    await tester.pumpAndSettle();
    expect(find.text('Is this your card?'), findsOneWidget);
    expect(find.descendant(of: find.byType(CardHeader), matching: find.text('Furret')), findsOneWidget);
  });

  testWidgets('the match picture opens full screen (0.15.2)', (tester) async {
    await pump(tester, [ScanMatch(furret, 9, const [])], images: _FixedPictures(repo, found: {'en:swsh3-136'}));
    await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show full screen'));
    await tester.pumpAndSettle();
    expect(find.byType(PictureViewer), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(PictureViewer), matching: find.byTooltip('Close')));
    await tester.pumpAndSettle();
    expect(find.text('Is this your card?'), findsOneWidget);
  });

  testWidgets('no match while online: Scan again and Search by name on the bottom bar (user, 0.45.1)', (tester) async {
    await pump(tester, const []);
    expect(find.text('No match'), findsOneWidget);
    expect(find.text("Couldn't identify this card."), findsOneWidget);
    final bar = find.byKey(const ValueKey('bottom-bar'));
    expect(find.descendant(of: bar, matching: find.text('Search by name')), findsOneWidget);
    await tester.tap(find.descendant(of: bar, matching: find.text('Scan again')));
    await tester.pumpAndSettle();
    expect(find.text('No match'), findsNothing, reason: 'back to where the scan came from');
  });

  testWidgets('after adding from the search, back skips the settled question', (tester) async {
    await pump(tester, const []);
    await tester.tap(find.text('Search by name'));
    await tester.pumpAndSettle();
    // Twice: the scan screen is already gone the second time.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.textContaining('swsh3-136'));
      await tester.pumpAndSettle();
      await addOnCardPage(tester, to: 'C');
      // The card page stays after adding (user, 0.20.5); Back goes to Find.
      expect(find.byType(CardDetailScreen), findsOneWidget);
      await leavePage(tester);
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
    }
    expect((await repo.cards(collectionId)).single.quantity, 1 + 1);
    await leavePage(tester);
    await tester.pumpAndSettle();
    expect(find.byType(ScanResultScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('each page shows its own stored picture; no stale one while loading', (tester) async {
    final images = _PendingImages(repo);
    await pump(tester, [ScanMatch(furret, 9, const []), ScanMatch(sentret, 3, const [])], images: images);
    final photo = File('test/fixtures/scan_photo.jpg').absolute;
    Finder picture(String name) => find.descendant(
      of: find.ancestor(of: find.text(name), matching: find.byType(CardHeader)),
      matching: find.byType(Image),
    );
    expect(picture('Furret'), findsNothing, reason: 'still loading');
    images.pending['en:swsh3-136']!.complete(photo);
    await tester.pump();
    await tester.pump();
    expect(picture('Furret'), findsOneWidget);

    await tester.tap(find.byTooltip('Next result'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(picture('Sentret'), findsNothing, reason: "not the other card's picture");
    images.pending['en:swsh3-135']!.complete(photo);
    await tester.pump();
    await tester.pump();
    expect(picture('Sentret'), findsOneWidget);
  });

  testWidgets('search results without a thumbnail get the stored picture, released on close', (tester) async {
    final images = _PendingImages(repo);
    await pump(tester, const [], images: images);
    await tester.tap(find.text('Search by name'));
    await tester.pump();
    // Frame by frame: CardRoute doesn't skip ahead over one long frame.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(images.views, {'en:swsh3-136': 1});
    images.pending['en:swsh3-136']!.complete(File('test/fixtures/scan_photo.jpg').absolute);
    await tester.pump();
    await tester.pump();
    expect(find.descendant(of: find.byType(CardImage), matching: find.byType(Image)), findsOneWidget);
    await leavePage(tester);
    await tester.pumpAndSettle();
    expect(images.views, {'en:swsh3-136': 0});
  });
}

/// Lookups that answer at once: found, none, or (neither) failed.
class _FixedPictures extends _PendingImages {
  _FixedPictures(super.misses, {this.found = const {}, this.none = const {}});

  final Set<String> found, none;

  @override
  Future<Picture> picture(CardRef ref) async {
    views[ref.key] = (views[ref.key] ?? 0) + 1;
    return (
      file: found.contains(ref.key) ? File('assets/icon/app_icon.png').absolute : null,
      none: none.contains(ref.key),
    );
  }
}

/// Pictures that arrive when the test completes them.
class _PendingImages extends ImageStore {
  _PendingImages(ImageMissLog misses)
    : super(
        directory: Directory.systemTemp,
        client: MockClient((_) async => http.Response('', 404)),
        catalog: FakeCatalog(const []),
        misses: misses,
      );

  final pending = <String, Completer<File?>>{};

  @override
  File? cached(CardRef ref) => null;

  @override
  Future<Picture> picture(CardRef ref) async {
    views[ref.key] = (views[ref.key] ?? 0) + 1;
    return (file: await (pending[ref.key] ??= Completer()).future, none: false);
  }

  final views = <String, int>{};

  @override
  void release(CardRef ref) => views[ref.key] = views[ref.key]! - 1;
}

class _NoOcr implements OcrService {
  @override
  Future<OcrPage> read(String imagePath) => throw StateError('the photo is not read again');
  @override
  Future<OcrPage> readStrips(String imagePath, List<Offset> corners) => read(imagePath);
  @override
  Future<void> warmUp() async {}
  @override
  Future<void> dispose() async {}
}
