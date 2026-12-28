import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/ui/card_route.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers.dart';

/// A store whose pictures never arrive (a slow first download).
class _SlowStore extends ImageStore {
  _SlowStore()
    : super(
        directory: Directory.systemTemp.createTempSync('slow_images'),
        client: MockClient((_) async => http.Response('', 404)),
        catalog: FakeCatalog(const []),
        misses: _NoMisses(),
      );

  @override
  File? cached(CardRef ref) => null;

  @override
  Future<Picture> picture(CardRef ref) => Completer<Picture>().future;

  @override
  void release(CardRef ref) {}
}

/// Has every picture on the phone already.
class _FileStore extends _SlowStore {
  _FileStore(this.file);
  final File file;

  @override
  File? cached(CardRef ref) => file;
}

/// Answers when [gate] completes.
class _GatedStore extends _SlowStore {
  final gate = Completer<Picture>();

  @override
  Future<Picture> picture(CardRef ref) => gate.future;
}

class _NoMisses implements ImageMissLog {
  @override
  dynamic noSuchMethod(Invocation i) => Future.value();
}

void main() {
  // User, 0.19.1: at launch badges and loading boxes came first, then the
  // pictures jumped in. Now nothing shows for a moment, then all fades in.
  testWidgets('loading box waits, then fades in and tells the tile', (tester) async {
    var shown = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          imageStoreProvider.overrideWithValue(_SlowStore()),
          initialOwnPhotosProvider.overrideWithValue(const {}),
        ],
        child: MaterialApp(
          home: Center(
            child: SizedBox(
              width: 63,
              child: CardImage(card: testCard().ref, onShown: ({required instantly}) => shown++),
            ),
          ),
        ),
      ),
    );
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: find.byType(CircularProgressIndicator), matching: find.byType(AnimatedOpacity)),
        )
        .opacity;

    await tester.pump(const Duration(milliseconds: 300));
    expect(opacity(), 0, reason: 'no box flashing up before a quick picture');
    expect(shown, 0, reason: 'badges wait too');
    await tester.pump(CardImage.loadingAfter);
    await tester.pump();
    expect(opacity(), 1);
    expect(shown, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(shown, 1, reason: 'told once');
  });

  // User, 0.37.3: the box went as the download ended, the picture came after
  // decoding: an empty moment in between.
  for (final found in [true, false]) {
    testWidgets('loading box stays until ${found ? 'the picture' : 'the placeholder'} covers it', (tester) async {
      final store = _GatedStore();
      final file = File('${store.directory.path}/a.png')
        ..writeAsBytesSync(img.encodePng(img.Image(width: 63, height: 88)));
      await tester.pumpWidget(ProviderScope(
        overrides: [imageStoreProvider.overrideWithValue(store)],
        child: MaterialApp(
          home: Center(child: SizedBox(width: 63, child: CardImage(card: testCard(id: 'zz8-${found ? 1 : 2}').ref))),
        ),
      ));
      await tester.pump(CardImage.loadingAfter);
      await tester.pump(CardImage.fadeIn);
      double shown(Finder f) => f.evaluate().isEmpty
          ? 0
          : tester
                .widget<FadeTransition>(find.ancestor(of: f, matching: find.descendant(of: find.byType(CardImage), matching: find.byType(FadeTransition))).first)
                .opacity
                .value;
      final box = find.byType(CircularProgressIndicator);
      final after = found ? find.byType(RawImage) : find.byIcon(Icons.eco);
      expect(shown(box), 1);
      store.gate.complete((file: found ? file : null, none: !found));
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
        await tester.pump(const Duration(milliseconds: 16));
        expect(shown(box) > 0.95 || shown(after) > 0.95, isTrue, reason: 'frame $i: box ${shown(box)}, after ${shown(after)}');
      }
      expect(shown(after), 1);
      expect(box, findsNothing, reason: 'no spinner running on unseen');
    });
  }

  // User, 0.37.4: from the gallery to the card page for the first time, the
  // flying card was empty until the full-size picture was decoded.
  testWidgets('a picture drawn at one size shows at once at another', (tester) async {
    final file = File('${Directory.systemTemp.createTempSync('sizes').path}/a.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 630, height: 880)));
    final ref = testCard(id: 'zz7-1').ref;
    final store = _FileStore(file);
    Widget image(int? width, [int copies = 1]) => ProviderScope(
      overrides: [imageStoreProvider.overrideWithValue(store)],
      child: MaterialApp(
        home: Row(children: [
          for (var i = 0; i < copies; i++)
            SizedBox(width: 63, child: CardImage(key: ValueKey((width, i)), card: ref, cacheWidth: width)),
        ]),
      ),
    );
    await tester.pumpWidget(image(126));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.pumpWidget(image(null));
    // The page's picture is built a frame before the flying one, which found
    // it "in memory" while it was still being decoded (phone, 0.37.6).
    await tester.pumpWidget(image(null, 2));
    for (var i = 0; i < 120; i++) {
      final card = find.byType(CardImage).at(i % 2);
      final drawn = [
        for (final e in find.descendant(of: card, matching: find.byType(RawImage)).evaluate())
          if ((e.widget as RawImage).image != null)
            [
              for (final f in find.ancestor(of: find.byWidget(e.widget), matching: find.descendant(of: find.byType(CardImage), matching: find.byType(FadeTransition))).evaluate())
                (f.widget as FadeTransition).opacity.value,
            ].fold(1.0, (a, b) => a * b),
      ];
      expect(drawn.any((o) => o > 0.95), isTrue, reason: 'frame $i: $drawn');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
      await tester.pump(const Duration(milliseconds: 16));
    }
  });

  // User, 0.19.1: pictures fading in one by one still looked like cards
  // jumping in; the whole gallery waits for its first pictures, then fades in.
  double groupOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.descendant(of: find.byType(RevealGroup), matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;

  Widget group(ImageStore store) => ProviderScope(
    overrides: [imageStoreProvider.overrideWithValue(store)],
    child: MaterialApp(
      home: RevealGroup(
        child: Row(
          children: [
            for (final id in ['sv1-1', 'sv1-2'])
              SizedBox(width: 63, child: CardImage(card: testCard(id: id).ref)),
          ],
        ),
      ),
    ),
  );

  testWidgets('a gallery stays hidden while its pictures load, at most RevealGroup.wait', (tester) async {
    await tester.pumpWidget(group(_SlowStore()));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(groupOpacity(tester), RevealGroup.waitingOpacity);
    await tester.pump(RevealGroup.wait);
    await tester.pump();
    expect(groupOpacity(tester), 1);
  });

  // User, 0.37.12: the page slides in as a snapshot, so a gallery revealed
  // meanwhile popped in at the end.
  testWidgets('a gallery ready while its page slides in fades in once that has opened', (tester) async {
    final store = _GatedStore();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ProviderScope(
      overrides: [imageStoreProvider.overrideWithValue(store)],
      child: MaterialApp(navigatorKey: nav, home: const SizedBox()),
    ));
    final route = CardRoute<void>(
      builder: (_) => RevealGroup(child: SizedBox(width: 63, child: CardImage(card: testCard(id: 'zz6-1').ref))),
    );
    unawaited(nav.currentState!.push(route));
    double seen() => tester
        .widget<FadeTransition>(find.descendant(of: find.byType(RevealGroup), matching: find.byType(FadeTransition)).first)
        .opacity
        .value;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    store.gate.complete((file: null, none: true));
    var frames = 0;
    while (route.animation!.value < 1) {
      await tester.pump(const Duration(milliseconds: 16));
      if (route.animation!.value < 1) expect(seen(), RevealGroup.waitingOpacity, reason: 'frame ${frames++}');
    }
    expect(frames, greaterThan(5));
    final fade = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      fade.add(seen());
    }
    expect(fade.where((o) => o > 0.1 && o < 0.9).length, greaterThan(10), reason: 'fades: $fade');
    expect(fade.last, 1);
  });

  // User, 0.19.3: placeholders popped in while scrolling, pictures faded.
  testWidgets('a placeholder that comes after a wait fades in; known at once next time', (tester) async {
    final card = testCard(id: 'zz9-1').ref;
    Widget image() => ProviderScope(
      overrides: [imageStoreProvider.overrideWithValue(_OwnPhotoLess())],
      child: MaterialApp(home: Center(child: SizedBox(width: 63, child: CardImage(key: UniqueKey(), card: card)))),
    );
    double opacity() => tester
        .widget<AnimatedOpacity>(find.ancestor(of: find.byType(CardPlaceholder), matching: find.byType(AnimatedOpacity)).first)
        .opacity;

    await tester.pumpWidget(image());
    await tester.pump();
    expect(opacity(), 0, reason: 'arrived after the loading frame: starts hidden');
    await tester.pump();
    await tester.pump(CardImage.fadeIn);
    expect(opacity(), 1);
    // Scrolled away and back: no picture is known now, drawn at once.
    await tester.pumpWidget(image());
    await tester.pump();
    expect(opacity(), 1);
  });

  // User, 0.19.4: after the first view, placeholders (known at once)
  // appeared before the pictures beside them. Cards built together wait.
  testWidgets('cards built together after the first view appear together', (tester) async {
    final store = _MixedStore();
    final shown = ValueNotifier(1);
    await tester.pumpWidget(ProviderScope(
      overrides: [imageStoreProvider.overrideWithValue(store)],
      child: MaterialApp(
        home: RevealGroup(
          child: ValueListenableBuilder<int>(
            valueListenable: shown,
            builder: (_, n, _) => Row(
              children: [
                for (final id in ['sv1-1', 'sv1-2', 'sv1-3'].take(n))
                  SizedBox(width: 63, child: CardImage(card: testCard(id: id).ref)),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump(RevealGroup.fadeIn);
    // A "row" scrolls in: sv1-2 has no picture (known at once), sv1-3's is slow.
    shown.value = 3;
    await tester.pump();
    await tester.pump();
    double cardOpacity(String id) => tester
        .widget<AnimatedOpacity>(find.descendant(
          of: find.byWidgetPredicate((w) => w is CardImage && w.card.cardId == id),
          matching: find.byType(AnimatedOpacity),
        ).first)
        .opacity;
    expect(cardOpacity('sv1-2'), RevealGroup.waitingOpacity, reason: 'waits for sv1-3');
    expect(cardOpacity('sv1-3'), RevealGroup.waitingOpacity);
    store.slow.complete((file: null, none: true));
    await tester.pump();
    await tester.pump();
    expect(cardOpacity('sv1-2'), 1);
    expect(cardOpacity('sv1-3'), 1);
  });

  // User, 0.19.7: a tile rebuilt after its card page closed flashed: the
  // in-memory check asked the cache with the provider, not its key.
  test('decodedInMemory finds a resized picture by the key Image.file uses', () async {
    final file = File('${Directory.systemTemp.createTempSync('mem').path}/a.img')..writeAsBytesSync([0]);
    expect(decodedInMemory(file, 260), isFalse);
    final provider = ResizeImage.resizeIfNeeded(260, null, FileImage(file));
    final key = await provider.obtainKey(ImageConfiguration.empty);
    final cache = PaintingBinding.instance.imageCache;
    addTearDown(cache.clear);
    cache.putIfAbsent(key, () => _Never());
    expect(decodedInMemory(file, 260), isFalse, reason: 'still being decoded: draws nothing yet');
    cache.clear();
    cache.clearLiveImages();
    final image = await createTestImage(width: 1, height: 1);
    cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image))));
    expect(decodedInMemory(file, 260), isTrue);
    expect(decodedInMemory(file, 120), isFalse, reason: 'another size is another picture');
  });

  // User, 0.39.1: List's sizes and 9 ↔ 12 pockets flickered the first time, and
  // again after another app was open: Android had the memory cache emptied.
  testWidgets('another decode size: the old picture stays until the new one is decoded', (tester) async {
    final file = File('${Directory.systemTemp.createTempSync('sizes').path}/a.img')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 63, height: 88)));
    addTearDown(PaintingBinding.instance.imageCache.clear);
    Widget at(int width) => ProviderScope(
      overrides: [
        imageStoreProvider.overrideWithValue(_FileStore(file)),
        initialOwnPhotosProvider.overrideWithValue(const {}),
      ],
      child: MaterialApp(home: Center(child: SizedBox(width: 63, child: CardImage(card: testCard().ref, cacheWidth: width)))),
    );
    Future<void> decode() async {
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    void drawn(String when) {
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull, reason: when);
      for (final o in tester.widgetList<FadeTransition>(find.ancestor(of: find.byType(RawImage), matching: find.byType(FadeTransition)))) {
        expect(o.opacity.value, 1, reason: when);
      }
    }

    await tester.pumpWidget(at(20));
    await decode();
    drawn('first size');
    for (final (width, step) in [(30, 'never decoded at this size'), (20, 'back, the cache emptied')]) {
      if (width == 20) PaintingBinding.instance.handleMemoryPressure();
      await tester.pumpWidget(at(width));
      drawn(step);
      await tester.pump(const Duration(milliseconds: 16));
      drawn(step);
      await decode();
      drawn('$step, decoded');
      expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, width, reason: 'and then the new one');
    }
  });

  testWidgets('a gallery whose pictures are drawn appears at once', (tester) async {
    await tester.pumpWidget(group(_OwnPhotoLess()));
    await tester.pump();
    await tester.pump();
    expect(groupOpacity(tester), 1, reason: 'placeholders are drawn in the first frame');
  });
}

/// Every card answers "no picture" at once: placeholders, drawn immediately.
class _OwnPhotoLess extends _SlowStore {
  @override
  Future<Picture> picture(CardRef ref) => Future.value((file: null, none: true));
}

/// sv1-3's answer waits for [slow]; every other card has no picture at once.
class _MixedStore extends _SlowStore {
  final slow = Completer<Picture>();

  @override
  Future<Picture> picture(CardRef ref) =>
      ref.cardId == 'sv1-3' ? slow.future : Future.value((file: null, none: true));
}

/// An image that never finishes loading: enough to sit in the cache.
class _Never extends ImageStreamCompleter {}
