import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/display.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/ui/card_detail_screen.dart';
import 'package:kenjis_card_collection/ui/card_pager.dart';
import 'package:kenjis_card_collection/ui/card_route.dart';
import 'package:kenjis_card_collection/ui/catalog_offline.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/ui/collection_screen.dart';
import 'package:kenjis_card_collection/ui/gallery/binder_gallery.dart';
import 'package:kenjis_card_collection/ui/gallery/card_tile.dart';
import 'package:kenjis_card_collection/ui/gallery/card_viewer.dart';
import 'package:kenjis_card_collection/ui/gallery/cover_flow_gallery.dart';
import 'package:kenjis_card_collection/ui/gallery/grid_gallery.dart';
import 'package:kenjis_card_collection/ui/gallery/list_gallery.dart';
import 'package:kenjis_card_collection/ui/home_screen.dart';
import 'package:kenjis_card_collection/ui/prices/price_widgets.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:kenjis_card_collection/ui/widgets/messages.dart';
import 'package:kenjis_card_collection/ui/widgets/owned_rows.dart';
import 'package:kenjis_card_collection/ui/widgets/variant_lines.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';


import '../helpers.dart';

/// The tile of the card with collector number [n] (`Card n`).
Finder tile(String n) =>
    find.byWidgetPredicate((w) => w is CardTile && w.card.ref.localId == n);

/// [f] on the card page (the gallery stays in the tree below it).
Finder inPage(Finder f) => find.descendant(of: find.byType(CardDetailScreen), matching: f);

