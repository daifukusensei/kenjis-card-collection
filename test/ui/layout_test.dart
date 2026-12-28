import 'dart:io';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/data/search_sort.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/collection_screen.dart';
import 'package:kenjis_card_collection/ui/home_screen.dart';
import 'package:kenjis_card_collection/ui/gallery/binder_gallery.dart';
import 'package:kenjis_card_collection/ui/gallery/cover_flow_gallery.dart';
import 'package:kenjis_card_collection/ui/search_screen.dart';
import 'package:kenjis_card_collection/ui/scan_screen.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/ui/prices/price_screens.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:kenjis_card_collection/ui/widgets/bottom_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

void main() {
  late Database db;
  late CollectionRepository repo;
  late int col;

  setUp(() async {
    SearchScreen.lastTab = SearchScreen.allCardsTab;
    SearchScreen.lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    col = await repo.createCollection('Binder');
    for (var i = 1; i <= 14; i++) {
      await repo.addCard(col, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
    }
  });
  tearDown(() => db.close());

  /// Moto g 5G-sized screen, portrait or landscape.
  Future<void> pump(WidgetTester tester, Widget home, {bool landscape = false, AppSettings? settings}) async {
    tester.view.physicalSize = landscape ? const Size(2400, 1080) : const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final noNetwork = MockClient((_) async => http.Response('', 404));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(settings ?? const AppSettings()),
        settingsRepositoryProvider.overrideWithValue(SettingsRepository(db)),
        catalogProvider.overrideWithValue(FakeCatalog(const [])),
        exchangeRateSourceProvider.overrideWithValue(FakeRates()),
        imageStoreProvider.overrideWithValue(ImageStore(
          directory: Directory.systemTemp.createTempSync('layout_images'),
          client: noNetwork,
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
      ],
      child: home,
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openView(
    WidgetTester tester,
    GalleryView view, {
    bool landscape = false,
    BinderLayout? binder,
    AppSettings? settings,
  }) async {
    await repo.updateGallerySettings(col, view: view, binderLayout: binder);
    await pump(tester, MaterialApp(home: CollectionScreen(collectionId: col)), landscape: landscape, settings: settings);
  }

  /// Top of the bottom bar.
  double barTop(WidgetTester tester) => tester.getRect(find.byWidgetPredicate((w) => w is Hero && w.tag == 'bottom-bar').first).top;

  testWidgets('collections: touch and hold, then drag to rearrange', (tester) async {
    await repo.createCollection('Trades');
    await repo.createCollection('Wishlist');
    await pump(tester, const CardTrackerApp());
    expect(find.byTooltip('Scan with camera'), findsOneWidget, reason: 'Home scans too');
    expect(
      tester.getCenter(find.byTooltip('Find & add cards')).dx,
      lessThan(tester.getCenter(find.byTooltip('Scan with camera')).dx),
      reason: 'Search, then Scan, as in a collection (user)',
    );
    double y(String name) => tester.getCenter(find.text(name)).dy;
    expect(y('Binder') < y('Trades') && y('Trades') < y('Wishlist'), isTrue);

    final g = await tester.startGesture(tester.getCenter(find.text('Wishlist')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    final dy = y('Binder') - y('Wishlist') - 20;
    for (var i = 0; i < 10; i++) {
      await g.moveBy(Offset(0, dy / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    await g.up();
    await tester.pumpAndSettle();

    expect((await repo.collections()).map((c) => c.name), ['Wishlist', 'Binder', 'Trades']);
    expect(y('Wishlist') < y('Binder'), isTrue);
    // The handle drags at once, no hold (user, 0.18.10).
    final handle = find.descendant(of: find.widgetWithText(ListTile, 'Trades'), matching: find.byIcon(Icons.drag_indicator));
    final h = await tester.startGesture(tester.getCenter(handle));
    final up = y('Wishlist') - y('Trades') - 20;
    for (var i = 0; i < 10; i++) {
      await h.moveBy(Offset(0, up / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await h.up();
    await tester.pumpAndSettle();
    expect((await repo.collections()).map((c) => c.name), ['Trades', 'Wishlist', 'Binder']);

    // A plain tap still opens the collection.
    await tester.tap(find.text('Trades'));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionScreen), findsOneWidget);
  });

  testWidgets('cards-per-page choices only in the binder view', (tester) async {
    await openView(tester, GalleryView.grid);
    await tester.tap(find.byTooltip('Display options'));
    await tester.pumpAndSettle();
    expect(find.text('Cards per page'), findsNothing);
    await tester.tap(find.byTooltip('Binder'));
    await tester.pumpAndSettle();
    expect(find.text('Cards per page'), findsOneWidget);
    expect(find.text('12 (3×4)'), findsOneWidget);
  });

  group('cover flow, portrait', () {
    test('the card takes the same share of the width on every phone', () {
      for (final (w, h) in const [(360.0, 640.0), (411.0, 715.0), (411.0, 760.0)]) {
        final l = coverFlowLayout(w, h);
        expect(l.cardWidth, closeTo(w * CoverFlowGallery.portraitWidth, 1e-9), reason: '$w × $h');
      }
    });

    test('card, reflection and caption are centred and fit, also on short screens and tablets', () {
      for (final (w, h) in const [(411.0, 715.0), (360.0, 450.0), (800.0, 1090.0), (600.0, 610.0)]) {
        for (final caption in const [coverFlowCaptionHeight, coverFlowCaptionHeight * 1.5]) {
          final l = coverFlowLayout(w, h, caption: caption);
          final top = l.centreY - l.cardHeight / 2;
          expect(top, greaterThanOrEqualTo(8 - 1e-9), reason: '$w × $h');
          expect(h - (l.captionTop + caption), closeTo(top, 1e-9), reason: '$w × $h');
          expect(l.cardWidth / l.cardHeight, closeTo(63 / 88, 1e-9));
        }
      }
    });
  });

  group('landscape', () {
    double cardHeight(WidgetTester tester) => tester.getSize(find.byType(CardImage).first).height;

    testWidgets('cover flow: the centre card fills most of the height and stays on screen',
        (tester) async {
      await openView(tester, GalleryView.coverFlow, landscape: true);
      final area = tester.getRect(find.byType(CoverFlowGallery));
      expect(find.text('Card 1'), findsOneWidget, reason: 'caption');
      final caption = tester.getRect(find.text('Card 1'));
      expect(caption.bottom, lessThanOrEqualTo(area.bottom), reason: 'caption visible');
      final layout = coverFlowLayout(area.width, area.height, caption: coverFlowLandscapeCaptionHeight);
      expect(layout.cardHeight, greaterThan(area.height * 0.6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a side navigation bar is kept clear; the app bar is as tall as in portrait', (tester) async {
      // 3-button navigation on the left, as on the moto g in landscape.
      tester.view.padding = const FakeViewPadding(left: 48 * 2.625, top: 24 * 2.625);
      addTearDown(tester.view.resetPadding);
      await pump(tester, const CardTrackerApp(), landscape: true);
      final bar = tester.getRect(find.byType(AppBar));
      expect(bar.left, greaterThanOrEqualTo(48));
      expect(bar.height - 24, toolbarHeight, reason: 'below the status bar (user, 0.35.0: it was compact)');
      expect(tester.getSize(find.byKey(const ValueKey('bottom-bar'))).height, toolbarHeight, reason: 'as the bottom bar');
      expect(tester.getRect(find.text('Binder')).left, greaterThan(48));

      // Portrait: the same.
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.padding = const FakeViewPadding(top: 24 * 2.625, bottom: 48 * 2.625);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(AppBar)).height - 24, toolbarHeight, reason: "Material 3 small top app bar (0.26.12)");
    });

    testWidgets('cover flow: the caption stays on screen with larger text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openView(tester, GalleryView.coverFlow, landscape: true);
      final area = tester.getRect(find.byType(CoverFlowGallery));
      final details = tester.getRect(find.textContaining('Darkness Ablaze'));
      expect(details.bottom, lessThanOrEqualTo(area.bottom));
    });

    testWidgets('binder: legible pockets and a page that scrolls', (tester) async {
      await openView(tester, GalleryView.binder, landscape: true);
      final pocket = tester.getSize(find.byType(CardImage).first);
      expect(pocket.width, greaterThanOrEqualTo(BinderGallery.minPocketWidth));
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      // The bottom row is reachable by scrolling.
      await tester.dragUntilVisible(
        find.bySemanticsLabel(RegExp('^Card 9 ')),
        find.byType(SingleChildScrollView),
        const Offset(0, -100),
      );
      expect(tester.getRect(find.bySemanticsLabel(RegExp('^Card 9 '))).bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(BinderGallery)).bottom));
    });

    test('binder: portrait phones keep a whole page without scrolling', () {
      for (final layout in BinderLayout.values) {
        final s = BinderGallery.pocketSize(width: 367, height: 600, layout: layout);
        expect(s.scrolls, isFalse, reason: layout.label);
      }
      final land = BinderGallery.pocketSize(width: 870, height: 120, layout: BinderLayout.nine);
      expect(land.scrolls, isTrue);
      expect(land.pocketWidth, BinderGallery.maxScrollingPocketWidth);
    });

    testWidgets('single card: the card is shown, details beside it', (tester) async {
      await openView(tester, GalleryView.single, landscape: true);
      expect(cardHeight(tester), greaterThan(150));
      final card = tester.getRect(find.byType(CardImage).first);
      final name = tester.getRect(find.text('Card 1'));
      expect(name.left, greaterThan(card.right), reason: 'details to the right');
      expect(tester.getRect(find.text('1 of 14')).left, greaterThan(card.right));
    });

    testWidgets('portrait single card is unchanged: details under the card', (tester) async {
      await openView(tester, GalleryView.single);
      final card = tester.getRect(find.byType(CardImage).first);
      expect(tester.getRect(find.text('Card 1')).top, greaterThan(card.bottom));
    });
  });

  group('navigation bar and buttons keep clear of the cards (0.6.2)', () {
    /// Portrait with the 3-button bar (48 dp) at the bottom.
    Future<void> openPortrait(WidgetTester tester, GalleryView view) async {
      await repo.updateGallerySettings(col, view: view);
      tester.view.padding = const FakeViewPadding(top: 24 * 2.625, bottom: 48 * 2.625);
      addTearDown(tester.view.resetPadding);
      await pump(tester, const CardTrackerApp());
      await tester.tap(find.text('Binder'));
      await tester.pumpAndSettle();
    }

    double screenHeight(WidgetTester tester) =>
        tester.view.physicalSize.height / tester.view.devicePixelRatio;

    testWidgets('binder: page number above the navigation bar, nothing floats', (tester) async {
      await openPortrait(tester, GalleryView.binder);
      expect(find.byType(FloatingActionButton), findsNothing);
      final page = tester.getRect(find.textContaining('1 of'));
      expect(page.bottom, lessThanOrEqualTo(screenHeight(tester) - 48));
    });

    testWidgets('grid: the last row scrolls fully above the navigation bar', (tester) async {
      await openPortrait(tester, GalleryView.grid);
      await tester.drag(find.byType(GridView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      final last = tester.getRect(find.byType(CardImage).last);
      expect(last.bottom, lessThanOrEqualTo(screenHeight(tester) - 48));
    });

    testWidgets('single: details above the navigation bar', (tester) async {
      await openPortrait(tester, GalleryView.single);
      expect(tester.getRect(find.text('1 of 14')).bottom,
          lessThanOrEqualTo(screenHeight(tester) - 48));
    });

    testWidgets('scan screen, landscape: the shutter is beside the hint, not on it',
        (tester) async {
      tester.view.physicalSize = const Size(2400, 1080);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          builder: (context, child) => systemBarFit(context, child!),
          home: ScanScreen(collectionId: col),
        ),
      ));
      await tester.pump();
      final hint = tester.getRect(find.textContaining('Fill the frame'));
      final shutter = tester.getRect(find.byTooltip('Take photo'));
      expect(hint.overlaps(shutter), isFalse);
      expect(shutter.left, greaterThanOrEqualTo(hint.right));
      expect(tester.getRect(find.byType(AppBar)).height, kToolbarHeight);
    });

    testWidgets('dark screens, landscape: the title is styled as on every other page (0.33.0, phone)', (tester) async {
      tester.view.physicalSize = const Size(2400, 1080);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      Widget page(BuildContext context, String title) => Scaffold(appBar: AppBar(title: Text(title)));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        builder: (context, child) => systemBarFit(context, child!),
        home: Builder(
          builder: (context) => Column(children: [
            Expanded(child: page(context, 'Plain')),
            Expanded(child: AppDarkTheme.wrap(context, Builder(builder: (c) => page(c, 'Dark')), always: false)),
          ]),
        ),
      ));
      TextStyle style(String t) => tester.renderObject<RenderParagraph>(find.text(t)).text.style!;
      expect(style('Dark').fontSize, style('Plain').fontSize);
      expect(style('Dark').fontWeight, style('Plain').fontWeight);
      expect(style('Dark').height, style('Plain').height);
    });

    testWidgets('camera icon scans; the magnifier finds owned cards here, then in every collection', (tester) async {
      final other = await repo.createCollection('Trades');
      await repo.addCard(other, testCard(id: 'sv2-99', localId: '99', name: 'Card 99'), CardVariant.normal);
      await openView(tester, GalleryView.grid);
      expect(find.byTooltip('Add card'), findsNothing, reason: 'search adds too');
      expect(find.byTooltip('Scan with camera'), findsOneWidget);

      await tester.tap(find.byTooltip('Find & add cards'));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'card 9');
      await tester.pumpAndSettle();
      await tester.tap(find.text('My cards'));
      await tester.pumpAndSettle();
      final here = find.text('Card 9\nsv1-9'), there = find.text('Card 99\nsv2-99');
      expect(here, findsOneWidget);
      // Starts on the collection it was opened from (user, 0.19.7).
      expect(there, findsNothing, reason: 'this collection only at first');
      final field = find.byType(EditableText);
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      // With the keyboard up, the chip's menu opens at once, as the sort's,
      // and the keyboard goes meanwhile and stays away (user, 0.36.0).
      tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      final all = find.byKey(const ValueKey('pick-collection-all'));
      await tester.tap(find.byKey(const ValueKey('collection-picker')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(all, findsOneWidget, reason: 'no wait for the keyboard');
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse, reason: 'keyboard asked to close');
      await tester.pump(const Duration(milliseconds: 400));
      final open = tester.getRect(all);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getRect(all), open, reason: 'stays put as the keyboard goes');
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse, reason: 'keyboard stays away');
      // Entries as in the sort menu.
      await tester.tap(find.byTooltip('Sort'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(CheckedPopupMenuItem<SearchSort>).first).height, open.height);
      await tester.tapAt(const Offset(5, 900));
      await tester.pumpAndSettle();
      expect(there, findsOneWidget, reason: 'All collections');
      final a = tester.getTopLeft(here), b = tester.getTopLeft(there);
      expect(a.dy < b.dy || (a.dy == b.dy && a.dx < b.dx), isTrue, reason: 'this collection first');
      await tester.pump(SearchScreen.typingPause);
      await tester.pumpAndSettle();
    });

    testWidgets('Find: nothing moves as the keyboard opens; the last cards scroll clear of it (0.36.0)', (tester) async {
      await pump(tester, MaterialApp(home: SearchScreen(collectionId: col)));
      await tester.pumpAndSettle();
      final hint = find.textContaining('Find cards you own');
      final before = tester.getRect(hint);
      const keyboard = 300.0;
      final top = tester.view.physicalSize.height / tester.view.devicePixelRatio - keyboard;
      for (final h in [80.0, 200.0, keyboard]) {
        tester.view.viewInsets = FakeViewPadding(bottom: h * tester.view.devicePixelRatio);
        await tester.pump();
        expect(tester.getRect(hint), before);
      }
      expect(tester.getRect(find.textContaining('By name, set or number')).bottom, lessThan(top), reason: 'not under the keyboard');

      await tester.enterText(find.byType(TextField), 'card');
      await tester.tap(find.text('My cards'));
      await tester.pumpAndSettle();
      final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.textContaining('\nsv1-9')).bottom, lessThanOrEqualTo(top));
      await tester.pump(SearchScreen.typingPause);
      await tester.pumpAndSettle();
    });

    test('scan guide: in landscape frame and hint fit the height', () {
      for (final size in const [Size(700, 340), Size(810, 367), Size(600, 300)]) {
        final f = scanGuideFrame(size);
        expect(f.top, greaterThanOrEqualTo(0));
        expect(f.bottom + 8 + scanHintHeight, lessThanOrEqualTo(size.height));
        expect(f.center.dx, closeTo(size.width / 2, 1e-9));
        expect(f.height, greaterThan(size.height * 0.6));
      }
    });

    test('scan guide: in portrait frame and hint are spread evenly above the shutter (0.49.0)', () {
      for (final size in const [Size(411, 830), Size(411, 700), Size(360, 560), Size(360, 900)]) {
        final f = scanGuideFrame(size);
        final below = size.height - scanControlsHeight - f.bottom;
        final gap = (below - scanHintHeight) / 2;
        expect(gap, greaterThanOrEqualTo(12 - 1e-9), reason: '$size');
        final previewTop = (size.height - size.width * 16 / 9) / 2;
        expect(f.top, greaterThan(previewTop), reason: 'inside the preview: $size');
        if (f.top > previewTop + 8 + 1e-9) expect(f.top, closeTo(gap, 1e-9), reason: '$size');
      }
      expect(scanGuideFrame(const Size(411, 830)).width, closeTo(411 * 0.78, 1e-9), reason: 'as large as before');
    });
  });

  group('bottom bar on Home and collections', () {
    testWidgets('Home: Find, Scan, New collection on the docked bar, whole; Settings stays on top', (tester) async {
      await pump(tester, const CardTrackerApp());
      final height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final bar = tester.getRect(find.byWidgetPredicate((w) => w is Hero && w.tag == 'bottom-bar'));
      expect(bar.height, BottomBar.height);
      expect(bar.bottom, height, reason: 'docked to the bottom edge');
      expect(bar.width, tester.view.physicalSize.width / tester.view.devicePixelRatio, reason: 'full width');
      final labels = ['Find', 'Scan', 'New collection'];
      final xs = [for (final l in labels) tester.getCenter(find.widgetWithText(FilledButton, l)).dx];
      expect(xs, orderedEquals([...xs]..sort()));
      // Labels whole on the phone: checked in a Roboto host render (the
      // test font's glyphs are a full em wide, stack testing.md).
      expect(find.byTooltip('Find & add cards'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.getCenter(find.byTooltip('Settings')).dy, lessThan(100));
    });

    testWidgets('collection: Find & add and Scan on the bar; Display options in the title bar with the value', (tester) async {
      await openView(tester, GalleryView.grid);
      final bar = find.byKey(const ValueKey('screen-bar'));
      for (final t in ['Find & add cards', 'Scan with camera']) {
        expect(find.descendant(of: bar, matching: find.byTooltip(t)), findsOneWidget);
      }
      for (final t in ['Display options']) {
        expect(find.descendant(of: find.byType(AppBar), matching: find.byTooltip(t)), findsOneWidget);
      }
      expect(find.descendant(of: find.byType(AppBar), matching: find.byKey(const ValueKey('collection-value'))), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('Update prices')), findsNothing, reason: 'pull down instead (0.26.0)');
    });

    testWidgets('selecting: the value stays; Select all, Remove, Move or copy on the bar', (tester) async {
      await openView(tester, GalleryView.grid);
      await tester.longPress(find.byType(CardImage).first);
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: find.byKey(const ValueKey('collection-value'))), findsOneWidget);
      final xs = [for (final k in ['select-all', 'select-remove', 'select-move']) tester.getCenter(find.byKey(ValueKey(k))).dx];
      expect(xs, orderedEquals([...xs]..sort()));
      expect(find.byTooltip('Find & add cards'), findsNothing, reason: 'the bar cross-faded to the selection');
    });

    for (final (view, binder) in [
      (GalleryView.binder, BinderLayout.twelve),
      (GalleryView.binder, BinderLayout.nine),
      (GalleryView.single, null),
    ]) {
      testWidgets('${view.label} ${binder?.label ?? ''}: nothing under the bar', (tester) async {
        await openView(tester, view, binder: binder);
        final top = barTop(tester);
        for (final image in find.byType(CardImage).hitTestable().evaluate()) {
          expect(tester.getRect(find.byWidget(image.widget)).bottom, lessThanOrEqualTo(top));
        }
        if (view == GalleryView.binder) {
          expect(tester.getRect(find.textContaining('1 of')).bottom, lessThanOrEqualTo(top));
        }
      });
    }

    testWidgets('Cover flow: the cards and caption end above the bar', (tester) async {
      await openView(tester, GalleryView.coverFlow);
      expect(tester.getRect(find.text('Card 1').last).bottom, lessThanOrEqualTo(barTop(tester)));
    });

    /// How visible [of] is: every fade and opacity above it, multiplied.
    double shown(WidgetTester tester, Finder of) {
      var v = 1.0;
      tester.element(of).visitAncestorElements((e) {
        final w = e.widget;
        if (w is FadeTransition) v *= w.opacity.value;
        if (w is Opacity) v *= w.opacity;
        return true;
      });
      return v;
    }

    Finder barOf(Finder page) => find.descendant(of: page, matching: find.byWidgetPredicate((w) => w is Hero && w.tag == 'bottom-bar'));

    testWidgets('Home → collection: the bar stays, only its buttons change (fade); no whole-bar fade (user, 0.26.12)', (tester) async {
      await pump(tester, const CardTrackerApp());
      await tester.tap(find.text('Binder'));
      var swapped = false;
      for (var f = 0; f < 40 && find.byType(BarEntry).evaluate().isEmpty; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      swapped = find.byType(BarEntry).evaluate().isNotEmpty;
      expect(swapped, isTrue, reason: 'one bar changing its buttons while the page opens');
      while (find.byType(BarEntry).evaluate().isNotEmpty) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(shown(tester, barOf(find.byType(CollectionScreen))), 1, reason: 'there at once when the page is open');
      expect(find.widgetWithText(FilledButton, 'Find'), findsOneWidget, reason: 'Find, as on Home (0.27.3)');
    });

    testWidgets('to and from Settings (no bar): Home\'s bar comes and goes with its page, never on its own (user, 0.27.1, 0.27.3)', (tester) async {
      await pump(tester, const CardTrackerApp());
      final home = find.byType(HomeScreen);
      final title = find.descendant(of: home, matching: find.text('Collections'));
      final pairs = <(double, double)>[];
      Future<void> watch() async {
        for (var f = 0; f < 40; f++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (home.evaluate().isEmpty) break;
          pairs.add((shown(tester, barOf(home)), shown(tester, title)));
        }
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('Settings'));
      await watch();
      await tester.pageBack();
      await watch();
      expect(pairs.any((p) => p.$2 > 0 && p.$2 < 1), isTrue, reason: 'the page fades: $pairs');
      for (final (bar, page) in pairs) {
        expect(bar, closeTo(page, 1e-9), reason: 'the bar as visible as its page: $pairs');
      }
    });

    testWidgets('a long value line ends in ⌄: a tap shows it whole over the dimmed page; elsewhere opens the history', (tester) async {
      await repo.renameCollection(col, 'A collection with a name far too long for the title bar');
      await openView(tester, GalleryView.grid);
      final more = find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.expand_more));
      expect(more, findsWidgets);
      await tester.tap(more.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('header-facts')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const ValueKey('header-facts')), matching: find.text('A collection with a name far too long for the title bar')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('header-facts-dim')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('header-facts')), findsNothing);
      // The amount, at the cut line's start (0.26.7: one paragraph with its status).
      final line = tester.getRect(find.byKey(const ValueKey('collection-value')));
      await tester.tapAt(line.centerLeft + const Offset(4, 0));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionValueScreen), findsOneWidget);
    });
  });
}
