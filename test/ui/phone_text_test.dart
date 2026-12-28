import 'dart:io';


import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/ui/collection_screen.dart';
import 'package:kenjis_card_collection/ui/gallery/card_tile.dart';
import 'package:kenjis_card_collection/ui/prices/price_widgets.dart';
import 'package:kenjis_card_collection/ui/widgets/move_copy_dialog.dart';
import 'package:kenjis_card_collection/ui/widgets/variant_lines.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// Single card and Cover flow at the user's phone's text size, in the
/// phone's own font: the test font's square letters would wrap anything.
void main() {
  setUpAll(() async {
    final fonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    final roboto = FontLoader('Roboto');
    for (final weight in ['Regular', 'Medium']) {
      roboto.addFont(Future.value(ByteData.sublistView(File('$fonts/Roboto-$weight.ttf').readAsBytesSync())));
    }
    await roboto.load();
  });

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

  /// As the user's phone: Android 14's text scaling on a 411 dp screen.
  Widget phoneScreen() => MaterialApp(
    theme: ThemeData(appBarTheme: const AppBarTheme(toolbarHeight: toolbarHeight)),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const Android14TextScaler()),
      child: Builder(builder: (context) => systemBarFit(context, child!)),
    ),
    home: CollectionScreen(collectionId: col),
  );

  testWidgets('Grid and Binder, phone text size: the price range stays on the card', (tester) async {
    final dear = testCard(id: 'sv1-7', localId: '7', name: 'Dear', prices: const CardPrices(trend: 12.4, trendHolo: 118));
    await repo.addCard(col, dear, CardVariant.normal);
    await repo.addCard(col, dear, CardVariant.reverse);
    for (final view in [GalleryView.grid, GalleryView.binder]) {
      await repo.updateGallerySettings(col, view: view);
      await pump(tester, KeyedSubtree(key: ValueKey(view), child: phoneScreen()), catalog: FakeCatalog([furret, pika, noPrice, dear]));
      expect(tester.takeException(), isNull);
      final range = find.text(r'$18.60 – $177');
      expect(range, findsOneWidget, reason: '$view');
      final card = tester.getRect(find.ancestor(of: range, matching: find.byType(CardTile)));
      final badge = tester.getRect(find.ancestor(of: range, matching: find.byType(PriceBadge)));
      expect(badge.left, greaterThanOrEqualTo(card.left));
      expect(badge.right, lessThanOrEqualTo(card.right));
      expect(find.text(r'$0.30'), findsOneWidget, reason: 'one variant: one price');
    }
  });

  testWidgets('List, phone text size: the variants popup stays off the screen\'s edges (0.31.1)', (tester) async {
    await repo.addCard(col, furret, CardVariant.reverse, quantity: 12);
    await repo.updateGallerySettings(col, view: GalleryView.list);
    await pump(tester, phoneScreen());
    await tester.tap(find.text('2 variants · ×14'));
    await tester.pumpAndSettle();
    final popup = tester.getRect(find.byKey(const ValueKey('variants-popup')));
    expect(popup.left, greaterThanOrEqualTo(16));
    expect(popup.right, lessThanOrEqualTo(tester.view.physicalSize.width / tester.view.devicePixelRatio - 16));
  });

  for (final view in [GalleryView.single, GalleryView.coverFlow]) {
    testWidgets('${view.label}, phone text size: breakdown rows on one line, all text clear of the bar (0.28.1)', (tester) async {
      await repo.addCard(col, furret, CardVariant.reverse);
      await repo.updateGallerySettings(col, view: view, sort: CardSort.name);
      await pump(tester, phoneScreen());
      for (final landscape in [false, true]) {
        if (landscape) {
          tester.view.physicalSize = const Size(2400, 1080);
          await tester.pumpAndSettle();
        }
        expect(
          tester.getRect(find.text('1 of 3')).bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Find')).top),
          reason: 'landscape: $landscape',
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('collection-value'))).bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
          reason: 'title bar, landscape: $landscape',
        );
        await tester.tapAt(tester.getCenter(find.textContaining('2 variants · ×3')));
        await tester.pumpAndSettle();
        final popup = find.byKey(const ValueKey('variants-popup'));
        final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(screen.expandToInclude(tester.getRect(popup)), screen, reason: 'on screen, landscape: $landscape');
        for (final word in ['Variant', 'Normal', 'Reverse holo']) {
          final text = tester.renderObject<RenderParagraph>(
            find.descendant(of: find.descendant(of: popup, matching: find.text(word)), matching: find.byType(RichText)),
          );
          expect(text.size.height, lessThan(30), reason: '$word wraps, landscape: $landscape');
        }
        await tester.tapAt(const Offset(20, 300));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('${view.label}: the count stays put whatever the card says (0.28.1)', (tester) async {
      await repo.addCard(
        col,
        testCard(id: 'SV1S-106', localId: '106', name: 'コライドンex', language: CardLanguage.ja, setName: 'スカーレットex'),
        CardVariant.holo,
      );
      await repo.addCard(
        col,
        testCard(id: 'sv9-1', localId: '1', name: 'Zz', setName: 'A set with a name far too long for one line of a phone'),
        CardVariant.normal,
      );
      await repo.updateGallerySettings(col, view: view, sort: CardSort.name);
      await pump(tester, phoneScreen());
      final tops = <double>{}, names = <double>{};
      for (var i = 0; i < 5; i++) {
        tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(i);
        await tester.pumpAndSettle();
        tops.add(tester.getRect(find.text('${i + 1} of 5')).top);
        final name = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>().firstWhere(
          (t) => ['Furret', 'Pikachu', 'Rare thing', 'コライドンex', 'Zz'].contains(t),
        );
        names.add(tester.getRect(find.text(name)).center.dy.roundToDouble());
      }
      expect(tops, hasLength(1));
      expect(names, hasLength(1));
    });
  }

  for (final (view, what, count) in [
    (GalleryView.single, 'card', 3),
    (GalleryView.coverFlow, 'card', 3),
    (GalleryView.binder, 'page', 2),
  ]) {
    testWidgets('${view.label}: ‹ › step through, grey at the ends, clear of the bar', (tester) async {
      if (view == GalleryView.binder) {
        for (var i = 0; i < 9; i++) {
          await repo.addCard(col, testCard(id: 'sv8-$i', localId: '$i', name: 'More $i'), CardVariant.normal);
        }
      }
      await repo.updateGallerySettings(col, view: view, sort: CardSort.name);
      await pump(tester, phoneScreen());
      bool enabled(String tip) =>
          tester.widget<IconButton>(find.ancestor(of: find.byTooltip(tip), matching: find.byType(IconButton))).onPressed != null;
      for (final landscape in [false, true]) {
        if (landscape) {
          tester.view.physicalSize = const Size(2400, 1080);
          await tester.pumpAndSettle();
        }
        expect(enabled('Previous $what'), isFalse);
        for (var i = 1; i < count; i++) {
          await tester.tap(find.byTooltip('Next $what'));
          await tester.pumpAndSettle();
          expect(find.text('${i + 1} of $count'), findsOneWidget, reason: 'landscape: $landscape');
        }
        expect(enabled('Next $what'), isFalse);
        final countAt = tester.getRect(find.text('$count of $count'));
        final arrow = tester.getRect(find.byIcon(Icons.chevron_right));
        expect(countAt.bottom, lessThanOrEqualTo(tester.getRect(find.text('Find')).top));
        expect(arrow.center.dy, closeTo(countAt.center.dy, 1.5), reason: 'beside the count');
        for (var i = 1; i < count; i++) {
          await tester.tap(find.byTooltip('Previous $what'));
          await tester.pumpAndSettle();
        }
        expect(find.text('1 of $count'), findsOneWidget);
      }
    });
  }

  testWidgets('Move or copy, three variants: nothing wraps, portrait needs no scrolling', (tester) async {
    await repo.addCard(col, furret, CardVariant.holo);
    await repo.addCard(col, furret, CardVariant.reverse, quantity: 4);
    final to = await repo.createCollection('A collection with quite a long name');
    await repo.addCard(to, furret, CardVariant.reverse, quantity: 8);
    await pump(
      tester,
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const Android14TextScaler()),
          child: child!,
        ),
        home: MoveCopyDialog(cards: [for (final c in await repo.cards(col)) if (c.ref.name == 'Furret') c]),
      ),
    );
    tester.view.physicalSize = const Size(720, 1612);
    tester.view.devicePixelRatio = 1.75;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('to')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A collection with quite a long name').last);
    await tester.pumpAndSettle();
    final scroll = find.descendant(of: find.byType(MoveCopyDialog), matching: find.byType(Scrollable)).first;
    expect(tester.state<ScrollableState>(scroll).position.maxScrollExtent, 0);
    for (final e in find.descendant(of: find.byType(AfterTable), matching: find.byType(RichText)).evaluate()) {
      expect(e.size!.height, lessThan(32), reason: '${(e.widget as RichText).text.toPlainText()} wraps');
    }
    // Low screens: never the whole height (the dialog's own margins); the fields scroll, the buttons stay.
    for (final size in [const Size(1612, 720), const Size(720, 1000)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final dialog = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Material)).first;
      expect(tester.getSize(dialog).height, lessThanOrEqualTo(size.height / 1.75 - 48));
      expect(find.widgetWithText(FilledButton, 'Move').hitTestable(), findsOneWidget);
      await tester.drag(scroll, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AfterTable), matching: find.text('Reverse holo')).hitTestable(), findsOneWidget);
    }
  });
}