void main() {
  group('pure layout helpers', () {
    test('grid fits ~4 legible cards across a phone', () {
      expect(GridSize.values.map((s) => s.columns(411)), [5, 4, 3, 2]);
      expect(GridSize.medium.columns(150), GridGallery.minColumns);
      expect(GridSize.medium.columns(4000), GridGallery.maxColumns);
    });

    test('cover flow physics: stops on a card, flings go a limited distance', () {
      double rest(double pixels, double velocity) => CoverFlowPhysics.restingPlace(
        pixels: pixels,
        velocity: velocity,
        itemExtent: 100,
        min: 0,
        max: 2900,
      );
      expect(rest(140, 0), 100);
      expect(rest(160, 0), 200);
      final hard = rest(1000, -3000);
      expect(hard % 100, 0);
      expect(hard, lessThan(1000));
      expect((1000 - hard) / 100, inInclusiveRange(4, 12), reason: 'a hard fling moves several cards, not all');
      expect(rest(100, -20000), 0, reason: 'clamped at the first card');
    });

    test('binder page count', () {
      expect(BinderGallery.pageCount(0, BinderLayout.nine), 1);
      expect(BinderGallery.pageCount(9, BinderLayout.nine), 1);
      expect(BinderGallery.pageCount(10, BinderLayout.nine), 2);
      expect(BinderGallery.pageCount(10, BinderLayout.twelve), 1);
    });

    test('cover flow: centre faces forward, sides turn inwards symmetrically', () {
      final c = coverFlowPlacement(index: 3, position: 3, cardWidth: 200);
      expect((c.dx, c.angle, c.scale), (0.0, 0.0, 1.0));
      final r1 = coverFlowPlacement(index: 4, position: 3, cardWidth: 200);
      final l1 = coverFlowPlacement(index: 2, position: 3, cardWidth: 200);
      expect(r1.dx, -l1.dx);
      expect(r1.angle, -CoverFlowGallery.sideAngle);
      expect(l1.angle, CoverFlowGallery.sideAngle);
      final r2 = coverFlowPlacement(index: 5, position: 3, cardWidth: 200);
      expect(r2.dx, greaterThan(r1.dx));
      expect(r2.angle, r1.angle, reason: 'all side cards share one angle');
      final half = coverFlowPlacement(index: 4, position: 3.5, cardWidth: 200);
      expect(half.angle, closeTo(-CoverFlowGallery.sideAngle / 2, 1e-9));
    });
  });

  testWidgets('placeholder text is not underlined outside a Material', (tester) async {
    // A Hero flight draws the card in the Overlay, outside any Material, where
    // MaterialApp's error text style applies: the placeholder's name got the
    // yellow double underline while a card opened or closed (user, 0.6.3).
    await tester.pumpWidget(
      MaterialApp(home: Center(child: SizedBox(width: 63, height: 88, child: CardPlaceholder(card: testCard().ref)))),
    );
    final texts = tester.widgetList<RichText>(find.byType(RichText)).toList();
    expect(texts.map((t) => t.text.toPlainText()), contains('Furret'));
    for (final t in texts) {
      expect(t.text.style?.decoration ?? TextDecoration.none, TextDecoration.none, reason: '${t.text}');
    }
  });

  testWidgets('placeholder prints name, set, number and rarity', (tester) async {
    final card = testCard();
    Future<List<String>> texts(CardFace? face) async {
      await tester.pumpWidget(
        MaterialApp(home: Center(child: SizedBox(width: 63, height: 88, child: CardPlaceholder(card: card.ref, face: face)))),
      );
      expect(tester.takeException(), isNull);
      return [for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText()];
    }

    expect(await texts(const CardFace(setName: 'Darkness Ablaze', number: '136/189', rarity: 'Uncommon')),
        containsAll(['Furret', 'Darkness Ablaze', 'Uncommon', '136/189']));
    // Search results know only the card id and number.
    expect(await texts(null), containsAll(['Furret', 'swsh3', '136']));
  });

  group('collection views', () {
    late Database db;
    late CollectionRepository repo;
    late int collectionId;
    late Widget app;

    Widget buildApp([AppSettings settings = const AppSettings(), FakeCatalog? catalog, Widget? home]) {
      final noNetwork = MockClient((_) async => http.Response('', 404));
      return ProviderScope(
        overrides: [
          initialSettingsProvider.overrideWithValue(settings),
          settingsRepositoryProvider.overrideWithValue(SettingsRepository(db)),
          collectionRepositoryProvider.overrideWithValue(repo),
          catalogProvider.overrideWithValue(catalog ?? FakeCatalog(const [])),
          imageStoreProvider.overrideWithValue(ImageStore(
            directory: Directory.systemTemp.createTempSync('gallery_images'),
            client: noNetwork,
            catalog: FakeCatalog(const []),
            misses: repo,
          )),
        ],
        child: Consumer(
          builder: (_, ref, _) => MaterialApp(
            navigatorObservers: [ref.watch(popupWatcherProvider)],
            // As the app: clear of the navigation bar (systemBarFit).
            builder: (context, child) => systemBarFit(context, MessageHost(child: child!)),
            // Opened as Home opens it.
            onGenerateRoute: (_) => CardRoute<void>(builder: (_) => home ?? CollectionScreen(collectionId: collectionId)),
          ),
        ),
      );
    }

    setUp(() async {
      sqfliteFfiInit();
      db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
      repo = CollectionRepository(db);
      collectionId = await repo.createCollection('Binder');
      for (var i = 1; i <= 10; i++) {
        await repo.addCard(
          collectionId,
          testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'),
          CardVariant.normal,
        );
      }
      app = buildApp();
    });

    tearDown(() => db.close());

    Future<void> pumpView(WidgetTester tester, GalleryView view, {Widget? custom}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      await repo.updateGallerySettings(collectionId, view: view);
      await tester.pumpWidget(custom ?? app);
      await tester.pumpAndSettle();
    }

    /// Opens the cover flow's centre card: a tap (user, 0.18.7: no turning over).
    Future<void> openFromCoverFlow(WidgetTester tester) async {
      await tester.tapAt(tester.getCenter(find.byType(CoverFlowGallery)) - const Offset(0, 60));
      await tester.pumpAndSettle();
    }

    for (final view in GalleryView.values) {
      testWidgets('${view.label} renders and opens the card page', (tester) async {
        await pumpView(tester, view);
        expect(tester.takeException(), isNull);
        // Every view shows card 1 (as a tile placeholder or caption).
        final first = tile('1');
        if (view == GalleryView.coverFlow) {
          expect(find.text('Card 1'), findsOneWidget);
          await openFromCoverFlow(tester);
        } else {
          expect(first, findsOneWidget);
          await tester.tap(first);
          await tester.pumpAndSettle();
        }
        expect(find.byType(CardDetailScreen), findsOneWidget);
        expect(inPage(find.text('Card 1')), findsWidgets);
        expect(inPage(find.text('In this collection')), findsNothing, reason: 'no bottom bar (0.18.5)');
        expect(inPage(find.byTooltip('More')), findsNothing, reason: 'no ⋮: the floating bar (0.23.0)');
        // Remove, Move or copy, Add, left to right (user, 0.23.0).
        final xs = [
          for (final k in ['bar-remove', 'bar-move', 'bar-add']) tester.getCenter(find.byKey(ValueKey(k))).dx,
        ];
        expect(xs[0] < xs[1] && xs[1] < xs[2], isTrue, reason: '$xs');
        await leavePage(tester);
        await tester.pumpAndSettle();
        expect(find.byType(CardDetailScreen), findsNothing);
      });
    }

    // User, 0.37.2: back in the gallery, a placeholder waited for its batch
    // again: gone for a moment, then faded in.
    for (final view in GalleryView.values) {
      testWidgets('${view.label}: a placeholder back from its card page never goes blank', (tester) async {
        await pumpView(tester, view);
        if (view == GalleryView.coverFlow) {
          await openFromCoverFlow(tester);
        } else {
          await tester.tap(tile('1'));
          await tester.pumpAndSettle();
        }
        await leavePage(tester);
        var seen = 0;
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final gallery = find.descendant(
            of: find.byType(RevealGroup),
            matching: find.byWidgetPredicate((w) => w is CardImage && w.card.name == 'Card 1'),
          );
          for (final image in gallery.evaluate()) {
            seen++;
            final fades = find.descendant(of: find.byWidget(image.widget), matching: find.byType(FadeTransition));
            for (final e in fades.evaluate()) {
              expect((e.widget as FadeTransition).opacity.value, 1, reason: 'frame $i');
            }
          }
        }
        expect(seen, greaterThan(0));
      });
    }

    // User, 0.37.12: price and quantity were there before the card was back.
    for (final view in [GalleryView.grid, GalleryView.binder]) {
      testWidgets('${view.label}: badges go with their card and fade in once it is back', (tester) async {
        await repo.addCard(collectionId, testCard(id: 'sv1-1', localId: '1', name: 'Card 1'), CardVariant.normal);
        await pumpView(tester, view);
        final hero = find.descendant(of: tile('1'), matching: find.byType(CardImage));
        double badge() => tester
            .widgetList<FadeTransition>(find.ancestor(
              of: find.descendant(of: tile('1'), matching: find.byType(PriceBadge), skipOffstage: false),
              matching: find.byType(FadeTransition, skipOffstage: false),
            ))
            .map((f) => f.opacity.value)
            .reduce((a, b) => a * b);
        expect(badge(), 1);

        await tester.tap(tile('1'));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (tile('1').evaluate().isNotEmpty && hero.evaluate().isEmpty) {
            expect(badge(), 0, reason: 'going, frame $i');
          }
        }
        await tester.pumpAndSettle();
        await leavePage(tester);
        final landed = <double>[];
        var away = 0;
        for (var i = 0; i < 80; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (hero.evaluate().isEmpty) {
            away++;
            if (tile('1').evaluate().isNotEmpty) expect(badge(), 0, reason: 'coming back, frame $i');
          } else {
            landed.add(badge());
          }
        }
        expect(away, greaterThan(10));
        expect(landed.first, lessThan(0.2), reason: 'starts as the card lands');
        expect(landed.where((o) => o > 0.1 && o < 0.95).length, greaterThan(5), reason: 'fades: $landed');
        expect(landed.last, 1);
      });
    }

    // User, 0.37.12: often the cards popped in at the end of the page's slide.
    for (final view in GalleryView.values) {
      testWidgets('${view.label}: opened from Home, the cards are in from the first sliding frame', (tester) async {
        await pumpView(tester, view, custom: buildApp(const AppSettings(), null, const HomeScreen()));
        for (final time in ['first', 'second']) {
          await tester.tap(find.text('Binder'));
          var sliding = 0;
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            for (final e in find.byType(SnapshotWidget).evaluate()) {
              if (!(e.widget as SnapshotWidget).controller.allowSnapshotting) continue;
              final page = find.descendant(of: find.byWidget(e.widget), matching: find.byType(CollectionScreen));
              if (page.evaluate().isEmpty) continue;
              sliding++;
              final fade = find.descendant(of: find.byType(RevealGroup), matching: find.byType(FadeTransition));
              expect(fade, findsWidgets, reason: '$time time, frame $i');
              expect(tester.widget<FadeTransition>(fade.first).opacity.value, 1, reason: '$time time, frame $i');
            }
          }
          expect(sliding, greaterThan(10));
          await tester.pumpAndSettle();
          await leavePage(tester);
          await tester.pumpAndSettle();
        }
      });
    }

    // User, 0.37.7: a second copy of the card slid off to the left with the
    // gallery while the card flew to its page: the page transition slides a
    // snapshot of each page, and it was taken with the card still in it.
    for (final view in GalleryView.values) {
      testWidgets('${view.label}: the flying card is not in the snapshot of its page', (tester) async {
        await pumpView(tester, view);
        Future<void> watch(String when) async {
          var used = 0;
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            for (final e in find.byType(SnapshotWidget).evaluate()) {
              if (!(e.widget as SnapshotWidget).controller.allowSnapshotting) continue;
              used++;
              // Not cover flow's reflection, which stays: only what flies.
              final card = find.descendant(
                of: find.descendant(of: find.byWidget(e.widget), matching: find.byType(Hero)),
                matching: find.byWidgetPredicate((w) => w is CardImage && w.card.name == 'Card 1'),
              );
              expect(card, findsNothing, reason: '$when, frame $i');
            }
          }
          expect(used, greaterThan(10), reason: 'snapshots keep the transition smooth ($when)');
        }

        if (view == GalleryView.coverFlow) {
          await tester.tapAt(tester.getCenter(find.byType(CoverFlowGallery)) - const Offset(0, 60));
        } else {
          await tester.tap(tile('1'));
        }
        await watch('opening');
        await tester.pumpAndSettle();
        await leavePage(tester);
        await watch('closing');
        await tester.pumpAndSettle();
      });
    }

    // User, 0.37.9: a pause after the tap, then a jump. The page was built
    // again in the frames in which the card should set off.
    testWidgets('the card page is built once while it opens', (tester) async {
      await pumpView(tester, GalleryView.binder);
      await tester.tap(tile('1'));
      var first = 0;
      for (var i = 0; i < 25; i++) {
        var built = 0;
        debugOnRebuildDirtyWidget = (e, _) {
          e.visitAncestorElements((x) {
            if (x.widget is CardDetailScreen) built++;
            return x.widget is! CardDetailScreen;
          });
        };
        try {
          await tester.pump(const Duration(milliseconds: 16));
        } finally {
          debugOnRebuildDirtyWidget = null;
        }
        if (first == 0) {
          first = built;
        } else {
          // Ink wells and the card's Hero, not the page.
          expect(built, lessThan(first / 5), reason: 'frame $i of the opening');
        }
      }
      expect(first, greaterThan(200), reason: 'the page was seen being built');
      await tester.pumpAndSettle();
    });

    // Text next to a card opens it too (user, 0.6.2), not only the picture.
    for (final (view, text) in [
      (GalleryView.list, 'Card 1'),
      (GalleryView.list, 'Darkness Ablaze · 1/189'),
      (GalleryView.single, 'Card 1'),
      (GalleryView.single, '1 of 10'),
    ]) {
      testWidgets('${view.label}: tapping "$text" opens the card', (tester) async {
        await pumpView(tester, view);
        await tester.tap(find.textContaining(text).first);
        await tester.pumpAndSettle();
        expect(find.byType(CardDetailScreen), findsOneWidget);
      });
    }

    Future<void> openCard(WidgetTester tester, String n) async {
      await tester.tap(tile(n));
      await tester.pumpAndSettle();
    }

    /// Opens card [n]'s page, then its picture full screen.
    Future<void> openPicture(WidgetTester tester, String n) async {
      await openCard(tester, n);
      await tester.tap(inPage(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show full screen')));
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsOneWidget);
    }

    double scale(WidgetTester tester) => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
        .transformationController!
        .value
        .getMaxScaleOnAxis();

    testWidgets('Back with the Own popup open closes the popup only, as on a dialog (0.19.10)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '1');
      await tester.tap(find.byKey(const ValueKey('own-total')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('own-dim')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('own-popup')), findsNothing);
      expect(find.byKey(const ValueKey('own-dim')), findsNothing);
      expect(find.byType(CardDetailScreen), findsOneWidget, reason: 'still on the page');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CardDetailScreen), findsNothing, reason: 'the next Back leaves');
    });

    testWidgets('picture: full screen, only photo actions (none here); double-tap zooms, double-tap again resets', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openPicture(tester, '1');
      final viewer = find.byType(PictureViewer);
      for (final tip in ['More', 'One more', 'Remove', 'Add image']) {
        expect(find.descendant(of: viewer, matching: find.byTooltip(tip)), findsNothing, reason: tip);
      }
      for (final tip in ['Replace image', 'Remove image', 'Save image to device']) {
        expect(find.descendant(of: viewer, matching: find.byTooltip(tip)), findsOneWidget, reason: tip);
      }
      Future<void> doubleTap() async {
        final c = tester.getCenter(find.byType(InteractiveViewer).first);
        await tester.tapAt(c);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(c);
        await tester.pumpAndSettle();
      }

      await doubleTap();
      expect(scale(tester), closeTo(2.5, 0.01));
      expect(viewer, findsOneWidget, reason: 'double tap must not close');
      await doubleTap();
      expect(scale(tester), closeTo(1, 0.01));
    });

    testWidgets('picture: a pinch that starts with a sideways drift zooms', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openPicture(tester, '1');
      final centre = tester.getCenter(find.byType(InteractiveViewer).first);
      // First finger lands and drifts sideways past the drag slop…
      const frame = Duration(milliseconds: 16);
      final a = await tester.startGesture(centre);
      for (var i = 1; i <= 4; i++) {
        await a.moveTo(centre + Offset(-10.0 * i, 0), timeStamp: frame * i);
        await tester.pump(frame);
      }
      // …then the second finger lands and the two spread apart quickly.
      final b = await tester.startGesture(centre + const Offset(60, 0));
      await tester.pump(frame);
      for (var i = 1; i <= 10; i++) {
        await a.moveTo(centre + Offset(-40.0 - 15 * i, 0), timeStamp: frame * (5 + i));
        await b.moveTo(centre + Offset(60.0 + 15 * i, 0), timeStamp: frame * (5 + i));
        await tester.pump(frame);
      }
      await a.up();
      await b.up();
      await tester.pump(frame);
      await tester.pumpAndSettle();
      expect(scale(tester), greaterThan(1.5), reason: 'the pinch zoomed');
    });

    testWidgets('cover flow: a one-card drag moves exactly one card', (tester) async {
      await pumpView(tester, GalleryView.coverFlow);
      final box = tester.getRect(find.byType(CoverFlowGallery));
      final cardWidth = box.width * 0.42;
      await tester.dragFrom(
        Offset(box.center.dx, box.top + box.height * 0.4),
        Offset(-cardWidth * CoverFlowGallery.dragPerCard, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Card 2'), findsOneWidget);
    });

    testWidgets('grid: pinch out shows fewer, larger columns', (tester) async {
      await pumpView(tester, GalleryView.grid);
      double tileWidth() => tester.getSize(tile('1')).width;
      final before = tileWidth();
      final centre = tester.getCenter(find.byType(GridGallery));
      final a = await tester.startGesture(centre - const Offset(40, 0));
      final b = await tester.startGesture(centre + const Offset(40, 0));
      await tester.pump();
      for (var i = 1; i <= 10; i++) {
        await a.moveTo(centre - Offset(40.0 + i * 8, 0));
        await b.moveTo(centre + Offset(40.0 + i * 8, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(tileWidth(), greaterThan(before * 1.3));
    });

    int? qty(List<OwnedCard> cards, String n) =>
        cards.where((c) => c.ref.localId == n).firstOrNull?.quantity;

    testWidgets('holding a card opens no sheet (actions are on the card page)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await tester.longPress(tile('3'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('card page: ⋮ Add… asks how many and where (this collection picked, 0.38.0); live on the page and in the grid (0.18.5)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      await addOnCardPage(tester);
      expect(find.text('Add Card 3'), findsOneWidget);
      expect(find.text('Pick a collection'), findsNothing);
      expect(tester.widget<Text>(find.byKey(const ValueKey('after-Binder'))).data, '2');
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
      await tester.pumpAndSettle();
      expect(find.text('Added Card 3 ×1 to Binder'), findsOneWidget);
      expect(inPage(find.byKey(const ValueKey('own-total'))), findsOneWidget);
      expect(inPage(find.text('Own ×2')), findsWidgets, reason: 'the header tile and the Normal row count it');
      expect(qty(await repo.cards(collectionId), '3'), 2);
      expect(find.byType(CardDetailScreen), findsOneWidget, reason: 'from a collection the page stays');
      await leavePage(tester);
      await tester.pumpAndSettle();
      expect(find.text('×2'), findsOneWidget, reason: 'grid badge');
    });

    for (final view in GalleryView.values) {
      testWidgets('${view.label}: the card page swipes through the collection in the gallery\'s order (user, 0.20.0)', (tester) async {
        await pumpView(tester, view);
        if (view == GalleryView.coverFlow) {
          await openFromCoverFlow(tester);
        } else {
          await tester.tap(tile('1'));
          await tester.pumpAndSettle();
        }
        String shown() => tester.widget<Text>(find.descendant(of: find.byType(AppBar), matching: find.byType(Text)).first).data!;
        expect(shown(), 'Card 1');
        await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
        await tester.pumpAndSettle();
        expect(shown(), 'Card 2');
        await tester.fling(find.byType(PageView), const Offset(400, 0), 1500);
        await tester.pumpAndSettle();
        await tester.fling(find.byType(PageView), const Offset(400, 0), 1500);
        await tester.pumpAndSettle();
        expect(shown(), 'Card 1', reason: 'the first card: nothing before it');
        // "n of m" under the name, ‹ › in the app bar (user, 0.21.0).
        expect(find.text('1 of 10'), findsOneWidget);
        IconButton arrow(String tip) => tester.widget<IconButton>(
          find.ancestor(of: inPage(find.byTooltip(tip)), matching: find.byType(IconButton)).first,
        );
        expect(arrow('Previous card').onPressed, isNull, reason: 'greyed at the first card');
        expect(arrow('Next card').onPressed, isNotNull);
        expect(find.byType(CloseButton), findsOneWidget, reason: 'X closes, no back arrow');
        expect(find.byType(BackButton), findsNothing);
        await tester.tap(find.byTooltip('Next card'));
        await tester.pumpAndSettle();
        expect((shown(), find.text('2 of 10').evaluate().length), ('Card 2', 1));
        await tester.tap(find.byTooltip('Previous card'));
        await tester.pumpAndSettle();
        expect(shown(), 'Card 1');
        await leavePage(tester);
        await tester.pumpAndSettle();
        expect(find.byType(CardDetailScreen), findsNothing);
      });
    }

    testWidgets('offline: "Offline" on Price at once on each card stepped to, tries again every ${CatalogOffline.retryEvery.inSeconds} s, gone when TCGdex answers (user, 0.21.1)', (tester) async {
      final catalog = FakeCatalog([
        for (var i = 1; i <= 10; i++) testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'),
      ])..failWith = CatalogException('No connection');
      await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(), catalog));
      await tester.tap(tile('1'));
      await tester.pumpAndSettle();
      final line = inPage(find.byKey(const ValueKey('price-offline'))).hitTestable();
      expect(line, findsOneWidget);
      // Card 2 still waits for its own answer: the line is there already.
      final gate = Completer<void>();
      catalog.cardGate = gate.future;
      await tester.tap(find.byTooltip('Next card').hitTestable());
      // Not settle: card 2 shows a spinner while it waits.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2 of 10'), findsOneWidget);
      expect(line, findsOneWidget, reason: 'shown before this card failed');
      catalog.cardGate = null;
      gate.complete();
      await tester.pumpAndSettle();
      expect(line, findsOneWidget);
      final asked = catalog.cardRequests.length;
      await tester.pump(CatalogOffline.retryEvery);
      await tester.pumpAndSettle();
      expect(catalog.cardRequests.length, greaterThan(asked), reason: 'tried again by itself');
      expect(line, findsOneWidget, reason: 'still offline: no flicker');
      catalog.failWith = null;
      await tester.pump(CatalogOffline.retryEvery);
      await tester.pumpAndSettle();
      expect(line, findsNothing, reason: 'TCGdex answered');
      await tester.tap(find.byTooltip('Next card').hitTestable());
      await tester.pumpAndSettle();
      expect(line, findsNothing, reason: 'online: no line on the next card');
    });

    testWidgets('the card page comes to rest on whole screen pixels (user, 0.21.1: letters changed between pixels)', (tester) async {
      for (var i = 11; i <= 12; i++) {
        await repo.addCard(collectionId, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
      }
      await pumpView(tester, GalleryView.grid);
      await tester.tap(tile('1'));
      await tester.pumpAndSettle();
      // A short screen, so the page scrolls.
      tester.view.physicalSize = const Size(1080, 1200);
      await tester.pumpAndSettle();
      final list = inPage(find.byType(Scrollable)).first;
      await tester.drag(list, const Offset(0, -77.37));
      await tester.pumpAndSettle();
      final pixels = tester.state<ScrollableState>(list).position.pixels;
      expect(pixels, greaterThan(0));
      final physical = pixels * tester.view.devicePixelRatio;
      expect((physical - physical.round()).abs(), lessThan(1e-6));
    });

    testWidgets('no swiping while the card page opens: the picture flew off with it (user, 0.20.4)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await tester.tap(tile('1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('1 of 10'), findsOneWidget, reason: 'the swipe during the opening did nothing');
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('2 of 10'), findsOneWidget, reason: 'open: swipes work');
    });

    for (final view in GalleryView.values) {
      testWidgets('${view.label}: no scrolling while the card page opens: the picture flew off with it (user, 0.40.0)', (tester) async {
        await pumpView(tester, view);
        if (view == GalleryView.coverFlow) {
          await tester.tapAt(tester.getCenter(find.byType(CoverFlowGallery)) - const Offset(0, 60));
        } else {
          await tester.tap(tile('1'));
        }
        for (var i = 0; i < 30 && find.byType(CardDetailScreen).evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 80));
        final list = find.descendant(of: find.byType(CardDetailScreen), matching: find.byType(ListView)).first;
        double offset() => tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position.pixels;
        await tester.fling(list, const Offset(0, -150), 3000);
        await tester.pumpAndSettle();
        expect(offset(), 0, reason: 'the flick during the opening did nothing');
        await tester.fling(list, const Offset(0, -150), 3000);
        await tester.pumpAndSettle();
        expect(offset(), greaterThan(0), reason: 'open: scrolls');
      });
    }

    testWidgets('a drag still down when the card page has opened scrolls it from there', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await tester.tap(tile('1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final list = find.descendant(of: find.byType(CardDetailScreen), matching: find.byType(ListView)).first;
      final position = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
      final g = await tester.startGesture(tester.getCenter(list));
      await g.moveBy(const Offset(0, -60));
      await tester.pump();
      expect(position.pixels, 0);
      await tester.pumpAndSettle();
      await g.moveBy(const Offset(0, -20));
      expect(position.pixels, closeTo(20, 0.01));
      await g.up();
      await tester.pumpAndSettle();
    });

    for (final view in [GalleryView.grid, GalleryView.list]) {
      testWidgets('${view.label}: a card swiped to that sat under the bottom bar comes out above it', (tester) async {
        for (var i = 11; i <= 40; i++) {
          await repo.addCard(collectionId, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
        }
        await pumpView(tester, view);
        final barTop = tester.getRect(find.byWidgetPredicate((w) => w is Hero && w.tag == 'bottom-bar')).top;
        final height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
        // The first card drawn under the bar, and the one before it.
        var under = 0;
        for (var i = 2; i <= 40 && under == 0; i++) {
          final t = tile('$i');
          if (t.evaluate().isEmpty) break;
          final r = tester.getRect(t);
          if (r.bottom > barTop && r.top < height && tester.getRect(tile('${i - 1}')).bottom <= barTop) under = i;
        }
        expect(under, isNot(0), reason: 'a card under the bar to start with');
        await tester.tap(tile('${under - 1}'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Next card'));
        await tester.pumpAndSettle();
        await leavePage(tester);
        await tester.pumpAndSettle();
        expect(tester.getRect(tile('$under')).bottom, lessThanOrEqualTo(barTop));
      });
    }

    for (final view in GalleryView.values) {
      testWidgets('${view.label}: Back from a card swiped to shows that card in the gallery (user, 0.20.3)', (tester) async {
        for (var i = 11; i <= 40; i++) {
          await repo.addCard(collectionId, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
        }
        await pumpView(tester, view);
        if (view == GalleryView.coverFlow) {
          await openFromCoverFlow(tester);
        } else {
          await tester.tap(tile('1'));
          await tester.pumpAndSettle();
        }
        for (var i = 1; i < 40; i++) {
          await tester.tap(find.byTooltip('Next card'));
          await tester.pumpAndSettle();
        }
        expect(find.text('40 of 40'), findsOneWidget);
        // One picture can fly back: the card shown, not a page kept beside
        // it (user, 0.20.2: two cards flew).
        await tester.drag(find.byType(PageView).first, const Offset(120, 0));
        await tester.pump();
        // Card pictures only, not the bottom bar.
        final heroes = find.descendant(of: find.byType(CardPager), matching: find.byWidgetPredicate((w) => w is Hero && w.tag != 'bottom-bar'));
        expect(heroes.evaluate().length, greaterThan(1), reason: 'mid-swipe: two pages built');
        final enabled = heroes.evaluate().where((e) {
          final mode = e.findAncestorWidgetOfExactType<HeroMode>();
          return mode == null || mode.enabled;
        });
        expect(enabled, hasLength(1));
        await tester.pumpAndSettle();
        expect(find.text('40 of 40'), findsOneWidget);
        await leavePage(tester);
        await tester.pumpAndSettle();
        expect(find.byType(CardDetailScreen), findsNothing);
        switch (view) {
          case GalleryView.coverFlow:
            expect(find.text('Card 40'), findsOneWidget, reason: 'centred');
          case GalleryView.single:
            expect(find.text('40 of 40'), findsOneWidget);
          case GalleryView.binder:
            expect(find.text('5 of 5'), findsOneWidget);
          case GalleryView.grid || GalleryView.list:
            final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
            final r = tester.getRect(tile('40'));
            expect(screen.contains(r.topLeft) && screen.contains(r.bottomRight - const Offset(1, 1)), isTrue, reason: '$r');
        }
      });
    }

    // User, 0.47.4: in Cover flow only the reflection was left of a card.
    for (final view in GalleryView.values) {
      void expectNoneMissing(WidgetTester tester, String when) {
        final cards = find.byType(CardHero).evaluate().toList();
        expect(cards, isNotEmpty);
        for (final e in cards) {
          expect(
            find.descendant(of: find.byWidget(e.widget), matching: find.byType(CardImage)),
            findsOneWidget,
            reason: '${(e.widget as CardHero).card.name} is missing $when',
          );
        }
      }

      Future<void> open(WidgetTester tester) async {
        await pumpView(tester, view);
        if (view == GalleryView.coverFlow) {
          await openFromCoverFlow(tester);
        } else {
          await tester.tap(tile('1'));
          await tester.pumpAndSettle();
        }
        expect(find.byType(CardDetailScreen), findsOneWidget);
      }

      testWidgets('${view.label}: the card opened is there again after swiping to the next one and Back', (tester) async {
        await open(tester);
        await tester.tap(find.byTooltip('Next card'));
        await tester.pumpAndSettle();
        await leavePage(tester);
        await tester.pumpAndSettle();
        expectNoneMissing(tester, 'after Back');
        if (view != GalleryView.coverFlow) return;
        await tester.tap(find.byTooltip('Previous card'));
        await tester.pumpAndSettle();
        expect(find.text('1 of 10'), findsOneWidget);
        expectNoneMissing(tester, 'in the centre again');
      });

      testWidgets('${view.label}: the card opened is there again after the order changed behind its page', (tester) async {
        await open(tester);
        await repo.addCard(collectionId, testCard(id: 'sv0-1', localId: '0', name: 'Aaa'), CardVariant.normal);
        await repo.updateGallerySettings(collectionId, sort: CardSort.name);
        final container = ProviderScope.containerOf(tester.element(find.byType(CardDetailScreen)));
        container.invalidate(collectionsProvider);
        container.invalidate(allOwnedCardsProvider);
        container.invalidate(collectionCardsProvider(collectionId));
        await tester.pumpAndSettle();
        await leavePage(tester);
        await tester.pumpAndSettle();
        expectNoneMissing(tester, 'after Back');
      });
    }

    testWidgets('card page: remove at ×1 closes the page; Undo brings the card back', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      final before = (await repo.cards(collectionId)).firstWhere((c) => c.ref.localId == '3');
      await removeOnCardPage(tester);
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), isNull);
      expect(find.byType(CardDetailScreen), findsNothing);
      expect(find.text('Removed Card 3 from Binder'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final back = (await repo.cards(collectionId)).firstWhere((c) => c.ref.localId == '3');
      expect((back.id, back.addedAt, back.quantity), (before.id, before.addedAt, 1));
      expect(tile('3'), findsOneWidget);
    });

    testWidgets('the Undo bar goes away by itself', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      await removeOnCardPage(tester);
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsWidgets);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('quick removals: each card gets its own Undo', (tester) async {
      await pumpView(tester, GalleryView.grid);
      for (final n in ['3', '4', '5']) {
        await openCard(tester, n);
        await removeOnCardPage(tester);
        await tester.pumpAndSettle();
      }
      expect(await repo.cards(collectionId), hasLength(7));
      for (final n in [3, 4]) {
        expect(find.text('Removed Card $n from Binder'), findsOneWidget);
        expect(find.text('Undo'), findsOneWidget, reason: 'one at a time');
        await tester.pump(messageDuration);
        await tester.pumpAndSettle();
      }
      expect(find.text('Removed Card 5 from Binder'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final left = await repo.cards(collectionId);
      expect((qty(left, '3'), qty(left, '4'), qty(left, '5')), (null, null, 1));
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('a message sits in the same place on the card page and in the gallery', (tester) async {
      await pumpView(tester, GalleryView.grid);
      final messages = ProviderScope.containerOf(tester.element(find.byType(CollectionScreen)))
          .read(messagesProvider.notifier);
      messages.show('Hello');
      await tester.pumpAndSettle();
      final at = tester.getRect(find.text('Hello'));
      final appBar = tester.getRect(find.byType(AppBar));
      expect(at.top, greaterThan(appBar.bottom), reason: 'title bar buttons stay free');
      // Steps aside for a menu, which opens in the same place.
      await tester.tap(find.byTooltip('Display options'));
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsNothing);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsOneWidget);
      await openCard(tester, '3');
      expect(tester.getRect(find.text('Hello')), at);
      // Swiped up: gone.
      await tester.fling(find.text('Hello'), const Offset(0, -200), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsNothing);
    });

    testWidgets('with "Offer Undo" off, removing a card shows no message', (tester) async {
      await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(offerUndo: false)));
      await openCard(tester, '3');
      await removeOnCardPage(tester);
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), isNull);
      expect(find.text('Removed Card 3 from Binder'), findsNothing);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('with "Confirm before removing" on, removing asks first', (tester) async {
      await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(confirmRemove: true)));
      await openCard(tester, '3');
      await removeOnCardPage(tester);
      await tester.pumpAndSettle();
      expect(find.text('Remove Card 3 (Normal) ×1 from Binder?'), findsOneWidget, reason: 'names the collection (user, 0.18.1)');
      expect(tester.widget<AlertDialog>(find.byType(AlertDialog).last).title, isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), 1);
      expect(find.text('Undo'), findsNothing);
      expect(find.byType(CardDetailScreen), findsOneWidget);

      await removeOnCardPage(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), isNull);
      expect(find.byType(CardDetailScreen), findsNothing);
      expect(find.text('Undo'), findsWidgets, reason: 'Undo is still offered');
    });

    testWidgets('card page: Remove… of the only copy still asks Variant and From, then closes the page (0.18.9)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '10');
      await tester.tap(find.byKey(const ValueKey('bar-remove')));
      await tester.pumpAndSettle();
      expect(find.text('Remove Card 10'), findsOneWidget, reason: 'the dialog, a single copy too');
      expect(find.byKey(const ValueKey('from')), findsOneWidget);
      // One variant owned: Variant still names it, greyed out (user, 0.19.0).
      expect(tester.widget<LabeledDropdown<CardVariant>>(find.byKey(const ValueKey('variant'))).onChanged, isNull);
      expect(find.descendant(of: find.byKey(const ValueKey('variant')), matching: find.text('Normal')), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Remove')));
      await tester.pumpAndSettle();
      expect(find.byType(CardDetailScreen), findsNothing);
      expect(qty(await repo.cards(collectionId), '10'), isNull);
      expect(find.text('Removed Card 10 from Binder'), findsOneWidget);
    });

    bool controlsShown(WidgetTester tester) =>
        tester.widget<IgnorePointer>(
          find.ancestor(of: find.descendant(of: find.byType(PictureViewer), matching: find.byTooltip('Close')), matching: find.byType(IgnorePointer)).first,
        ).ignoring ==
        false;

    testWidgets('picture: a single tap hides the bars and shows them again; zoomed in, they hide', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openPicture(tester, '1');
      expect(controlsShown(tester), isTrue);
      final c = tester.getCenter(find.byType(InteractiveViewer).first);
      Future<void> doubleTap() async {
        await tester.tapAt(c);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(c);
        await tester.pumpAndSettle();
      }

      await doubleTap();
      expect(controlsShown(tester), isFalse, reason: 'double-tap zoom');
      expect(find.byType(PictureViewer), findsOneWidget);
      await doubleTap();
      expect(controlsShown(tester), isTrue, reason: 'back at full size');
      // A single tap waits out the double-tap window, then hides the bars,
      // Android's too; another shows them. It never closes.
      final modes = <bool>[]; // Android's bars shown, or not
      const channel = MethodChannel('SystemBarsChannel');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        expect(args['ms'], 180, reason: 'in step with the viewer\'s bars');
        modes.add(args['show'] as bool);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      await tester.tapAt(c);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsOneWidget);
      expect(controlsShown(tester), isFalse, reason: 'tapped: picture alone');
      expect(modes, [false]);
      expect(tester.widget<AnimatedOpacity>(find.ancestor(of: find.byType(PhotoBar), matching: find.byType(AnimatedOpacity)).first).opacity, 0);
      await tester.tapAt(c);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(controlsShown(tester), isTrue, reason: 'tapped again');
      expect(modes.last, isTrue);
      // Hidden, Back still closes and Android's bars come back.
      await tester.tapAt(c);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(modes, [false, true, false, true], reason: 'as it starts to close');
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(const ValueKey('bottom-bar')), findsNWidgets(2), reason: 'each page keeps its own: no bar flies in over them at once');
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsNothing);
      expect(find.byType(CardDetailScreen), findsOneWidget);
      expect(modes, [false, true, false, true]);

      // Closed with its bars shown, Android's aren't asked for again (user,
      // 0.35.0: they flickered).
      modes.clear();
      await tester.tap(find.bySemanticsLabel(RegExp('^Show full screen')).first);
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(PictureViewer), matching: find.byType(CloseButton)));
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsNothing);
      expect(modes, isEmpty);
    });

    testWidgets('picture: drag down closes back to the card page; a short drag springs back', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openPicture(tester, '1');
      final card = find.byType(InteractiveViewer).first;
      await tester.drag(card, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsOneWidget);
      await tester.drag(card, const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsNothing);
      expect(find.byType(CardDetailScreen), findsOneWidget);
    });

    for (final landscape in [false, true]) {
      testWidgets('picture: card and bars stay put while Android\'s bars go and come back, landscape: $landscape (user, 0.32.0–0.33.0)', (tester) async {
        // Three buttons: below, or beside in landscape. The camera's cutout
        // keeps some room with the bars hidden.
        final shown = landscape ? const FakeViewPadding(left: 60, top: 80, right: 126) : const FakeViewPadding(top: 80, bottom: 126);
        final hidden = landscape ? const FakeViewPadding(left: 60) : const FakeViewPadding(top: 80);
        addTearDown(tester.view.resetPadding);
        await pumpView(tester, GalleryView.grid);
        if (landscape) tester.view.physicalSize = const Size(2400, 1080);
        tester.view.padding = shown;
        await tester.pumpAndSettle();
        await openPicture(tester, '1');
        final viewer = find.byType(PictureViewer);
        Rect part(Type t) => tester.getRect(find.descendant(of: viewer, matching: find.byType(t)).first);
        List<Rect> bars() => [part(AppBar), part(CloseButton), part(PhotoBar)];
        double opacity() => tester
            .widget<FadeTransition>(find.ancestor(of: find.descendant(of: viewer, matching: find.byType(AppBar)), matching: find.byType(FadeTransition)).first)
            .opacity
            .value;
        final card = part(CardImage), before = bars();
        final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(card.center.dx, moreOrLessEquals(tester.view.physicalSize.width / tester.view.devicePixelRatio / 2, epsilon: 0.5));

        // Android's room changes [late] frames after the tap.
        for (final late in [0, 1, 5]) {
          for (final on in [false, true]) {
            await tester.tapAt(card.center);
            await tester.pump(const Duration(milliseconds: 310)); // not a double tap
            var last = part(CardImage);
            for (var i = 0; i < 25; i++) {
              if (i == late) tester.view.padding = on ? shown : hidden;
              await tester.pump(const Duration(milliseconds: 16));
              final now = part(CardImage);
              if (landscape) {
                // Grows into the bars' room and back, gliding (user, 0.34.0).
                expect(now.center.dx, moreOrLessEquals(card.center.dx, epsilon: 0.01));
                final step = (now.height - last.height) * (on ? -1 : 1);
                expect(step, inInclusiveRange(-0.01, 20), reason: 'card, on: $on, late: $late, frame $i');
                last = now;
              } else {
                expect(now, card, reason: 'card, on: $on, late: $late, frame $i');
              }
              if (opacity() > 0) expect(bars(), before, reason: 'bars, on: $on, late: $late, frame $i');
            }
            await tester.pumpAndSettle();
            expect(controlsShown(tester), on);
            if (on || !landscape) {
              expect(part(CardImage), card);
            } else {
              expect(part(CardImage).height, moreOrLessEquals(screen.height - 16, epsilon: 0.5));
            }
          }
        }

        // Zooming hides the bars too, but doesn't resize the card.
        final size = tester.getSize(find.descendant(of: viewer, matching: find.byType(CardImage)));
        for (final on in [false, true]) {
          await tester.tapAt(card.center);
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(card.center);
          await tester.pumpAndSettle();
          expect(controlsShown(tester), on);
          expect(tester.getSize(find.descendant(of: viewer, matching: find.byType(CardImage))), size);
        }
      });
    }

    for (final toLandscape in [true, false]) {
      for (final hidden in [false, true]) {
        testWidgets('picture: turned, its bars are as the card page\'s it closes to and as when opened there, to landscape: $toLandscape, bars hidden: $hidden (user, 0.32.2, 0.33.0)', (tester) async {
          const sizes = {false: Size(1080, 2400), true: Size(2400, 1080)};
          const shown = {false: FakeViewPadding(top: 76, bottom: 126), true: FakeViewPadding(top: 50, right: 126)};
          addTearDown(tester.view.resetPadding);
          await pumpView(tester, GalleryView.grid);
          tester.view.physicalSize = sizes[!toLandscape]!;
          tester.view.padding = shown[!toLandscape]!;
          await tester.pumpAndSettle();
          await openPicture(tester, '1');
          final viewer = find.byType(PictureViewer);
          Rect part(Type t) => tester.getRect(find.descendant(of: viewer, matching: find.byType(t)).first);
          List<Rect> all() => [part(AppBar), part(CloseButton), part(PhotoBar), part(CardImage)];
          Future<void> tapPicture(FakeViewPadding then) async {
            await tester.tapAt(part(CardImage).center);
            await tester.pump(const Duration(milliseconds: 310));
            tester.view.padding = then;
            await tester.pumpAndSettle();
          }

          if (hidden) await tapPicture(FakeViewPadding.zero);
          // The new size can come before the new insets.
          tester.view.physicalSize = sizes[toLandscape]!;
          await tester.pump();
          if (!hidden) tester.view.padding = shown[toLandscape]!;
          await tester.pumpAndSettle();
          if (hidden) await tapPicture(shown[toLandscape]!);
          expect(controlsShown(tester), isTrue);
          final turned = all();

          await tester.tap(find.descendant(of: viewer, matching: find.byType(CloseButton)));
          await tester.pumpAndSettle();
          expect(behindSystemBars.value, isNull);
          final page = tester.getRect(find.descendant(of: find.byType(CardDetailScreen), matching: find.byType(AppBar)));
          expect(turned.first, page, reason: 'the title bar stays the same as it closes');
          await leavePage(tester); // the card page
          await tester.pumpAndSettle();
          await openPicture(tester, '1');
          expect(all(), turned);
        });
      }
    }

    group('move and copy', () {
      late int trades;
      setUp(() async => trades = await repo.createCollection('Trades'));
      Future<List<String>> names(int id) async => [for (final c in await repo.cards(id)) c.ref.name];
      Future<void> openTo(WidgetTester tester) async {
        await tester.tap(find.byKey(const ValueKey('to')));
        await tester.pumpAndSettle();
      }

      Future<void> pickTo(WidgetTester tester, String name) async {
        await openTo(tester);
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      for (final view in [GalleryView.grid, GalleryView.list, GalleryView.binder]) {
        testWidgets('${view.label}: touch and hold picks cards, then move with Undo', (tester) async {
          await pumpView(tester, view);
          await tester.longPress(tile('1'));
          await tester.pumpAndSettle();
          expect(find.text('1 selected'), findsOneWidget);
          await tester.tap(tile('2'));
          await tester.tap(tile('1'));
          await tester.tap(tile('3'));
          await tester.pumpAndSettle();
          expect(find.text('2 selected'), findsOneWidget);
          expect(find.byType(CardDetailScreen), findsNothing, reason: 'taps pick while selecting');

          await tester.tap(find.byKey(const ValueKey('select-move')));
          await tester.pumpAndSettle();
          expect(find.text('Move or copy 2 cards'), findsOneWidget);
          expect(find.text('How many'), findsNothing, reason: 'several cards move all copies');
          final move = find.widgetWithText(FilledButton, 'Move');
          expect(tester.widget<FilledButton>(move).onPressed, isNull, reason: 'no collection picked yet');
          await openTo(tester);
          expect(find.text('Binder'), findsNothing, reason: 'not to the collection they are in');
          await tester.tap(find.text('Trades').last);
          await tester.pumpAndSettle();
          await tester.tap(move);
          await tester.pumpAndSettle();

          expect(find.text('Binder'), findsOneWidget, reason: 'selection ended');
          expect(find.text('Moved 2 cards to Trades'), findsOneWidget);
          expect(await names(trades), ['Card 2', 'Card 3']);
          expect(tile('2'), findsNothing);

          await tester.tap(find.text('Undo'));
          await tester.pumpAndSettle();
          expect(await names(trades), isEmpty);
          expect(await names(collectionId), hasLength(10));
        });
      }

      for (final copy in [false, true]) {
        testWidgets('variants of one card, copy: $copy: how many of each, After, Undo', (tester) async {
          final card = testCard(id: 'sv9-9', localId: '99', name: 'Absol');
          await repo.addCard(collectionId, card, CardVariant.holo);
          await repo.addCard(collectionId, card, CardVariant.reverse, quantity: 4);
          await repo.addCard(trades, card, CardVariant.reverse, quantity: 2);
          await repo.updateGallerySettings(collectionId, sort: CardSort.name);
          await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(confirmAddMove: true)));
          final absol = find.bySemanticsLabel(RegExp('^Absol '));
          // Every variant of the card.
          await tester.longPress(absol);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('select-move')));
          await tester.pumpAndSettle();
          if (copy) {
            await tester.tap(find.text('Copy'));
            await tester.pumpAndSettle();
          }
          expect(find.text('Move or copy Absol'), findsOneWidget);
          expect(tester.widget<LabeledDropdown<int>>(find.byKey(const ValueKey('from'))).value, collectionId);
          expect(find.byKey(const ValueKey('less-holo')), findsNothing, reason: 'one copy: nothing to choose');
          await tester.tap(find.byKey(const ValueKey('less-reverse')));
          await tester.pumpAndSettle();
          expect(find.text('3 of 4'), findsOneWidget);
          await pickTo(tester, 'Trades');
          Finder after(String s) => find.descendant(of: find.byType(AfterTable), matching: find.text(s));
          expect(after(copy ? '1 → 1' : '1 → 0'), findsOneWidget);
          expect(after('0 → 1'), findsOneWidget);
          expect(after(copy ? '4 → 4' : '4 → 1'), findsOneWidget);
          expect(after('2 → 5'), findsOneWidget);
          final verb = copy ? 'Copy' : 'Move', done = copy ? 'Copied' : 'Moved';
          await tester.tap(find.widgetWithText(FilledButton, verb));
          await tester.pumpAndSettle();
          expect(find.text('$verb Absol (2 variants) ×4 from Binder to Trades?'), findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, verb));
          await tester.pumpAndSettle();
          expect(find.text('$done Absol (2 variants) ×4 to Trades'), findsOneWidget);

          Future<Map<String, int>> held(int id) async => {
            for (final c in await repo.cards(id))
              if (c.ref.name == 'Absol') c.variant.id: c.quantity,
          };
          expect(await held(collectionId), copy ? {'holo': 1, 'reverse': 4} : {'reverse': 1});
          expect(await held(trades), {'holo': 1, 'reverse': 5});
          await tester.tap(find.text('Undo'));
          await tester.pumpAndSettle();
          expect(await held(collectionId), {'holo': 1, 'reverse': 4});
          expect(await held(trades), {'reverse': 2});
        });
      }

      testWidgets('variants of one card: From another collection moves what it has of them (0.29.1)', (tester) async {
        final card = testCard(id: 'sv9-9', localId: '99', name: 'Absol');
        await repo.addCard(collectionId, card, CardVariant.holo);
        await repo.addCard(collectionId, card, CardVariant.reverse, quantity: 4);
        await repo.addCard(trades, card, CardVariant.reverse, quantity: 2);
        await repo.addCard(await repo.createCollection('Other'), testCard(id: 'x-1', localId: '1', name: 'Zz'), CardVariant.holo);
        await repo.updateGallerySettings(collectionId, sort: CardSort.name);
        await pumpView(tester, GalleryView.grid);
        final absol = find.bySemanticsLabel(RegExp('^Absol '));
        // Every variant of the card.
        await tester.longPress(absol);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('select-move')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('from')));
        await tester.pumpAndSettle();
        expect(find.text('Other'), findsNothing, reason: 'has neither variant');
        await tester.tap(find.text('Trades').last);
        await tester.pumpAndSettle();
        expect(find.text('×0'), findsOneWidget, reason: 'no Holo in Trades');
        expect(find.text('2 of 2'), findsOneWidget);
        await pickTo(tester, 'Binder');
        expect(find.descendant(of: find.byType(AfterTable), matching: find.text('Holo')), findsNothing);
        expect(find.descendant(of: find.byType(AfterTable), matching: find.text('4 → 6')), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        expect(find.text('Moved Absol ×2 to Binder'), findsOneWidget);
        expect(await names(trades), isEmpty);
        final held = [for (final c in await repo.cards(collectionId)) if (c.ref.name == 'Absol') c.quantity]..sort();
        expect(held, [1, 6]);
      });

      for (final view in [GalleryView.grid, GalleryView.binder]) {
        testWidgets('${view.label}: a card in several variants is one tile, ×n of all, picked whole', (tester) async {
          final card1 = testCard(id: 'sv1-1', localId: '1', name: 'Card 1');
          await repo.addCard(collectionId, card1, CardVariant.reverse, quantity: 12);
          await repo.addCard(collectionId, card1, CardVariant.holo, quantity: 4);
          await pumpView(tester, view);
          expect(tile('1'), findsOneWidget);
          expect(find.descendant(of: tile('1'), matching: find.text('×17')), findsOneWidget);
          if (view == GalleryView.binder) {
            expect(tile('9'), findsOneWidget, reason: 'its variants take no pockets');
            expect(find.text('1 of 2'), findsOneWidget);
          }
          await tester.longPress(tile('1'));
          await tester.pumpAndSettle();
          expect(find.text('1 selected'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('select-remove')));
          await tester.pumpAndSettle();
          expect(find.byType(VariantLines), findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await tester.pumpAndSettle();
          await tester.tap(tile('1'));
          await tester.pumpAndSettle();
          expect(find.text('Binder'), findsOneWidget, reason: 'a tap drops all of it');
          await openCard(tester, '1');
          expect(find.byType(CardDetailScreen), findsOneWidget);
        });
      }

      testWidgets('Remove for one picked card asks as its page does; Cancel keeps it picked', (tester) async {
        final one = (await repo.cards(collectionId)).firstWhere((c) => c.ref.localId == '1');
        await repo.setQuantity(one.id, 3);
        await repo.addCard(trades, testCard(id: 'sv1-1', localId: '1', name: 'Card 1'), CardVariant.holo, quantity: 2);
        await pumpView(tester, GalleryView.grid);
        await tester.longPress(tile('1'));
        await tester.pumpAndSettle();
        final remove = find.byKey(const ValueKey('select-remove'));
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(find.text('Remove Card 1'), findsOneWidget);
        expect(tester.widget<LabeledDropdown<CardVariant>>(find.byKey(const ValueKey('variant'))).value, CardVariant.normal);
        expect(tester.widget<LabeledDropdown<int>>(find.byKey(const ValueKey('from'))).value, one.id);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('One less'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Remove').last);
        await tester.pumpAndSettle();
        expect(find.text('Removed Card 1 ×2 from Binder'), findsOneWidget);
        expect(find.text('Binder'), findsOneWidget, reason: 'selection ended');
        Future<int> left() async => (await repo.cards(collectionId)).firstWhere((c) => c.id == one.id).quantity;
        expect(await left(), 1);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(await left(), 3);
      });

      testWidgets('Remove for variants of one card: how many of each, From, After, Undo', (tester) async {
        final card = testCard(id: 'sv9-9', localId: '99', name: 'Absol');
        await repo.addCard(collectionId, card, CardVariant.holo);
        await repo.addCard(collectionId, card, CardVariant.reverse, quantity: 4);
        await repo.addCard(trades, card, CardVariant.reverse, quantity: 2);
        await repo.updateGallerySettings(collectionId, sort: CardSort.name);
        await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(confirmRemove: true)));
        final absol = find.bySemanticsLabel(RegExp('^Absol '));
        Future<void> choose() async {
          // Every variant of the card.
          await tester.longPress(absol);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('select-remove')));
          await tester.pumpAndSettle();
        }

        Future<Map<String, int>> held(int id) async => {
          for (final c in await repo.cards(id))
            if (c.ref.name == 'Absol') c.variant.id: c.quantity,
        };
        Finder after(String s) => find.descendant(of: find.byType(AfterTable), matching: find.text(s));

        await choose();
        expect(find.text('Remove Absol'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('less-reverse')));
        await tester.pumpAndSettle();
        expect(after('1 → 0'), findsOneWidget);
        expect(after('4 → 1'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Remove').last);
        await tester.pumpAndSettle();
        expect(find.text('Remove Absol (2 variants) ×4 from Binder?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Remove'));
        await tester.pumpAndSettle();
        expect(find.text('Removed Absol (2 variants) ×4 from Binder'), findsOneWidget);
        expect(await held(collectionId), {'reverse': 1});
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(await held(collectionId), {'holo': 1, 'reverse': 4});

        // From another collection: what it has of them.
        await choose();
        await tester.tap(find.byKey(const ValueKey('from')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Trades').last);
        await tester.pumpAndSettle();
        expect(find.text('×0'), findsOneWidget, reason: 'no Holo in Trades');
        expect(after('2 → 0'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Remove').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Remove'));
        await tester.pumpAndSettle();
        expect(await held(trades), isEmpty);
        expect(await held(collectionId), {'holo': 1, 'reverse': 4});
      });

      testWidgets('Single card: touch and hold, then a tap picks; the same tint and tick (0.16.0)', (tester) async {
        await pumpView(tester, GalleryView.single);
        await tester.longPress(find.byType(CardTile).first);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(find.byType(PickedOverlay), findsOneWidget, reason: 'the grid\'s highlight');
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
        await tester.pumpAndSettle();
        expect(find.text('Card 2'), findsOneWidget);
        await tester.tap(find.text('Card 2'));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);
        await tester.tap(find.byType(CardTile).first);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget, reason: 'a tap drops it again');
        expect(find.byType(CardDetailScreen), findsNothing);
        await tester.tap(find.byKey(const ValueKey('select-move')));
        await tester.pumpAndSettle();
        await pickTo(tester, 'Trades');
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        expect(await names(trades), ['Card 1']);
      });

      testWidgets('Cover flow: touch and hold the centre card, tap picks, side cards still step (0.16.0)', (tester) async {
        await pumpView(tester, GalleryView.coverFlow);
        final box = tester.getRect(find.byType(CoverFlowGallery));
        final centre = Offset(box.center.dx, box.top + box.height * 0.3);
        await tester.longPressAt(centre);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(find.byType(PickedOverlay), findsWidgets, reason: 'on every visible card');
        await tester.tapAt(Offset(box.right - 20, box.top + box.height * 0.3));
        await tester.pumpAndSettle();
        expect(find.text('Card 1'), findsNothing, reason: 'a side card still steps');
        expect(find.text('1 selected'), findsOneWidget);
        await tester.tapAt(centre);
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);
        expect(find.byType(CardDetailScreen), findsNothing);
      });

      for (final view in [GalleryView.single, GalleryView.coverFlow]) {
        testWidgets('${view.label}: touch and hold picks every variant of the card', (tester) async {
          await repo.addCard(collectionId, testCard(id: 'sv1-1', localId: '1', name: 'Card 1'), CardVariant.reverse, quantity: 2);
          await pumpView(tester, view);
          Offset centre() => tester.getCenter(find.byType(view == GalleryView.single ? CardTile : CoverFlowGallery).first);
          await tester.longPressAt(centre());
          await tester.pumpAndSettle();
          expect(find.text('1 selected'), findsOneWidget, reason: 'cards, not variants');
          // The variants line picks and drops too while selecting.
          await tester.tapAt(tester.getCenter(find.text('2 variants · ×3')));
          await tester.pumpAndSettle();
          expect(find.text('Binder'), findsOneWidget, reason: 'all of it dropped');
          expect(find.byKey(const ValueKey('variants-popup')), findsNothing);
          await tester.longPressAt(centre());
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('select-move')));
          await tester.pumpAndSettle();
          expect(find.text('Move or copy Card 1'), findsOneWidget);
          await pickTo(tester, 'Trades');
          await tester.tap(find.widgetWithText(FilledButton, 'Move'));
          await tester.pumpAndSettle();
          expect(await names(trades), ['Card 1', 'Card 1']);
          expect(await names(collectionId), hasLength(9));
        });
      }

      testWidgets('Back and ✕ end selecting; Select all toggles; bulk remove has one Undo', (tester) async {
        await pumpView(tester, GalleryView.grid);
        await tester.longPress(tile('1'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Done selecting'));
        await tester.pumpAndSettle();
        expect(find.text('Binder'), findsOneWidget);

        await tester.longPress(tile('1'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Binder'), findsOneWidget, reason: 'Back ends selecting, stays on the screen');

        await tester.longPress(tile('1'));
        await tester.pumpAndSettle();
        // On the floating bar since 0.25.0, one button that turns.
        await tester.tap(find.byKey(const ValueKey('select-all')));
        await tester.pumpAndSettle();
        expect(find.text('10 selected'), findsOneWidget);
        expect(find.text('Select all'), findsNothing);
        expect(find.text('Deselect all'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('select-all')));
        await tester.pumpAndSettle();
        expect(find.text('Binder'), findsOneWidget, reason: 'nothing picked ends selecting');

        await tester.longPress(tile('1'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('select-all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('select-remove')));
        await tester.pumpAndSettle();
        expect(find.text('Removed 10 cards'), findsOneWidget);
        expect(await repo.cards(collectionId), isEmpty);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(await repo.cards(collectionId), hasLength(10));
      });

      Future<void> addCards(int n) async {
        for (var i = 11; i <= n; i++) {
          await repo.addCard(collectionId, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
        }
      }

      for (final view in [GalleryView.grid, GalleryView.list]) {
        testWidgets('${view.label}: selecting keeps the scroll position (user, 0.13.1)', (tester) async {
          await addCards(60);
          await pumpView(tester, view);
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
          await tester.pumpAndSettle();
          // A card well past the first screen in either view (a row lower
          // since 0.25.0: the value bar left the page).
          final card = tile(view == GalleryView.grid ? '34' : '14');
          expect(card, findsOneWidget);
          expect(tester.getTopLeft(card).dy, greaterThan(200));
          final at = tester.getTopLeft(card);
          await tester.longPress(card);
          await tester.pumpAndSettle();
          expect(find.text('1 selected'), findsOneWidget);
          expect(tester.getTopLeft(card), at);
          await tester.tap(card);
          await tester.pumpAndSettle();
          expect(find.text('Binder'), findsOneWidget);
          expect(tester.getTopLeft(card), at);
        });
      }

      testWidgets('Binder: selecting stays on the page (user, 0.13.1)', (tester) async {
        await addCards(30);
        await pumpView(tester, GalleryView.binder);
        tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(1);
        await tester.pumpAndSettle();
        expect(find.textContaining('2 of'), findsOneWidget);
        await tester.longPress(tile('12'));
        await tester.pumpAndSettle();
        expect(find.textContaining('2 of'), findsOneWidget);
        await tester.tap(tile('12'));
        await tester.pumpAndSettle();
        expect(find.textContaining('2 of'), findsOneWidget);
      });

      testWidgets('List: a row keeps its height while selecting (user, 0.13.1)', (tester) async {
        await pumpView(tester, GalleryView.list);
        Rect row() => tester.getRect(find.ancestor(of: find.text('Card 3'), matching: find.byType(ListCardRow)));
        final before = row();
        await tester.longPress(find.text('Card 3'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(row(), before);
      });

      testWidgets('card page: copy some copies of one card', (tester) async {
        final one = (await repo.cards(collectionId)).firstWhere((c) => c.ref.localId == '1');
        await repo.setQuantity(one.id, 3);
        await pumpView(tester, GalleryView.grid);
        await openCard(tester, '1');
        await tester.tap(find.byKey(const ValueKey('bar-move')));
        await tester.pumpAndSettle();
        expect(find.text('3 of 3'), findsOneWidget, reason: 'all copies by default');
        expect(find.byTooltip('One more'), findsWidgets);
        await tester.tap(find.text('Copy'));
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byTooltip('One less')));
        await pickTo(tester, 'Trades');
        expect(find.text('2 of 3'), findsOneWidget);
        // A copy leaves Binder as it is; Trades gets 2.
        expect(tester.widget<Text>(find.byKey(const ValueKey('after-Binder'))).data, '3');
        expect(tester.widget<Text>(find.byKey(const ValueKey('after-Trades'))).data, '2');
        await tester.tap(find.widgetWithText(FilledButton, 'Copy'));
        await tester.pumpAndSettle();
        expect(find.text('Copied Card 1 ×2 to Trades'), findsOneWidget);
        expect((await repo.cards(trades)).single.quantity, 2);
        expect((await repo.cards(collectionId)).firstWhere((c) => c.id == one.id).quantity, 3);
        expect(find.byType(CardDetailScreen), findsOneWidget, reason: 'a copy leaves the card here');
      });

      testWidgets('card page: moving the card away closes the page', (tester) async {
        await pumpView(tester, GalleryView.grid);
        await openCard(tester, '1');
        await tester.tap(find.byKey(const ValueKey('bar-move')));
        await tester.pumpAndSettle();
        expect(find.text('How many'), findsNothing, reason: 'one copy only');
        await pickTo(tester, 'Trades');
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        expect(find.text('Moved Card 1 to Trades'), findsOneWidget);
        expect(find.byType(CardDetailScreen), findsNothing);
        expect(await names(trades), ['Card 1']);
      });

      testWidgets('no other collection: To asks for a new one\'s name, not From\'s', (tester) async {
        await repo.deleteCollection(trades);
        await pumpView(tester, GalleryView.list);
        await tester.longPress(tile('4'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('select-move')));
        await tester.pumpAndSettle();
        final name = find.byKey(const ValueKey('new-collection-name'));
        bool canMove() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Move')).onPressed != null;
        expect(canMove(), isFalse);
        final label = find.text('To: new collection');
        await tester.tap(name);
        await tester.pumpAndSettle();
        final left = tester.getRect(label).left;
        await tester.enterText(name, 'binder');
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getRect(label).left, left, reason: 'no shake as it turns red (0.41.1), frame $i');
        }
        await tester.pumpAndSettle();
        expect(find.text('You already have a collection named “Binder”'), findsOneWidget);
        expect(canMove(), isFalse);
        await tester.enterText(name, 'Binder 2');
        await tester.pumpAndSettle();
        expect(find.textContaining('You already have'), findsNothing);
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        expect(find.text('Moved Card 4 to Binder 2'), findsOneWidget);
        final made = (await repo.collections()).singleWhere((c) => c.name == 'Binder 2');
        expect(await names(made.id), ['Card 4']);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(await names(made.id), isEmpty, reason: 'Undo takes the card back; the collection stays');
        expect(await names(collectionId), contains('Card 4'));
      });

      testWidgets('New collection… in To: typed in the same dialog, made only when done', (tester) async {
        await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(confirmAddMove: true)));
        await openCard(tester, '3');
        Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
        final add = inDialog(find.widgetWithText(FilledButton, 'Add'));
        final name = find.byKey(const ValueKey('new-collection-name'));
        Future<void> typeName(String text) async {
          await tester.tap(find.byKey(const ValueKey('bar-add')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('add-to')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('New collection…').last);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget, reason: 'no dialog over a dialog');
          expect(tester.testTextInput.isVisible, isTrue, reason: 'ready to type');
          expect(tester.widget<FilledButton>(add).onPressed, isNull, reason: 'no name yet');
          await tester.enterText(name, text);
          await tester.pumpAndSettle();
        }

        Future<List<String>> collections() async => [for (final c in await repo.collections()) c.name];
        final before = await collections();
        await typeName('Eevee friends');
        expect(tester.widget<Text>(find.byKey(const ValueKey('after-Eevee friends'))).data, '1');
        // ✕: the list again, with what was picked before.
        await tester.tap(find.byTooltip('Pick from the list'));
        await tester.pumpAndSettle();
        expect(name, findsNothing);
        expect(tester.widget<Text>(find.byKey(const ValueKey('after-Binder'))).data, '2');
        await tester.tap(inDialog(find.text('Cancel')));
        await tester.pumpAndSettle();
        // Cancelled, in the dialog or at the question after it: nothing made.
        await typeName('Eevee friends');
        await tester.tap(inDialog(find.text('Cancel')));
        await tester.pumpAndSettle();
        await typeName('Eevee friends');
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.text('Add Card 3 (Normal) ×1 to the new collection Eevee friends?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(await collections(), before);
        await typeName('Eevee friends');
        await tester.tap(add);
        await tester.pumpAndSettle();
        await tester.tap(inDialog(find.text('Add')));
        await tester.pumpAndSettle();
        expect(find.text('Added Card 3 ×1 to Eevee friends'), findsOneWidget);
        final made = (await repo.collections()).singleWhere((c) => c.name == 'Eevee friends');
        expect(await names(made.id), ['Card 3']);
      });

      testWidgets('card page: From picks another collection of the card; To says what each has', (tester) async {
        final card1 = testCard(id: 'sv1-1', localId: '1', name: 'Card 1');
        await repo.addCard(trades, card1, CardVariant.normal, quantity: 2);
        final third = await repo.createCollection('Spares');
        // TCGdex knows Normal and Reverse holo: the second is not owned.
        await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(), FakeCatalog([card1])));
        await openCard(tester, '1');
        // "Own 3×" beside the picture; its popup groups by variant (H1).
        Finder popup(String key) => find.byKey(ValueKey(key));
        List<String> texts(Finder f) => [
          for (final t in tester.widgetList<Text>(find.descendant(of: f, matching: find.byType(Text)))) t.data!,
        ];
        await tester.tap(find.byKey(const ValueKey('own-total')));
        await tester.pumpAndSettle();
        expect(texts(popup('own-popup')), ['Normal', '×3', 'Binder', '×1', 'Trades', '×2']);
        await tester.tap(find.byKey(const ValueKey('own-total')));
        await tester.pumpAndSettle();
        expect(popup('own-popup'), findsNothing, reason: 'a second tap closes it');
        // Each variant row: "Own n×" with only its collections (Cv), or "Not owned".
        expect(find.descendant(of: find.byKey(const ValueKey('own-normal')), matching: find.text('Own ×3')), findsOneWidget);
        expect(find.byKey(const ValueKey('own-reverse')), findsNothing);
        expect(find.descendant(of: find.byKey(const ValueKey('variant-reverse')), matching: find.text('Not owned')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const ValueKey('own-normal')));
        await tester.tap(find.byKey(const ValueKey('own-normal')));
        await tester.pumpAndSettle();
        expect(texts(popup('own-popup-normal')), ['Binder', '×1', 'Trades', '×2'], reason: 'no variant heading');
        await tester.tapAt(const Offset(5, 300));
        await tester.pumpAndSettle();
        expect(popup('own-popup-normal'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('bar-move')));
        await tester.pumpAndSettle();
        expect(find.text('Move or copy Card 1'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('from')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Trades').last);
        await tester.pumpAndSettle();
        expect(find.text('2 of 2'), findsOneWidget, reason: 'all copies of the new row');
        await openTo(tester);
        expect(find.text('×1'), findsWidgets, reason: 'Binder has one');
        expect(find.text('×0'), findsWidgets, reason: 'Spares');
        await tester.tap(find.text('Spares').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        expect(find.text('Moved Card 1 ×2 to Spares'), findsOneWidget);
        expect(await repo.cards(trades), isEmpty);
        expect((await repo.cards(third)).single.quantity, 2);
        expect(find.byType(CardDetailScreen), findsOneWidget, reason: 'its own row stayed');
      });

      testWidgets('Move or copy: Variant first, From only that variant\'s collections, To its counts (0.18.8)', (tester) async {
        final card1 = testCard(id: 'sv1-1', localId: '1', name: 'Card 1');
        await repo.addCard(trades, card1, CardVariant.reverse, quantity: 2);
        await pumpView(tester, GalleryView.grid);
        await openCard(tester, '1');
        await tester.tap(find.byKey(const ValueKey('bar-move')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('variant')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('variant')));
        await tester.pumpAndSettle();
        expect(find.text('×2'), findsNothing, reason: 'names only, no counts');
        await tester.tap(find.text('Reverse holo').last);
        await tester.pumpAndSettle();
        expect(find.text('2 of 2'), findsOneWidget, reason: 'the Trades row, all its copies');
        await tester.tap(find.byKey(const ValueKey('from')));
        await tester.pumpAndSettle();
        expect(find.text('Binder'), findsNothing, reason: 'Binder has no Reverse holo');
        await tester.tap(find.text('Trades').last);
        await tester.pumpAndSettle();
        await pickTo(tester, 'Binder');
        expect(find.text('After (Reverse holo)'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        final binder = await repo.cards(collectionId);
        expect(binder.where((c) => c.ref.localId == '1' && c.variant == CardVariant.reverse).single.quantity, 2);
      });

      testWidgets('from a collection, Move and Remove start on the page\'s variant, here first, else where it is (0.18.9, 0.27.5)', (tester) async {
        final card1 = testCard(
          id: 'sv1-1',
          localId: '1',
          name: 'Card 1',
          variants: const [CardVariant.normal, CardVariant.reverse],
        );
        await repo.addCard(trades, card1, CardVariant.reverse, quantity: 2);
        await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(), FakeCatalog([card1])));
        await openCard(tester, '1');
        Future<String> startsOn(String item) async {
          await tester.tap(find.byKey(ValueKey(item)));
          await tester.pumpAndSettle();
          final from = find.descendant(of: find.byKey(const ValueKey('from')), matching: find.byType(Text)).first;
          final variant = find.descendant(of: find.byKey(const ValueKey('variant')), matching: find.byType(Text)).first;
          final shown = '${tester.widget<Text>(variant).data} · ${tester.widget<Text>(from).data}';
          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await tester.pumpAndSettle();
          return shown;
        }

        await tester.ensureVisible(find.byKey(const ValueKey('variant-reverse')));
        await tester.tap(find.byKey(const ValueKey('variant-reverse')));
        await tester.pumpAndSettle();
        expect(await startsOn('bar-move'), 'Reverse holo · Trades', reason: 'Binder has no Reverse holo: where it is (user, 0.27.5)');
        expect(await startsOn('bar-remove'), 'Reverse holo · Trades');

        await repo.addCard(collectionId, card1, CardVariant.reverse);
        ProviderScope.containerOf(tester.element(find.byType(CardDetailScreen))).invalidate(allOwnedCardsProvider);
        await tester.pumpAndSettle();
        expect(await startsOn('bar-move'), 'Reverse holo · Binder', reason: 'the selected variant, here');
        expect(await startsOn('bar-remove'), 'Reverse holo · Binder');
      });

      testWidgets('Confirm before adding or moving asks once more; no Undo when off (0.38.0)', (tester) async {
        await pumpView(
          tester,
          GalleryView.grid,
          custom: buildApp(const AppSettings(confirmAddMove: true, offerUndo: false)),
        );
        await openCard(tester, '1');
        await tester.tap(find.byKey(const ValueKey('bar-move')));
        await tester.pumpAndSettle();
        await pickTo(tester, 'Trades');
        await tester.tap(find.widgetWithText(FilledButton, 'Move'));
        await tester.pumpAndSettle();
        expect(find.text('Move Card 1 (Normal) ×1 from Binder to Trades?'), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Move'));
        await tester.pumpAndSettle();
        expect(find.text('Moved Card 1 to Trades'), findsOneWidget);
        expect(find.text('Undo'), findsNothing, reason: 'Undo is off');
        expect(await names(trades), ['Card 1']);
      });

      testWidgets('card page: Remove… asks From and how many, with Undo', (tester) async {
        final one = (await repo.cards(collectionId)).firstWhere((c) => c.ref.localId == '1');
        await repo.setQuantity(one.id, 3);
        await pumpView(tester, GalleryView.grid);
        await openCard(tester, '1');
        expect(inPage(find.byKey(const ValueKey('own-total'))), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('bar-remove')));
        await tester.pumpAndSettle();
        expect(find.text('Remove Card 1'), findsOneWidget);
        expect(find.text('3 of 3'), findsOneWidget);
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byTooltip('One less')));
          await tester.pumpAndSettle();
        }
        expect(tester.widget<Text>(find.byKey(const ValueKey('after-Binder'))).data, '2');
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Remove')));
        await tester.pumpAndSettle();
        expect(find.text('Removed Card 1 from Binder'), findsOneWidget);
        expect(qty(await repo.cards(collectionId), '1'), 2);
        expect(find.byType(CardDetailScreen), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(qty(await repo.cards(collectionId), '1'), 3);
      });
    });

    testWidgets('card page: ⋮ Add… offers Undo; Confirm before adding or moving asks once more (0.18.8)', (tester) async {
      await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(confirmAddMove: true)));
      await openCard(tester, '3');
      await addOnCardPage(tester, count: 2, to: 'Binder');
      expect(find.text('Add Card 3 (Normal) ×2 to Binder?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), 1, reason: 'cancelled');
      await addOnCardPage(tester, count: 2, to: 'Binder');
      await tester.tap(find.widgetWithText(TextButton, 'Add'));
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), 3);
      expect(find.text('Added Card 3 ×2 to Binder'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(qty(await repo.cards(collectionId), '3'), 1, reason: 'Undo takes the 2 back');
    });

    testWidgets('card page sections fold, and stay folded on the next card (0.18.8)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      expect(inPage(find.text('Normal')), findsWidgets, reason: 'Variants open by default');
      await tester.tap(find.byKey(const ValueKey('section-variants')));
      await tester.pumpAndSettle();
      expect(find.byType(VariantList), findsNothing);
      expect(find.byKey(const ValueKey('section-price')), findsOneWidget);
      await leavePage(tester);
      await tester.pumpAndSettle();
      await openCard(tester, '4');
      expect(find.byType(VariantList), findsNothing, reason: 'remembered');
      final saved = await SettingsRepository(db).load();
      expect(saved.collapsedSections, {'variants'}, reason: 'kept across launches');
      await tester.tap(find.byKey(const ValueKey('section-variants')));
      await tester.pumpAndSettle();
      expect(find.byType(VariantList), findsOneWidget);
    });

    Future<void> editSections(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('edit-sections')),
        300,
        scrollable: find.descendant(of: find.byType(CardDetailScreen), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edit-sections')));
      await tester.pumpAndSettle();
    }

    testWidgets('card page: a note for every collection, the set', (tester) async {
      final other = await repo.createCollection('Trade box');
      var day = DateTime(2026, 11, 3);
      final clocked = CollectionRepository(db, clock: () => day);
      final card = testCard(id: 'sv1-3', localId: '3', name: 'Card 3');
      await clocked.addCard(other, card, CardVariant.reverse);
      day = DateTime(2026, 11, 9);
      await clocked.addCard(other, card, CardVariant.reverse);
      final catalog = FakeCatalog([card])..sets['sv1'] = SetInfo(series: 'Scarlet & Violet', released: DateTime(2023, 3, 31), totalCount: 258);
      await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(), catalog));
      await openCard(tester, '3');

      final add = find.byKey(const ValueKey('add-note'));
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('note-field')), 'From Leo');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(inPage(find.text('From Leo')), findsOneWidget);
      expect(await repo.note('en:sv1-3'), 'From Leo');
      await tester.tap(find.byKey(const ValueKey('edit-note')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('note-field')), 'x');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(inPage(find.text('From Leo')), findsOneWidget);

      // Removed by its bin or by emptying it: Undo brings it back (user, 0.47.1).
      for (final bin in [true, false]) {
        await tester.tap(find.byKey(ValueKey(bin ? 'remove-note' : 'edit-note')));
        await tester.pumpAndSettle();
        if (!bin) {
          await tester.enterText(find.byKey(const ValueKey('note-field')), '');
          await tester.pumpAndSettle();
          expect(find.text('Add a note about this card'), findsOneWidget);
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
        }
        expect(await repo.note('en:sv1-3'), isNull);
        expect(find.byKey(const ValueKey('add-note')), findsOneWidget);
        expect(find.text('Removed note on Card 3'), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(inPage(find.text('From Leo')), findsOneWidget);
      }

      await tester.scrollUntilVisible(find.text('31 Mar 2023'), 200, scrollable: find.descendant(of: find.byType(CardDetailScreen), matching: find.byType(Scrollable)).first);
      expect(find.text('Scarlet & Violet'), findsOneWidget);
      expect(find.text('189 (258 with secret rares)'), findsOneWidget);
      await leavePage(tester);
      await tester.pumpAndSettle();
      await openCard(tester, '3');
      expect(catalog.setRequests, ['sv1'], reason: 'asked once, then from the phone');
    });

    testWidgets('removing a card takes its note along, Undo brings both back (user, 0.47.2)', (tester) async {
      await repo.saveNote('en:sv1-3', 'From Leo');
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      await removeOnCardPage(tester);
      expect(await repo.note('en:sv1-3'), isNull);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await repo.note('en:sv1-3'), 'From Leo');
      await openCard(tester, '3');
      expect(inPage(find.text('From Leo')), findsOneWidget);
    });

    testWidgets('a note is removed only once confirmed when Settings ask (user, 0.47.1)', (tester) async {
      await repo.saveNote('en:sv1-3', 'From Leo');
      await pumpView(tester, GalleryView.grid, custom: buildApp(const AppSettings(confirmRemove: true, offerUndo: false)));
      await openCard(tester, '3');
      final bin = find.byKey(const ValueKey('remove-note'));
      await tester.ensureVisible(bin);
      await tester.pumpAndSettle();
      for (final answer in ['Cancel', 'Remove']) {
        await tester.tap(bin);
        await tester.pumpAndSettle();
        expect(find.text('Remove your note on Card 3?'), findsOneWidget);
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(answer)));
        await tester.pumpAndSettle();
        expect(await repo.note('en:sv1-3'), answer == 'Cancel' ? 'From Leo' : isNull);
      }
      expect(find.text('Undo'), findsNothing);
    });

    // The dates are still recorded; only shown nowhere for now.
    testWidgets('no date added in any view, its options or on the card page (user, 0.47.5)', (tester) async {
      final now = DateTime.now();
      final date = find.textContaining(DateFormat('d MMM', 'en_US').format(now));
      for (final v in GalleryView.values) {
        // As 0.47.4 saved it with the date picked.
        await db.update('collections', {
          'sort_mode': 'dateAdded',
          'display': jsonEncode({'shown': {v.name: ['name', 'price', 'added']}}),
        });
        await pumpView(tester, v, custom: buildApp());
        expect(tester.takeException(), isNull);
        expect(date, findsNothing, reason: '$v');
        await tester.tap(find.byTooltip('Display options'));
        await tester.pumpAndSettle();
        expect(find.text('First added'), findsNothing);
        expect(find.text('Newest first'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
      await pumpView(tester, GalleryView.grid, custom: buildApp());
      await openCard(tester, '3');
      expect(date, findsNothing);
      expect(find.textContaining('dded 2'), findsNothing);
    });

    testWidgets('a note fades and glides in once its dialog is gone, and out again (user, 0.47.4)', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      final section = find.byType(NoteSection), add = find.byKey(const ValueKey('add-note'));
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      final empty = tester.getSize(section).height;
      const note = 'From Leo\nfor two\nof mine\nin May';
      final shown = find.descendant(of: section, matching: find.text(note));

      Future<void> glides() async {
        final sizes = <double>[], fades = <double>[];
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          sizes.add(tester.getSize(section).height);
          if (shown.evaluate().isEmpty) continue;
          expect(find.byType(AlertDialog), findsNothing, reason: 'not under the dialog');
          fades.add(tester
              .widget<FadeTransition>(find.ancestor(of: shown, matching: find.byType(FadeTransition)).first)
              .opacity
              .value);
        }
        expect(fades.where((o) => o > 0.02 && o < 0.98).length, greaterThan(3), reason: '$fades');
        expect(sizes.toSet().length, greaterThan(5), reason: '$sizes');
      }

      await tester.enterText(find.byKey(const ValueKey('note-field')), note);
      await tester.tap(find.text('Save'));
      await glides();
      expect(tester.getSize(section).height, greaterThan(empty));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('remove-note')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('remove-note')));
      await glides();
      expect(tester.getSize(section).height, empty);
    });

    testWidgets('Edit sections: dragged by their handles, the order is kept', (tester) async {
      await SettingsRepository(db).save(const AppSettings(collapsedSections: {'price', 'variants', 'about', 'text'}));
      await pumpView(tester, GalleryView.grid, custom: buildApp(await SettingsRepository(db).load()));
      await openCard(tester, '3');
      expect(find.byIcon(Icons.drag_indicator), findsNothing, reason: 'no handles on the page');
      expect(tester.getSize(find.byKey(const ValueKey('section-price'))).height, 48);
      double y(String s) => tester.getCenter(find.byKey(ValueKey('section-$s'))).dy;
      expect(y('price') < y('variants') && y('variants') < y('about'), isTrue);
      await editSections(tester);
      double row(String s) => tester.getCenter(find.byKey(ValueKey('drag-$s'))).dy;
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('drag-about'))));
      final dy = row('price') - row('about') - 20;
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(0, dy / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(y('about') < y('price'), isTrue, reason: 'the page follows at once');
      expect((await SettingsRepository(db).load()).sectionOrder, ['about', 'price', 'variants', 'notes', 'text']);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await leavePage(tester);
      await tester.pumpAndSettle();
      await openCard(tester, '4');
      expect(y('about') < y('price'), isTrue, reason: 'the same order on every card');
    });

    testWidgets('Edit sections: hidden on every card, kept, and back again', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await openCard(tester, '3');
      await editSections(tester);
      final price = find.byKey(const ValueKey('section-price')), variants = find.byKey(const ValueKey('section-variants'));
      await tester.tap(find.byKey(const ValueKey('show-price')));
      // The section glides shut: gone only at the end.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(price.evaluate(), isNotEmpty);
      await tester.pumpAndSettle();
      expect(price, findsNothing);
      // The row works as its switch does.
      await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Variants')));
      await tester.pumpAndSettle();
      expect(variants, findsNothing);
      expect((await SettingsRepository(db).load()).hiddenSections, {'price', 'variants'});
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('Edit sections (2 hidden)'), findsOneWidget);
      await leavePage(tester);
      await tester.pumpAndSettle();
      await openCard(tester, '4');
      expect(price, findsNothing, reason: 'every card');
      await editSections(tester);
      await tester.tap(find.byKey(const ValueKey('show-price')));
      await tester.tap(find.byKey(const ValueKey('show-variants')));
      await tester.pumpAndSettle();
      expect((await SettingsRepository(db).load()).hiddenSections, isEmpty);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.text('Edit sections', skipOffstage: false), findsOneWidget);
    });

    testWidgets('binder: pages and size from the menu', (tester) async {
      await pumpView(tester, GalleryView.binder);
      expect(find.text('1 of 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Display options'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '12 (3×4)'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 1'), findsOneWidget);
      expect((await repo.collections()).single.binderLayout, BinderLayout.twelve);
    });

    testWidgets('binder: 9 ↔ 12 pockets glides; the fourth row comes out from under the page and goes back (0.25.1)', (tester) async {
      await pumpView(tester, GalleryView.binder);
      final ref = ProviderScope.containerOf(tester.element(find.byType(BinderGallery)));
      Future<void> switchTo(BinderLayout layout) async {
        await repo.updateGallerySettings(collectionId, binderLayout: layout);
        // Reloads the collection as the menu does.
        ref.invalidate(collectionsProvider);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        await tester.pump();
      }

      double opacity(Finder f) =>
          tester.widget<Opacity>(find.ancestor(of: f, matching: find.byType(Opacity)).first).opacity;
      final nine = tester.getRect(tile('1'));
      expect(tile('10'), findsNothing);

      await switchTo(BinderLayout.twelve);
      await tester.pump(const Duration(milliseconds: 150));
      final mid = tester.getRect(tile('1'));
      expect(tile('10'), findsOneWidget);
      expect(opacity(tile('10')), inExclusiveRange(0, 1), reason: 'fading in');
      expect(tester.getRect(tile('10')).top, greaterThan(tester.getRect(tile('7')).bottom), reason: 'below the third row');
      await tester.pumpAndSettle();
      final twelve = tester.getRect(tile('1'));
      // The page is centred and grows by a row: the first pocket moves up
      // (and shrinks when the height limits it, not on this screen).
      expect(twelve.top, lessThan(nine.top));
      expect(mid.top, inExclusiveRange(twelve.top, nine.top), reason: 'on its way, not snapped');
      expect(opacity(tile('10')), 1);
      final ten = tester.getRect(tile('10'));

      await switchTo(BinderLayout.nine);
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(tile('10')), inExclusiveRange(0, 1), reason: 'fading out');
      expect(tester.getRect(tile('10')).top, greaterThan(ten.top), reason: 'moving down with the page edge, not left behind');
      await tester.pumpAndSettle();
      expect(tile('10'), findsNothing);
      expect(tester.getRect(tile('1')), nine);
    });

    testWidgets('binder: on page 2 the switch glides too, landing on the page with the same first card (0.25.2)', (tester) async {
      await pumpView(tester, GalleryView.binder);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('2 of 2'), findsOneWidget);
      final before = tester.getRect(tile('10'));
      await repo.updateGallerySettings(collectionId, binderLayout: BinderLayout.twelve);
      ProviderScope.containerOf(tester.element(find.byType(BinderGallery))).invalidate(collectionsProvider);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final mid = tester.getRect(tile('10'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 1'), findsOneWidget, reason: 'card 10 is on page 1 of 12');
      final after = tester.getRect(tile('10'));
      expect(after.top, greaterThan(before.top), reason: 'from the first pocket to the fourth row');
      expect(mid.top, inExclusiveRange(before.top, after.top), reason: 'on its way, not snapped');
    });

    group('binder in landscape: 9 ↔ 12 keeps the row in view (user, 0.31.1)', () {
      /// Opens page [page] scrolled to [offset] (null: its end), switches, and
      /// returns [card]'s top before, on each frame of the glide, and after.
      Future<List<double>> run(WidgetTester tester, BinderLayout from, int page, double? offset, String card) async {
        for (var i = 11; i <= 40; i++) {
          await repo.addCard(collectionId, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
        }
        await repo.updateGallerySettings(collectionId, binderLayout: from);
        await pumpView(tester, GalleryView.binder);
        // Room for the 64 dp title bar: rows end where a page does.
        tester.view.physicalSize = const Size(2400, 1133);
        await tester.pumpAndSettle();
        tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(page);
        await tester.pumpAndSettle();
        final scroll = tester
            .widget<SingleChildScrollView>(find.descendant(of: find.byType(PageView), matching: find.byType(SingleChildScrollView)))
            .controller!;
        scroll.jumpTo(offset ?? scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        double y() => tester.getTopLeft(tile(card)).dy;
        final seen = [y()];
        await repo.updateGallerySettings(
          collectionId,
          binderLayout: from == BinderLayout.nine ? BinderLayout.twelve : BinderLayout.nine,
        );
        ProviderScope.containerOf(tester.element(find.byType(BinderGallery))).invalidate(collectionsProvider);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        await tester.pump();
        for (var i = 0; i < 30; i++) {
          seen.add(y());
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        return seen..add(y());
      }

      void stays(List<double> seen) {
        for (final y in seen) {
          expect(y, moreOrLessEquals(seen.first, epsilon: 0.5), reason: '$seen');
        }
      }

      void glides(List<double> seen) {
        expect(seen[1], moreOrLessEquals(seen.first, epsilon: 1), reason: 'starts where it was: $seen');
        expect((seen.last - seen.first).abs(), greaterThan(5), reason: '$seen');
        final (low, high) = seen.first < seen.last ? (seen.first, seen.last) : (seen.last, seen.first);
        expect(seen.where((y) => y > low + 1 && y < high - 1).length, greaterThan(3), reason: 'not snapped: $seen');
      }

      testWidgets('9 → 12 on the first page: nothing moves', (tester) async {
        stays(await run(tester, BinderLayout.nine, 0, 200, '4'));
      });

      testWidgets('9 → 12 from page 2: the same row, now the fourth of page 1', (tester) async {
        glides(await run(tester, BinderLayout.nine, 1, 0, '10'));
        expect(find.text('1 of 4'), findsOneWidget);
      });

      testWidgets('9 → 12 from the middle of page 2: the row in view, not page 1 (cards 13–15)', (tester) async {
        stays(await run(tester, BinderLayout.nine, 1, 230, '13'));
        expect(find.text('2 of 4'), findsOneWidget);
      });

      testWidgets('12 → 9 on the fourth row: glides to the top of page 2', (tester) async {
        glides(await run(tester, BinderLayout.twelve, 0, null, '10'));
        expect(find.text('2 of 5'), findsOneWidget);
      });
    });

    testWidgets('cover flow: tapping a side card brings it to the centre', (tester) async {
      await pumpView(tester, GalleryView.coverFlow);
      final box = tester.getRect(find.byType(CoverFlowGallery));
      await tester.tapAt(Offset(box.right - 20, box.top + box.height * 0.4));
      await tester.pumpAndSettle();
      expect(find.text('Card 1'), findsNothing);
      expect(find.textContaining(RegExp(r'^Card \d+$')), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(2000, 0), 3000);
      await tester.pumpAndSettle();
      expect(find.text('Card 1'), findsOneWidget);
    });

    testWidgets('view and sort choices are remembered', (tester) async {
      await pumpView(tester, GalleryView.grid);
      await tester.tap(find.byTooltip('Display options'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Single card'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Name'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      final c = (await repo.collections()).single;
      expect(c.view, GalleryView.single);
      expect(c.sort, CardSort.name);
      // Name order: "Card 1", "Card 10", "Card 2"…
      expect(find.text('Card 1'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('Card 10'), findsOneWidget);
    });
  });
}
