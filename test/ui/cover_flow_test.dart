import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/gallery/cover_flow_gallery.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// 1×1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  late Database db;
  late CollectionRepository repo;
  late Directory images;
  late List<OwnedCard> cards;

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    images = Directory.systemTemp.createTempSync('cover_flow_images');
    final col = await repo.createCollection('Binder');
    for (var i = 1; i <= 12; i++) {
      await repo.addCard(col, testCard(id: 'sv1-$i', localId: '$i', name: 'Card $i'), CardVariant.normal);
      // Every card's image is already on the phone, as after a first visit.
      File('${images.path}/en_sv1-$i.img').writeAsBytesSync(_png);
    }
    cards = await repo.cards(col);
  });
  tearDown(() {
    images.deleteSync(recursive: true);
    return db.close();
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final noNetwork = MockClient((_) async => http.Response('', 404));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        exchangeRateSourceProvider.overrideWithValue(FakeRates()),
        imageStoreProvider.overrideWithValue(ImageStore(
          directory: images,
          client: noNetwork,
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
      ],
      child: MaterialApp(home: Scaffold(body: CoverFlowGallery(cards: cards))),
    ));
    await tester.pumpAndSettle();
  }

  /// Image element per card seen so far: a card that is redrawn by a new
  /// element decodes again and blanks for a frame.
  final imageElements = <String, Set<Element>>{};

  /// Every drawn card shows its own picture: never another card's image and
  /// never the loading placeholder (both are one-frame flashes on a phone),
  /// and keeps the image elements it had.
  void expectEachCardShowsItself(WidgetTester tester, String when) {
    final now = <String, Set<Element>>{};
    for (final e in find.byType(CardImage).evaluate()) {
      final card = (e.widget as CardImage).card;
      final img = find.descendant(of: find.byWidget(e.widget), matching: find.byType(Image)).evaluate();
      (now[card.name] ??= {}).addAll(img);
    }
    for (final MapEntry(key: name, value: els) in now.entries) {
      final before = imageElements[name];
      if (before != null && before.length == els.length) {
        expect(els, before, reason: '$name was redrawn by new image elements $when');
      }
      imageElements[name] = els;
    }
    for (final e in find.byType(CardImage).evaluate()) {
      final card = (e.widget as CardImage).card;
      final shown = find.descendant(of: find.byWidget(e.widget), matching: find.byType(Image)).evaluate();
      expect(shown, isNotEmpty, reason: '${card.name} drew no image $when');
      var provider = (shown.first.widget as Image).image;
      if (provider is ResizeImage) provider = provider.imageProvider;
      final file = (provider as FileImage).file.path;
      expect(file, endsWith('en_sv1-${card.localId}.img'), reason: '${card.name} showed $file $when');
    }
  }

  testWidgets('a slow drag across cards never shows a card in another card\'s place', (tester) async {
    await pump(tester);
    expectEachCardShowsItself(tester, 'at rest');
    final box = tester.getRect(find.byType(CoverFlowGallery));
    final g = await tester.startGesture(Offset(box.center.dx + 150, box.top + box.height * 0.4));
    // About four cards' worth of finger travel in small steps, one frame each:
    // drawing order and the centre card change several times on the way.
    for (var i = 0; i < 120; i++) {
      await g.moveBy(const Offset(-6, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expectEachCardShowsItself(tester, 'at drag step $i');
    }
    await g.up();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectEachCardShowsItself(tester, 'while settling, frame $i');
    }
  });
}
