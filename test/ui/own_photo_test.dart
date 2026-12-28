import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/images/own_photos.dart';
import 'package:kenjis_card_collection/ui/card_detail_screen.dart';
import 'package:kenjis_card_collection/ui/catalog_offline.dart';
import 'package:kenjis_card_collection/images/photo_crop.dart';
import 'package:kenjis_card_collection/images/save_picture.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/gallery/card_tile.dart';
import 'package:kenjis_card_collection/ui/gallery/card_viewer.dart';
import 'package:kenjis_card_collection/ui/photo_adjust_screen.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:kenjis_card_collection/ui/widgets/messages.dart';
import 'package:kenjis_card_collection/ui/widgets/owned_rows.dart';
import 'package:kenjis_card_collection/ui/widgets/placeholder_picture.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// The user's own photo in card view, and the corners screen.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('own_view'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Files, pictures and isolates need real time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('card page', () {
    late Database db;
    late CollectionRepository repo;
    late List<OwnedCard> cards;
    late ProviderContainer container;
    late _FakeSaver saver;
    late FakeCatalog catalog;
    var online = false;

    /// Holds back downloads until it completes.
    Completer<void>? gate;

    setUp(() async {
      sqfliteFfiInit();
      db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
      repo = CollectionRepository(db);
      final id = await repo.createCollection('C');
      await repo.addCard(id, testCard(), CardVariant.normal);
      cards = await repo.cards(id);
    });
    tearDown(() => db.close());

    /// [tcgdex]: TCGdex has a picture of the card (a PNG at its high URL).
    /// [own]: the user's photo of it, there before the page opens.
    Future<void> pump(WidgetTester tester, {Object? lookup, bool tcgdex = false, Uint8List? own, Widget? home}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final png = img.encodePng(img.Image(width: 63, height: 88));
      final client = MockClient(
        (r) async {
          await gate?.future;
          return online && r.url.path.endsWith('/high.webp') ? http.Response.bytes(png, 200) : http.Response('', 404);
        },
      );
      if (tcgdex) lookup ??= 'https://assets.tcgdex.net/en/swsh/swsh3/136';
      saver = _FakeSaver();
      online = tcgdex;
      catalog = FakeCatalog([testCard()]);
      if (lookup is SocketException) catalog.failWith = CatalogException('TCGdex unreachable');
      if (lookup != null) catalog.imageBases['en:swsh3-136'] = lookup;
      container = ProviderContainer(
        overrides: [
          collectionRepositoryProvider.overrideWithValue(repo),
          pictureSaverProvider.overrideWithValue(saver),
          catalogProvider.overrideWithValue(catalog),
          ownPhotoStoreProvider.overrideWithValue(OwnPhotoStore(Directory('${dir.path}/own'))),
          imageStoreProvider.overrideWithValue(ImageStore(
            directory: Directory('${dir.path}/images'),
            client: client,
            catalog: catalog,
            misses: repo,
          )),
        ],
      );
      addTearDown(container.dispose);
      if (own != null) {
        await tester.runAsync(() => container.read(ownPhotosProvider.notifier).save('en:swsh3-136', own));
      }
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (_, child) => MessageHost(child: child!),
          home: home ?? CardDetailScreen.owned(cards.single),
        ),
      ));
      await settle(tester);
    }

    final jpeg = img.encodeJpg(img.Image(width: 63, height: 88));
    final picture = find.descendant(of: find.byType(CardImage), matching: find.byType(Image));

    /// Opens the full-screen picture, whose floating bar has the photo
    /// actions.
    Future<void> openViewer(WidgetTester tester) async {
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show full screen'));
      await settle(tester);
    }

    Future<void> closeViewer(WidgetTester tester) async {
      await tester.tap(find.descendant(of: find.byType(PictureViewer), matching: find.byTooltip('Close')));
      await settle(tester);
    }

    /// Taps a photo action on the viewer's bar, by its tooltip.
    Future<void> tapAction(WidgetTester tester, String tip) async {
      await tester.tap(find.descendant(of: find.byType(PhotoBar), matching: find.byTooltip(tip)));
    }

    /// The photo actions on the picture's bar, left to right (by their
    /// tooltips); closes the picture again. The card page has none.
    Future<List<String>> photoItems(WidgetTester tester) async {
      for (final t in _photoTitles) {
        expect(find.byTooltip(t), findsNothing, reason: 'not on the card page (0.18.10)');
      }
      await openViewer(tester);
      final tips = find.descendant(of: find.byType(PhotoBar), matching: find.byType(Tooltip));
      final items = [
        for (final e in tips.evaluate()) (e.widget as Tooltip).message!,
      ]..sort((a, b) => tester.getTopLeft(find.byTooltip(a)).dx.compareTo(tester.getTopLeft(find.byTooltip(b)).dx));
      await closeViewer(tester);
      return items;
    }

    testWidgets('no picture: the same three actions on the picture\'s bar; a photo shows at once; Remove photo has Undo (0.18.10)', (tester) async {
      await pump(tester);
      expect(await photoItems(tester), ['Replace image', 'Remove image', 'Save image to device']);
      expect(picture, findsNothing);

      await tester.runAsync(() => container.read(ownPhotosProvider.notifier).save('en:swsh3-136', jpeg));
      await settle(tester);
      expect(picture, findsOneWidget);
      expect(await photoItems(tester), ['Replace image', 'Remove image', 'Save image to device']);

      await openViewer(tester);
      await tapAction(tester, 'Remove image');
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      // Quickly: the message lasts a few seconds.
      await tester.tap(find.descendant(of: find.byType(PictureViewer), matching: find.byTooltip('Close')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(picture, findsNothing);
      expect(find.text('Removed image of Furret'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(picture, findsOneWidget);
      expect(container.read(ownPhotosProvider)['en:swsh3-136']!.readAsBytesSync(), jpeg);
    });

    /// Which of the bar's buttons can be tapped: Replace, Remove, Save.
    List<bool> enabled(WidgetTester tester) => [
      for (final k in ['photo-replace', 'photo-remove', 'photo-save'])
        tester.widget<ButtonStyleButton>(find.byKey(ValueKey(k))).enabled,
    ];

    for (final tcgdex in [true, false]) {
      testWidgets('Remove works only on the user\'s photo, ${tcgdex ? 'over a TCGdex picture' : 'over the placeholder'}; the buttons stay put', (tester) async {
        await pump(tester, tcgdex: tcgdex);
        await openViewer(tester);
        expect(enabled(tester), [true, false, true]);
        final place = tester.getRect(find.byKey(const ValueKey('photo-save')));
        await tester.runAsync(() => container.read(ownPhotosProvider.notifier).save('en:swsh3-136', jpeg));
        await settle(tester);
        expect(enabled(tester), [true, true, true]);
        await tapAction(tester, 'Remove image');
        await settle(tester);
        expect(container.read(ownPhotosProvider), isEmpty);
        expect(enabled(tester), [true, false, true]);
        expect(tester.getRect(find.byKey(const ValueKey('photo-save'))), place);
      });
    }

    testWidgets('placeholder: Save puts it in the gallery as drawn, full size', (tester) async {
      await pump(tester);
      await openViewer(tester);
      final strong = Theme.of(tester.element(find.byType(PhotoBar))).colorScheme;
      await tapAction(tester, 'Save image to device');
      await settle(tester);
      expect(find.text('Saved to Pictures › Test album'), findsOneWidget);
      expect(saver.saved.single.$2, 'Furret swsh3-136 EN');
      final png = img.decodePng(Uint8List.fromList(saver.saved.single.$1))!;
      expect((png.width, png.height), (1008, 1408));
      expect(png.getPixel(0, 0).a, 0, reason: 'rounded corners stay clear');
      final edge = png.getPixel(20, 700);
      expect(
        [strong.primary, strong.secondary, strong.tertiary].map((c) => c.toARGB32() & 0xffffff),
        contains(edge.r.toInt() << 16 | edge.g.toInt() << 8 | edge.b.toInt()),
        reason: "the set's colour round the edge",
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline: a photo can be used; Save saves the standard placeholder (user, 0.37.12)', (tester) async {
      await pump(tester, lookup: const SocketException('offline'));
      expect(await photoItems(tester), ['Replace image', 'Remove image', 'Save image to device']);
      await openViewer(tester);
      await tapAction(tester, 'Save image to device');
      await settle(tester);
      final saved = saver.saved.single.$1;
      expect(img.decodePng(Uint8List.fromList(saved))!.width, 1008);
      expect(find.text('Saved to Pictures › Test album'), findsOneWidget, reason: 'as for any picture');
      final context = tester.element(find.byType(PhotoBar));
      final face = CardFace.ofOwned(cards.single);
      expect(saved, await tester.runAsync(() => placeholderPng(context, cards.single.ref, face)));
    });

    // User, 0.37.10: every few seconds, as the page tried TCGdex again, the
    // button turned into its spinner and back.
    testWidgets('offline: Own ×n and the variants stay while the page tries again', (tester) async {
      await pump(tester, lookup: const SocketException('offline'));
      final waiting = find.byWidgetPredicate(
        (w) => w.key == const ValueKey('own-waiting') || w.key == const ValueKey('variants-waiting'),
      );
      expect(find.byType(OwnButton), findsWidgets);
      expect(waiting, findsNothing);
      Future<void> tryAgain({required bool back}) async {
        final gate = Completer<void>();
        catalog.cardGate = gate.future;
        final asked = catalog.cardRequests.length;
        container.read(catalogOfflineProvider.notifier).tryAgain();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(waiting, findsNothing, reason: 'while asking');
        }
        expect(catalog.cardRequests.length, greaterThan(asked), reason: 'it did ask');
        if (back) catalog.failWith = null;
        gate.complete();
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
          await tester.pump(const Duration(milliseconds: 16));
          expect(waiting, findsNothing, reason: back ? 'as TCGdex answers' : 'as it fails');
        }
      }

      await tryAgain(back: false);
      await tryAgain(back: false);
      await tryAgain(back: true);
      // TCGdex's pictures still can't be reached: asked once more, not for ever.
      expect(container.read(catalogOfflineProvider), isNull);
      final lookups = catalog.imageLookups.length;
      await settle(tester);
      expect(catalog.imageLookups.length, lookups);
      expect(find.byType(OwnButton), findsWidgets);
      await settle(tester);
    });

    testWidgets('Save is disabled until the picture is here (user, 0.37.6)', (tester) async {
      gate = Completer<void>();
      addTearDown(() => gate = null);
      await pump(tester, tcgdex: true);
      await openViewer(tester);
      expect(enabled(tester), [true, false, false]);
      gate!.complete();
      await settle(tester);
      expect(enabled(tester), [true, false, true]);
      // Two quick taps save once.
      await tapAction(tester, 'Save image to device');
      await tapAction(tester, 'Save image to device');
      await settle(tester);
      expect(saver.saved, hasLength(1));
    });

    // User, 0.37.4 and 0.37.6: the first time a card is opened, it vanished on
    // the way to its page while the full-size picture was decoded.
    testWidgets('gallery to card page, first time: the flying card is never empty', (tester) async {
      final card = cards.single;
      await pump(
        tester,
        tcgdex: true,
        home: Builder(
          builder: (context) => GestureDetector(
            onTap: () => openCardPage(context, card),
            child: Center(
              child: SizedBox(
                width: 200,
                child: CardHero(tag: heroTag(card), card: card.ref, face: CardFace.ofOwned(card), cacheWidth: 40),
              ),
            ),
          ),
        ),
      );
      expect(picture, findsOneWidget);
      await tester.tap(find.byType(CardHero));
      // Real time only until the page is pushed; then none, so the full-size
      // picture stays undecoded for the whole flight.
      for (var i = 0; i < 40 && find.byType(CardDetailScreen, skipOffstage: false).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump();
      }
      var flying = 0;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final images = find.byType(CardImage);
        flying += images.evaluate().length;
        for (var n = 0; n < images.evaluate().length; n++) {
          final drawn = find.descendant(
            of: images.at(n),
            matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
          );
          expect(drawn, findsWidgets, reason: 'frame $i');
        }
      }
      expect(flying, greaterThan(0));
      expect(find.byType(CardDetailScreen), findsOneWidget);
      await settle(tester);
    });

    testWidgets('placeholder: Save is enabled from the first frame of full screen (user, 0.37.7)', (tester) async {
      await pump(tester);
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show full screen'));
      var seen = 0;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final e in find.byKey(const ValueKey('photo-save'), skipOffstage: false).evaluate()) {
          seen++;
          expect((e.widget as ButtonStyleButton).enabled, isTrue, reason: 'frame $i');
        }
      }
      expect(seen, greaterThan(0));
    });

    // User, 0.37.0: placeholders flashed on the way to full screen and back,
    // worst offline: each new view of the card began blank.
    for (final offline in [true, false]) {
      testWidgets('to full screen and back, ${offline ? 'offline' : 'without a picture'}: the stand-in never goes blank', (tester) async {
        await pump(tester, lookup: offline ? const SocketException('offline') : null);
        Future<void> watch(String when) async {
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            final images = find.byType(CardImage);
            for (var n = 0; n < images.evaluate().length; n++) {
              final standIn = find.descendant(of: images.at(n), matching: find.byType(CardPlaceholder));
              expect(standIn, findsOneWidget, reason: '$when, frame $i');
              final fade = find.ancestor(of: standIn, matching: find.byType(FadeTransition));
              for (final e in find.descendant(of: images.at(n), matching: find.byType(FadeTransition)).evaluate()) {
                expect((e.widget as FadeTransition).opacity.value, 1, reason: '$when, frame $i');
              }
              expect(fade, findsWidgets);
              expect(tester.widget<CardPlaceholder>(standIn).loading, isFalse, reason: '$when, frame $i');
              // The same one offline, no cloud (user, 0.37.12).
              expect(find.descendant(of: standIn, matching: find.byIcon(Icons.cloud_off)), findsNothing);
              expect(find.descendant(of: standIn, matching: find.byIcon(Icons.eco)), findsOneWidget);
            }
          }
        }

        await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Show full screen'));
        await watch('opening');
        await tester.tap(find.descendant(of: find.byType(PictureViewer), matching: find.byTooltip('Close')));
        await watch('closing');
      });
    }

    testWidgets('back online: the picture comes by itself on the next try (user, 0.37.1)', (tester) async {
      await pump(tester, lookup: const SocketException('offline'));
      expect(picture, findsNothing);
      expect(container.read(catalogOfflineProvider), isNotNull);
      catalog.imageBases['en:swsh3-136'] =
          'https://assets.tcgdex.net/en/swsh/swsh3/136';
      catalog.failWith = null;
      online = true;
      container.read(catalogOfflineProvider.notifier).tryAgain();
      await settle(tester);
      expect(picture, findsOneWidget);
      expect(container.read(catalogOfflineProvider), isNull);
    });

    testWidgets('TCGdex picture: Replace and Save, Remove disabled; removing the photo goes back to TCGdex\'s (user, 0.20.0)', (tester) async {
      await pump(tester, tcgdex: true);
      expect(picture, findsOneWidget);
      expect(await photoItems(tester), ['Replace image', 'Remove image', 'Save image to device']);

      Future<void> save() async {
        await openViewer(tester);
        await tapAction(tester, 'Save image to device');
        await settle(tester);
      }

      await save();
      expect(saver.saved.single.$2, 'Furret swsh3-136 EN');
      expect(saver.saved.single.$1.sublist(1, 4), 'PNG'.codeUnits, reason: "TCGdex's picture, as it is");
      expect(find.text('Saved to Pictures › Test album'), findsOneWidget);
      await closeViewer(tester);

      await tester.runAsync(() => container.read(ownPhotosProvider.notifier).save('en:swsh3-136', jpeg));
      await settle(tester);
      expect(await photoItems(tester), ['Replace image', 'Remove image', 'Save image to device']);
      await save();
      expect(saver.saved.last.$1, jpeg, reason: 'the own photo now');
      // The "Saved to…" message may sit over the bar until it goes.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tapAction(tester, 'Remove image');
      await settle(tester);
      expect(container.read(ownPhotosProvider), isEmpty);
      expect(picture, findsOneWidget, reason: "TCGdex's picture again");
    });
  });

  testWidgets('corners: dragging one moves only it; Reset puts it back; Done gives the corners', (tester) async {
    final path = '${dir.path}/photo.jpg';
    File(path).writeAsBytesSync(img.encodeJpg(img.Image(width: 600, height: 800)));
    CardPhoto? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.of(context)
              .push<CardPhoto>(MaterialPageRoute(builder: (_) => PhotoAdjustScreen(photo: CardPhoto(path)))),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
    final photo = tester.getRect(find.byType(RawImage));
    expect(photo.width / photo.height, closeTo(.75, .01));
    final start = centredCorners(const Size(600, 800));
    Offset at(Offset c) => photo.topLeft + Offset(c.dx * photo.width, c.dy * photo.height);

    bool enabled(String label) => tester
        .widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()))
        .enabled;
    // Beside the corner: it moves with the finger, it doesn't jump to it.
    Future<void> dragCorner() async {
      final drag = await tester.startGesture(at(start[0]) + const Offset(15, 10));
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(10, 10));
      }
      await drag.up();
      await tester.pump();
    }

    expect((enabled('Reset'), enabled('Done')), (false, true), reason: 'nothing to reset yet');
    await dragCorner();
    expect(enabled('Reset'), isTrue);
    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(enabled('Reset'), isFalse, reason: 'back where they were');
    await dragCorner();
    await tester.tap(find.text('Done'));
    await settle(tester);
    final moved = at(result!.corners![0]) - at(start[0]);
    expect(moved.dx, inInclusiveRange(15, 40));
    expect(moved.dx, closeTo(moved.dy, 1));
    expect(result!.corners!.sublist(1), start.sublist(1));
    expect(result!.path, path);
  });

  for (final brightness in Brightness.values) {
    testWidgets('corners: the page and its bar follow the ${brightness.name} theme (user, 0.45.2)', (tester) async {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(MaterialApp(theme: theme, home: PhotoAdjustScreen(photo: CardPhoto('${dir.path}/none.jpg'))));
      final bar = find.ancestor(of: find.byKey(const ValueKey('bottom-bar')), matching: find.byType(Material)).first;
      expect(tester.widget<Material>(bar).color, theme.colorScheme.surfaceContainer);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        brightness == Brightness.dark ? Colors.black : theme.colorScheme.surface,
      );
      await settle(tester);
    });
  }
}

const _photoTitles = ['Save image to device', 'Remove image', 'Replace image'];

class _FakeSaver implements PictureSaver {
  final saved = <(List<int>, String)>[];

  @override
  String get album => 'Test album';

  @override
  Future<void> save(Uint8List bytes, String name) async => saved.add((bytes, name));
}
