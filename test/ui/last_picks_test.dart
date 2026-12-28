import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/search_sort.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/collection_screen.dart';
import 'package:kenjis_card_collection/ui/last_picks.dart';
import 'package:kenjis_card_collection/ui/scan_screen.dart';
import 'package:kenjis_card_collection/ui/search_screen.dart';
import 'package:kenjis_card_collection/ui/widgets/add_dialog.dart';
import 'package:kenjis_card_collection/ui/widgets/move_copy_dialog.dart';
import 'package:kenjis_card_collection/ui/widgets/owned_rows.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// The next Add, Move or copy starts where the last one went.
void main() {
  late Database db;
  late CollectionRepository repo;
  late int binder, box, trades;
  final one = testCard(id: 'sv03-125', localId: '125', name: 'Charizard ex');
  final two = testCard(id: 'base1-4', localId: '4', name: 'Charizard');

  setUp(() async {
    SearchScreen.lastTab = SearchScreen.allCardsTab;
    SearchScreen.lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    binder = await repo.createCollection('Binder');
    box = await repo.createCollection('Box');
    trades = await repo.createCollection('Trades');
  });
  tearDown(() => db.close());

  late ProviderContainer container;
  LastPicks picks() => container.read(lastPicksProvider);

  /// A page with a button that opens [screen].
  Future<void> start(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          collectionRepositoryProvider.overrideWithValue(repo),
          catalogProvider.overrideWithValue(FakeCatalog([one, two])),
          exchangeRateSourceProvider.overrideWithValue(FakeRates()),
          imageStoreProvider.overrideWithValue(
            ImageStore(
              directory: Directory.systemTemp.createTempSync('last_picks_images'),
              client: MockClient((_) async => http.Response('', 404)),
              catalog: FakeCatalog(const []),
              misses: repo,
            ),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.text('open')), listen: false);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, {bool mine = false}) async {
    await tester.enterText(find.byType(TextField), 'chari');
    await tester.pump(SearchScreen.typingPause);
    await tester.pumpAndSettle();
    if (!mine) return;
    await tester.tap(find.text('My cards'));
    await tester.pumpAndSettle();
  }

  Future<void> openCard(WidgetTester tester, String id) async {
    await tester.tap(find.textContaining('\n$id'));
    await tester.pumpAndSettle();
  }

  Future<void> leave(WidgetTester tester) async {
    await leavePage(tester);
    await tester.pumpAndSettle();
  }

  Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);

  Future<void> tapIn(WidgetTester tester, String button) async {
    await tester.tap(inDialog(find.widgetWithText(button == 'Cancel' ? TextButton : FilledButton, button)));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String key, String name) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }

  /// The collection id picked in To.
  int? to(WidgetTester tester, String key) => tester
      .widget<LabeledDropdown<int>>(
        find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(LabeledDropdown<int>)),
      )
      .value;

  /// The collection named in From.
  bool from(String name) =>
      find.descendant(of: find.byKey(const ValueKey('from')), matching: find.text(name)).hitTestable().evaluate().isNotEmpty;

  bool copying(WidgetTester tester) =>
      tester.widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>)).selected.single;

  Future<void> openMove(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('bar-move')));
    await tester.pumpAndSettle();
    expect(find.byType(MoveCopyDialog), findsOneWidget);
  }

  testWidgets('Find: Add starts on the last To until Find closes, then on the collection it was opened in', (tester) async {
    await start(tester, SearchScreen(collectionId: binder));
    await type(tester);
    await openCard(tester, 'sv03-125');
    await addOnCardPage(tester);
    expect(to(tester, 'add-to'), binder);
    await pick(tester, 'add-to', 'Box');
    await tapIn(tester, 'Cancel');
    expect(picks().addTo, isNull, reason: 'cancelled: not remembered');

    await addOnCardPage(tester, to: 'Trades');
    await leave(tester);
    await openCard(tester, 'base1-4');
    await addOnCardPage(tester);
    expect(find.byType(AddDialog), findsOneWidget);
    expect(to(tester, 'add-to'), trades);
    await tapIn(tester, 'Add');
    expect(await repo.cards(trades), hasLength(2));
    expect(picks().moveTo, isNull, reason: 'Move or copy keeps its own');
    await leave(tester);

    await leave(tester); // Find
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await type(tester);
    await openCard(tester, 'sv03-125');
    await addOnCardPage(tester);
    expect(to(tester, 'add-to'), binder);
  });

  testWidgets('Find: Add starts on the collection just made in To', (tester) async {
    await start(tester, const SearchScreen());
    await type(tester);
    await openCard(tester, 'sv03-125');
    await addOnCardPage(tester);
    expect(to(tester, 'add-to'), isNull);
    await pick(tester, 'add-to', 'New collection…');
    await tester.enterText(find.byKey(const ValueKey('new-collection-name')), 'Gifts');
    await tester.pumpAndSettle();
    await tapIn(tester, 'Add');
    await addOnCardPage(tester);
    final gifts = (await repo.collections()).firstWhere((c) => c.name == 'Gifts').id;
    expect(to(tester, 'add-to'), gifts);
  });

  testWidgets('Find: Move or copy starts on the last switch, From and To; To stays empty where it is From', (tester) async {
    for (final c in [one, two]) {
      await repo.addCard(binder, c, CardVariant.normal, quantity: 2);
      await repo.addCard(box, c, CardVariant.normal, quantity: 2);
    }
    await start(tester, const SearchScreen());
    await type(tester);
    await openCard(tester, 'sv03-125');
    await openMove(tester);
    expect((copying(tester), from('Binder'), to(tester, 'to')), (false, true, null));
    await tester.tap(inDialog(find.text('Copy')).first);
    await pick(tester, 'from', 'Box');
    await pick(tester, 'to', 'Trades');
    await tapIn(tester, 'Copy');
    await leave(tester);

    await openCard(tester, 'base1-4');
    await openMove(tester);
    expect((copying(tester), from('Box'), to(tester, 'to')), (true, true, trades));
    await pick(tester, 'to', 'Binder');
    await tapIn(tester, 'Copy');
    expect(picks().addTo, isNull, reason: 'Add keeps its own');
    await openMove(tester);
    await pick(tester, 'from', 'Binder');
    expect(to(tester, 'to'), isNull, reason: 'not to where it already is');
  });

  testWidgets('My cards of one collection: From is that collection, not the last one', (tester) async {
    await repo.addCard(binder, one, CardVariant.normal);
    await repo.addCard(box, one, CardVariant.normal);
    await start(tester, SearchScreen(collectionId: binder));
    picks().moved(from: box, to: trades, copy: false);
    await type(tester, mine: true);
    await openCard(tester, 'sv03-125');
    await openMove(tester);
    expect((from('Binder'), to(tester, 'to')), (true, trades));
  });

  testWidgets('My cards of every collection: a tile stands for them all, so From is the last one', (tester) async {
    await repo.addCard(binder, one, CardVariant.normal);
    await repo.addCard(box, one, CardVariant.normal);
    await start(tester, const SearchScreen());
    picks().moved(from: box, to: trades, copy: false);
    await type(tester, mine: true);
    await openCard(tester, 'sv03-125');
    await openMove(tester);
    expect(from('Box'), isTrue);
  });

  testWidgets('leaving a collection forgets them; so does closing Scan, not the photo camera', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/camera'),
      (_) async => <Object>[],
    );
    for (final (screen, forgets) in [
      (CollectionScreen(collectionId: binder), true),
      (const ScanScreen(), true),
      (const ScanScreen.photo(), false),
    ]) {
      await start(tester, screen);
      picks()
        ..addTo = trades
        ..moved(from: binder, to: trades, copy: true);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final p = picks();
      expect(
        (p.addTo, p.moveFrom, p.moveTo, p.copy),
        forgets ? (null, null, null, false) : (trades, binder, trades, true),
        reason: '$screen',
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Find opened from a scan is part of it: closing it keeps them', (tester) async {
    await start(tester, SearchScreen(onAdded: () {}));
    picks().addTo = trades;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(picks().addTo, trades);
  });
}
