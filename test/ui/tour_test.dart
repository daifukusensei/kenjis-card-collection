import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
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
import 'package:kenjis_card_collection/data/search_sort.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/prices/price_providers.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/scan/card_matcher.dart';
import 'package:kenjis_card_collection/scan/ocr_page.dart';
import 'package:kenjis_card_collection/scan/scan_parser.dart';
import 'package:kenjis_card_collection/scan/scan_service.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/ui/gallery/card_tile.dart';
import 'package:kenjis_card_collection/ui/gallery/card_viewer.dart';
import 'package:kenjis_card_collection/ui/search_screen.dart';
import 'package:kenjis_card_collection/ui/settings_screen.dart';
import 'package:kenjis_card_collection/ui/tour/tour.dart';
import 'package:kenjis_card_collection/ui/widgets/card_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

/// The first-run tour, on the whole app.
void main() {
  setUpAll(() async {
    // The phone's font: the test font's square letters fill twice the room.
    final fonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    final roboto = FontLoader('Roboto');
    for (final weight in ['Regular', 'Medium']) {
      roboto.addFont(Future.value(ByteData.sublistView(File('$fonts/Roboto-$weight.ttf').readAsBytesSync())));
    }
    await roboto.load();
  });

  late Database db;
  late CollectionRepository repo;
  late SettingsRepository settings;
  final furret = testCard();

  setUp(() async {
    SearchScreen.lastTab = SearchScreen.allCardsTab;
    SearchScreen.lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    settings = SettingsRepository(db);
  });
  tearDown(() => db.close());

  /// The card's picture is on the phone already.
  Directory pictures() {
    final dir = Directory.systemTemp.createTempSync('tour_images');
    File('assets/icon/app_icon.png').copySync('${dir.path}/en_${furret.ref.cardId}.img');
    return dir;
  }

  // Not pumpAndSettle: the picture isn't decoded in fake time, so its spinner
  // turns on.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester tester, {Tour? tour = const Tour(), Size size = const Size(1080, 2400), double text = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.625;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          collectionRepositoryProvider.overrideWithValue(repo),
          settingsRepositoryProvider.overrideWithValue(settings),
          catalogProvider.overrideWithValue(FakeCatalog([furret])),
          exchangeRateSourceProvider.overrideWithValue(FakeRates()),
          initialTourProvider.overrideWithValue(tour),
          imageStoreProvider.overrideWithValue(
            ImageStore(
              directory: pictures(),
              client: MockClient((_) async => http.Response('', 404)),
              catalog: FakeCatalog(const []),
              misses: repo,
            ),
          ),
        ],
        child: const CardTrackerApp(),
      ),
    );
    await settle(tester);
  }

  Tour? tour(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(CardTrackerApp)), listen: false).read(tourProvider);

  /// The tip shown, by its title; the only one, whole on the screen.
  void expectTip(WidgetTester tester, String title) {
    final tip = find.byKey(const ValueKey('tour-tip'));
    expect(tip, findsOneWidget, reason: title);
    expect(find.descendant(of: tip, matching: find.text(title)), findsOneWidget, reason: title);
    final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    final rect = tester.getRect(tip);
    expect(screen.contains(rect.topLeft) && screen.contains(rect.bottomRight - const Offset(1, 1)), isTrue, reason: '$title $rect');
  }

  void expectNoTip() => expect(find.byKey(const ValueKey('tour-tip')), findsNothing);

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await settle(tester);
  }

  Future<void> makeCollection(WidgetTester tester) async {
    await tap(tester, find.text('New collection'));
    expectNoTip(); // The dialog explains itself.
    await tester.enterText(find.byType(TextField), 'Binder');
    await tap(tester, find.text('Create'));
  }

  Future<void> findFurret(WidgetTester tester, {bool tour = true}) async {
    await tap(tester, find.text('Find'));
    if (tour) expectTip(tester, 'Type the card’s name');
    await tester.enterText(find.byType(TextField), 'furr');
    await tester.pump(SearchScreen.typingPause);
    await settle(tester);
    expectNoTip();
    await tap(tester, find.byType(CardImage).first);
  }

  final add = find.byKey(const ValueKey('bar-add'));
  final addInDialog = find.descendant(of: find.byType(AlertDialog), matching: find.text('Add'));

  Future<void> goBack(WidgetTester tester) async {
    for (var i = 0; i < 4 && find.byTooltip('Display options').evaluate().isEmpty; i++) {
      final close = find.byType(CloseButton).hitTestable();
      await tap(tester, close.evaluate().isNotEmpty ? close : find.byType(BackButton).hitTestable());
    }
  }

  testWidgets('both parts with Find: every tip in turn, on the real app', (tester) async {
    await start(tester);
    expectTip(tester, 'Start with a collection');
    await makeCollection(tester);
    expectTip(tester, 'Open your collection');
    await tap(tester, find.text('Binder'));
    expectTip(tester, 'Add your first card');
    await findFurret(tester);
    expectTip(tester, 'Take a closer look');
    expect(find.text('5 of 7'), findsOneWidget);
    await tap(tester, find.byType(CardImage).hitTestable().first);
    expect(find.byType(PictureViewer), findsOneWidget);
    expectNoTip();
    await tap(tester, find.byType(CloseButton).hitTestable());
    expectTip(tester, 'Check the card, then add it');
    await tap(tester, add);
    expectNoTip();
    await tap(tester, addInDialog);
    expectTip(tester, 'It’s in your collection');
    await tester.pump(const Duration(seconds: 5)); // The message goes.
    await tester.tap(add, warnIfMissed: false); // No second card.
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await goBack(tester);
    expectTip(tester, 'Your first card!');

    await tap(tester, find.text('Show me'));
    expectTip(tester, 'Make it yours');
    await tap(tester, find.byTooltip('Display options'));
    expectTip(tester, 'Try a view');
    await tap(tester, find.byIcon(Icons.menu_book));
    expectNoTip();
    await tester.tapAt(const Offset(200, 120)); // Beside the sheet.
    await settle(tester);
    expectTip(tester, 'Touch and hold a card');

    // A tap would open the card: ignored here.
    await tap(tester, find.byType(CardTile));
    expectTip(tester, 'Touch and hold a card');
    await tester.longPress(find.byType(CardTile));
    await settle(tester);
    expectTip(tester, 'Move, copy or remove');
    // Only told: the card stays.
    await tester.tap(find.byKey(const ValueKey('select-remove')), warnIfMissed: false);
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);
    expect((await repo.allCards()).length, 1);
    await tap(tester, find.text('Done'));
    expect(find.text('1 selected'), findsNothing);
    expectTip(tester, 'You’re all set');
    await tap(tester, find.text('OK'));
    expectNoTip();
    expect(await settings.loadTour(), 'done');
    expect((await repo.collections()).single.view, GalleryView.binder);
  });

  testWidgets('taps that lead away are ignored; Skip frees them', (tester) async {
    await start(tester);
    for (final f in [find.byTooltip('Settings'), find.text('Find'), find.text('Scan')]) {
      await tester.tap(f, warnIfMissed: false);
      await settle(tester);
      expectTip(tester, 'Start with a collection');
    }
    await makeCollection(tester);
    await tester.tap(find.byType(PopupMenuButton<String>), warnIfMissed: false);
    await settle(tester);
    expect(find.text('Rename'), findsNothing);
    await tap(tester, find.text('Skip tour'));
    expectNoTip();
    expect(await settings.loadTour(), 'done');
    await tap(tester, find.byTooltip('Settings'));
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('Back returns to the step of the page it opens', (tester) async {
    await start(tester);
    await makeCollection(tester);
    await tap(tester, find.text('Binder'));
    await tap(tester, find.text('Find'));
    expectTip(tester, 'Type the card’s name');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expectTip(tester, 'Add your first card');
    await tap(tester, find.byType(BackButton)); // The arrow is Back too.
    expectTip(tester, 'Open your collection');
  });

  testWidgets('closed after its first collection, the app goes on with the tour', (tester) async {
    await start(tester);
    await makeCollection(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    final saved = await tester.runAsync(settings.loadTour);
    await start(tester, tour: Tour.atLaunch(saved, noCollections: false));
    expectTip(tester, 'Open your collection');
  });

  testWidgets('Add goes to the collection the tour is in, no other or new one', (tester) async {
    await repo.createCollection('Binder');
    await repo.createCollection('Album');
    await start(tester);
    await tap(tester, find.text('Binder'));
    await findFurret(tester);
    await tap(tester, add);
    final to = find.byKey(const ValueKey('add-to'));
    expect(find.descendant(of: to, matching: find.text('Binder')).hitTestable(), findsOneWidget);
    await tap(tester, to);
    expect(find.text('New collection…').hitTestable(), findsNothing);
    await tap(tester, addInDialog);
    await goBack(tester);
    expectTip(tester, 'Your first card!');
    await tap(tester, find.text('Done'));
    // The tour over, To can be changed again.
    await findFurret(tester, tour: false);
    await tap(tester, add);
    await tap(tester, to);
    expect(find.text('New collection…').hitTestable(), findsOneWidget);
  });

  testWidgets('Add without looking at the picture; Undo asks for a card again', (tester) async {
    await start(tester);
    await makeCollection(tester);
    await tap(tester, find.text('Binder'));
    await findFurret(tester);
    expectTip(tester, 'Take a closer look');
    await tap(tester, add);
    await tap(tester, find.text('Cancel'));
    expectTip(tester, 'Check the card, then add it');
    await tap(tester, add);
    await tap(tester, addInDialog);
    expectTip(tester, 'It’s in your collection');
    await tap(tester, find.text('Undo'));
    expect(tour(tester)!.added, isFalse);
    await goBack(tester);
    expectTip(tester, 'Add your first card');
  });

  testWidgets('repeated from Settings with cards there: starts at Open, only Skip beside adding a card', (tester) async {
    final id = await repo.createCollection('Binder');
    await repo.addCard(id, furret, CardVariant.normal);
    await start(tester, tour: null);
    expectNoTip();
    await tap(tester, find.byTooltip('Settings'));
    await tester.scrollUntilVisible(find.text('Repeat tour'), 200);
    await tap(tester, find.text('Repeat tour'));
    expectTip(tester, 'Open your collection');
    expect(find.text('1 of 6'), findsOneWidget);
    await tap(tester, find.text('Binder'));
    expectTip(tester, 'Add a card');
    final buttons = find.descendant(of: find.byKey(const ValueKey('tour-tip')), matching: find.byType(TextButton));
    expect(buttons, findsOneWidget);
    expect(find.descendant(of: buttons, matching: find.text('Skip tour')), findsOneWidget);
    await findFurret(tester);
    await tap(tester, add);
    await tap(tester, addInDialog);
    await goBack(tester);
    expectTip(tester, 'There it is!');
    await tap(tester, find.text('Show me'));
    expectTip(tester, 'Make it yours');
  });

  // One test for the camera: its closing is a static future.
  testWidgets('Scan: the camera, no match, a match, back', (tester) async {
    final real = CameraPlatform.instance;
    CameraPlatform.instance = _FakeCamera();
    addTearDown(() => CameraPlatform.instance = real);
    final scans = _FakeScans([const [], [ScanMatch(furret, 1, const [])]]);
    final id = await repo.createCollection('Binder');
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          collectionRepositoryProvider.overrideWithValue(repo),
          settingsRepositoryProvider.overrideWithValue(settings),
          catalogProvider.overrideWithValue(FakeCatalog([furret])),
          exchangeRateSourceProvider.overrideWithValue(FakeRates()),
          initialTourProvider.overrideWithValue(const Tour()),
          scanServiceProvider.overrideWithValue(scans),
          imageStoreProvider.overrideWithValue(
            ImageStore(
              directory: Directory.systemTemp.createTempSync('tour_images'),
              client: MockClient((_) async => http.Response('', 500)),
              catalog: FakeCatalog(const [])..imageBases[furret.ref.key] = http.ClientException('offline'),
              misses: repo,
            ),
          ),
        ],
        child: const CardTrackerApp(),
      ),
    );
    Future<void> wait() async {
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await wait();
    await tester.tap(find.text('Binder'));
    await wait();
    await tester.tap(find.text('Scan'));
    await wait();
    expectTip(tester, 'Take a photo of the card');
    await tester.tap(find.byTooltip('Take photo'));
    await wait();
    expectTip(tester, 'No match this time');
    await tester.tap(find.text('Scan again'));
    await wait();
    expectTip(tester, 'Take a photo of the card');
    await tester.tap(find.byTooltip('Take photo'));
    await wait();
    expect(find.text('Is this your card?'), findsOneWidget);
    expectTip(tester, 'Take a closer look');
    await tester.tap(find.byKey(const ValueKey('scan-add')));
    await wait();
    await tester.tap(addInDialog);
    await wait();
    expectTip(tester, 'It’s in your collection');
    expect((await repo.cards(id)).length, 1);
    // No second scan: _FakeScans has no answer left for one.
    await tester.tap(find.byTooltip('Take photo'), warnIfMissed: false);
    await wait();
    expectTip(tester, 'It’s in your collection');
    await tester.tap(find.byType(BackButton).hitTestable());
    await wait();
    expectTip(tester, 'Your first card!');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  for (final (name, size, text) in const [
    ('landscape', Size(2400, 1080), 1.0),
    ('large text', Size(1080, 2400), 1.5),
  ]) {
    testWidgets('tips stay on screen and off what they point at: $name', (tester) async {
      await start(tester, size: size, text: text);
      void clear(String title, Finder target) {
        expectTip(tester, title);
        final tip = tester.getRect(find.byKey(const ValueKey('tour-tip')));
        final at = tester.getRect(target.first);
        expect(tip.overlaps(at), isFalse, reason: '$title over its target, $name: $tip $at');
      }

      clear('Start with a collection', find.widgetWithText(FilledButton, 'New collection'));
      await makeCollection(tester);
      clear('Open your collection', find.text('Binder'));
      await tap(tester, find.text('Binder'));
      clear('Add your first card', find.widgetWithText(FilledButton, 'Find'));
      await findFurret(tester);
      clear('Take a closer look', find.byType(CardImage));
      await tap(tester, add);
      await tester.ensureVisible(addInDialog);
      await tap(tester, addInDialog);
      expectTip(tester, 'It’s in your collection');
      await goBack(tester);
      clear('Your first card!', find.byType(CardTile));
      await tap(tester, find.text('Show me'));
      clear('Make it yours', find.byTooltip('Display options'));
      await tap(tester, find.byTooltip('Display options'));
      clear('Try a view', find.byIcon(Icons.menu_book));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }

  test('at launch: only on a phone without collections, else where it was left', () {
    expect(Tour.atLaunch(null, noCollections: true)?.phase, TourPhase.add);
    expect(Tour.atLaunch(null, noCollections: false), isNull);
    expect(Tour.atLaunch(Tour.encode(null), noCollections: true), isNull);
    const left = Tour(phase: TourPhase.select, repeat: true, looked: true, added: true, sheet: true);
    final back = Tour.atLaunch(Tour.encode(left), noCollections: false)!;
    expect(Tour.encode(back), Tour.encode(left));
    expect((back.phase, back.repeat, back.looked, back.added, back.sheet), (TourPhase.select, true, true, true, true));
  });

  test('saved beside the settings, which neither back it up nor reset it', () async {
    await settings.saveTour('add,looked');
    await settings.save(const AppSettings(offerUndo: false));
    expect(await settings.loadTour(), 'add,looked');
    expect((await settings.load()).toMap().keys, isNot(contains('tour')));
  });
}

class _FakeScans implements ScanService {
  _FakeScans(this.answers);

  final List<List<ScanMatch>> answers;

  @override
  Future<void> warmUp() async {}

  @override
  Future<ScanOutcome> scan(String path, {List<Offset>? corners}) async => ScanOutcome(
    File('test/fixtures/scan_photo.jpg').absolute.path,
    const OcrPage([]),
    const ScanClues(language: CardLanguage.en, number: '136', total: 189, name: 'Furret'),
    answers.removeAt(0),
  );

  @override
  Future<ScanOutcome> lookUpAgain(ScanOutcome earlier) async => earlier;
}

class _FakeCamera extends CameraPlatform {
  @override
  Future<List<CameraDescription>> availableCameras() async =>
      const [CameraDescription(name: 'back', lensDirection: CameraLensDirection.back, sensorOrientation: 90)];

  @override
  Future<int> createCameraWithSettings(CameraDescription description, MediaSettings settings) async => 1;

  @override
  Future<void> initializeCamera(int id, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) =>
      Stream.value(const CameraInitializedEvent(1, 1920, 1080, ExposureMode.auto, true, FocusMode.auto, true));

  @override
  Stream<CameraErrorEvent> onCameraError(int id) => StreamController<CameraErrorEvent>.broadcast().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>.broadcast().stream;

  @override
  Future<void> setFlashMode(int id, FlashMode mode) async {}

  @override
  Future<XFile> takePicture(int id) async => XFile('test/fixtures/scan_photo.jpg');

  @override
  Future<void> dispose(int id) async {}

  @override
  Widget buildPreview(int id) => const ColoredBox(color: Colors.brown);
}
