import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/app_info.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';
import 'package:kenjis_card_collection/images/own_photos.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/settings/backup_files.dart';
import 'package:kenjis_card_collection/ui/home_screen.dart';
import 'package:kenjis_card_collection/ui/settings_screen.dart';
import 'package:kenjis_card_collection/ui/widgets/error_view.dart';
import 'package:kenjis_card_collection/ui/widgets/messages.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

class FakeBackupFiles implements BackupFiles {
  String? saved, shared, toPick;
  @override
  Future<bool> save(String fileName, String json) async {
    saved = json;
    return true;
  }

  @override
  Future<void> share(String fileName, String json) async => shared = json;
  @override
  Future<String?> pick() async => toPick;
}

void main() {
  late Database db;
  late CollectionRepository repo;
  late SettingsRepository settingsRepo;
  late FakeBackupFiles files;

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
    settingsRepo = SettingsRepository(db);
    files = FakeBackupFiles();
  });
  tearDown(() => db.close());

  Future<void> pumpApp(WidgetTester tester, {List<Override> extra = const []}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final noNetwork = MockClient((_) async => http.Response('', 404));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        initialSettingsProvider.overrideWithValue(await settingsRepo.load()),
        backupFilesProvider.overrideWithValue(files),
        catalogProvider.overrideWithValue(FakeCatalog([testCard()])),
        imageStoreProvider.overrideWithValue(ImageStore(
          directory: Directory.systemTemp.createTempSync('settings_images'),
          client: noNetwork,
          catalog: FakeCatalog(const []),
          misses: repo,
        )),
        ...extra,
      ],
      child: const CardTrackerApp(),
    ));
    await tester.pumpAndSettle();
  }

  /// Settings rows below the fold (Backup sits under Prices).
  Future<void> tapListed(WidgetTester tester, String label) async {
    await tester.pump(messageDuration); // the last message goes away
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(label), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
  }

  /// Back up …, then where it goes.
  Future<void> backUp(WidgetTester tester, String row, {bool share = false}) async {
    await tapListed(tester, row);
    await tester.pumpAndSettle();
    await tester.tap(find.text(share ? 'Share to Drive, email, another app…' : 'Save to device'));
    await tester.pumpAndSettle();
  }

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
  }

  testWidgets('settings persist and apply: default view', (tester) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tester.tap(find.byType(DropdownButton<GalleryView>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Binder').last);
    await tester.pumpAndSettle();
    final saved = await settingsRepo.load();
    expect(saved.defaultView, GalleryView.binder);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Tap New collection to create one.'), findsOneWidget);
    expect(find.text('Create one'), findsNothing);
    await tester.tap(find.text('New collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect((await repo.collections()).single.view, GalleryView.binder);

    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    // An empty collection points to the bar's buttons (0.44.0).
    expect(find.text('Tap Find or Scan to add cards.'), findsOneWidget);
    expect(find.text('Scan with camera'), findsNothing);
    await tester.tap(find.byTooltip('Find & add cards'));
    await tester.pumpAndSettle();
    expect(find.text('Find cards you own, or those on TCGdex to add to a collection'), findsOneWidget);
  });

  testWidgets('About in Settings shows the full name, version and icon', (tester) async {
    await pumpApp(tester);
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, "Kenji's Card Collection");
    await openSettings(tester);
    await tapListed(tester, 'About');
    await tester.pumpAndSettle();
    expect(find.byType(AboutDialog), findsOneWidget);
    Finder inDialog(Finder f) => find.descendant(of: find.byType(AboutDialog), matching: f);
    expect(inDialog(find.text(appName)), findsOneWidget);
    expect(inDialog(find.text('Version $appVersion')), findsOneWidget);
    expect(inDialog(find.text('12/2026, by daifuku')), findsOneWidget);
    expect(inDialog(find.text("Built to track every card in Kenji's Pokémon collection. Unofficial fan project.")), findsOneWidget);
    expect(inDialog(find.textContaining('Prices from Cardmarket')), findsOneWidget);
    expect(inDialog(find.textContaining('European Central Bank')), findsOneWidget);
    expect(inDialog(find.textContaining('Not affiliated with, endorsed by or sponsored by Nintendo')), findsOneWidget);
    expect(inDialog(find.textContaining('MIT license')), findsOneWidget);
    final icon = tester.widget<Image>(find.descendant(of: find.byType(AboutDialog), matching: find.byType(Image)));
    expect((icon.image as AssetImage).assetName, 'assets/icon/app_icon.png');
    expect(find.text('View licenses'), findsOneWidget);
  });

  test('appVersion matches pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line, startsWith('version: $appVersion+'));
  });

  testWidgets('themed icon keeps its symbol as a hole (0.7.4 shipped a blank card)', (tester) async {
    await tester.runAsync(() async {
      final png = File('android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_monochrome.png').readAsBytesSync();
      final image = (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
      final rgba = (await image.toByteData())!;
      int alphaAt(double x, double y) =>
          rgba.getUint8(((y * 4).round() * image.width + (x * 4).round()) * 4 + 3); // dp, 4 px each
      expect(alphaAt(54, 58), lessThan(40), reason: 'the flame is cut out');
      expect(alphaAt(46, 40), greaterThan(215), reason: 'the card around it is solid');
      expect(alphaAt(5, 5), 0, reason: 'nothing outside the artwork');
    });
  });

  test('launcher label is the full name', () {
    expect(File('android/app/src/main/res/values/strings.xml').readAsStringSync(),
        contains(r'''<string name="app_name">Kenji\'s Card Collection</string>'''));
    expect(File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        contains('android:label="@string/app_name"'));
  });

  testWidgets('"Confirm before removing" is off by default and persists', (tester) async {
    await pumpApp(tester);
    await openSettings(tester);
    expect(find.text('Cards and Collections'), findsOneWidget);
    final tile = find.widgetWithText(SwitchListTile, 'Confirm before removing');
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect((await settingsRepo.load()).confirmRemove, isTrue);
  });

  Future<void> tapRemove(WidgetTester tester, String name) async {
    await tester.tap(find.descendant(
      of: find.widgetWithText(ListTile, name),
      matching: find.byType(PopupMenuButton<String>),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
  }

  testWidgets('removing a collection: at once by default, Undo brings it back', (tester) async {
    final a = await repo.createCollection('Binder');
    await repo.addCard(a, testCard(), CardVariant.normal, quantity: 2);
    await repo.createCollection('Trades');
    await pumpApp(tester);
    await tapRemove(tester, 'Binder');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Removed Binder'), findsOneWidget);
    expect((await repo.collections()).map((c) => c.name), ['Trades']);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((await repo.collections()).map((c) => c.name), ['Binder', 'Trades']);
    expect((await repo.cards(a)).single.quantity, 2);
    expect(find.widgetWithText(ListTile, 'Binder'), findsOneWidget);
  });

  testWidgets('a backup carries own photos and a restore brings them back', (tester) async {
    final id = await repo.createCollection('Binder');
    await repo.addCard(id, testCard(), CardVariant.normal);
    final store = OwnPhotoStore(Directory.systemTemp.createTempSync('own_backup'));
    addTearDown(() => store.directory.deleteSync(recursive: true));
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 7]);
    const key = 'en:swsh3-136';
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await pumpApp(tester, extra: [ownPhotoStoreProvider.overrideWithValue(store)]);
    final container = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
    await tester.runAsync(() => container.read(ownPhotosProvider.notifier).save(key, jpeg));
    await openSettings(tester);
    await backUp(tester, 'Back up collections');
    await settle();
    expect((jsonDecode(files.saved!) as Map)['photos'], {key: base64Encode(jpeg)});

    await tester.runAsync(() => container.read(ownPhotosProvider.notifier).remove(key));
    expect(container.read(ownPhotosProvider), isEmpty);
    files.toPick = files.saved;
    await tapListed(tester, 'Restore collections');
    await settle();
    await tester.tap(find.text('Restore'));
    await settle();
    expect(container.read(ownPhotosProvider)[key]!.readAsBytesSync(), jpeg);
    expect(find.text('Restored Binder'), findsOneWidget);
    await tester.pump(messageDuration);
    await tester.pumpAndSettle();
  });

  test('one confirm for adding and moving, one Undo for all; sections fold (0.38.0)', () {
    const s = AppSettings(confirmAddMove: true, offerUndo: false, collapsedSections: {'about', 'price'}, hiddenSections: {'text'});
    final back = AppSettings.fromMap(s.toMap());
    expect((back.confirmAddMove, back.confirmRemove, back.offerUndo), (true, false, false));
    expect(back.collapsedSections, {'about', 'price'});
    expect(back.hiddenSections, {'text'});
    expect(AppSettings.fromMap(const {}).hiddenSections, isEmpty, reason: 'all shown by default');
    expect(AppSettings.fromMap(const {}).collapsedSections, isEmpty, reason: 'all open by default');
    expect((AppSettings.fromMap(const {}).confirmAddMove, AppSettings.fromMap(const {}).offerUndo), (false, true));
  });

  test('settings from before 0.38.0: asks if either did, Undo off only if all three were', () {
    bool asks(Map<String, String> m) => AppSettings.fromMap(m).confirmAddMove;
    expect(asks(const {'confirmAdd': 'true', 'confirmMove': 'false'}), isTrue);
    expect(asks(const {'confirmAdd': 'false', 'confirmMove': 'true'}), isTrue);
    expect(asks(const {'confirmAdd': 'false', 'confirmMove': 'false'}), isFalse);
    bool undo(Map<String, String> m) => AppSettings.fromMap(m).offerUndo;
    expect(undo(const {'undoAdd': 'false', 'undoMove': 'false', 'offerUndo': 'false'}), isFalse);
    expect(undo(const {'undoAdd': 'false', 'undoMove': 'true', 'offerUndo': 'false'}), isTrue);
  });

  test('the old rows left in the database do not bring the old choice back', () async {
    for (final k in ['confirmAdd', 'confirmMove']) {
      await db.insert('settings', {'key': k, 'value': 'true'});
    }
    for (final k in ['undoAdd', 'undoMove', 'offerUndo']) {
      await db.insert('settings', {'key': k, 'value': 'false'});
    }
    final old = await settingsRepo.load();
    expect((old.confirmAddMove, old.offerUndo), (true, false));
    await settingsRepo.save(old.copyWith(confirmAddMove: false, offerUndo: true));
    final now = await settingsRepo.load();
    expect((now.confirmAddMove, now.offerUndo), (false, true));
  });

  testWidgets('Settings has two confirms and one Undo (0.38.0)', (tester) async {
    await pumpApp(tester);
    await openSettings(tester);
    expect(find.byType(SwitchListTile), findsNWidgets(3));
    final tile = find.widgetWithText(SwitchListTile, 'Confirm before adding or moving');
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect((await settingsRepo.load()).confirmAddMove, isTrue);
    expect((await settingsRepo.load()).confirmRemove, isFalse, reason: 'separate');
  });

  testWidgets('app settings have a backup of their own (0.38.0)', (tester) async {
    await repo.createCollection('Binder');
    await settingsRepo.save(const AppSettings(defaultView: GalleryView.binder, sectionOrder: ['about', 'price'], hiddenSections: {'text'}));
    await pumpApp(tester);
    await openSettings(tester);
    await backUp(tester, 'Back up app settings');
    expect(find.textContaining('Saved Kenjis-Card-Collection-settings-backup-'), findsOneWidget);
    expect((jsonDecode(files.saved!) as Map).containsKey('collections'), isFalse);

    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)));
    await container.read(settingsProvider.notifier).update(const AppSettings());
    files.toPick = files.saved;
    for (final button in ['Cancel', 'Restore']) {
      await tapListed(tester, 'Restore app settings');
      await tester.pumpAndSettle();
      expect(find.text('Your app settings will be overwritten from the backup.'), findsOneWidget);
      expect((await settingsRepo.load()).defaultView, GalleryView.grid);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }
    expect(find.text('Restored app settings'), findsOneWidget);
    final now = await settingsRepo.load();
    expect(now.defaultView, GalleryView.binder);
    expect(now.sectionOrder, ['about', 'price']);
    expect(now.hiddenSections, {'text'});
    expect((await repo.collections()).single.name, 'Binder');

    // Each Restore refuses the other's file.
    await tapListed(tester, 'Restore collections');
    await tester.pumpAndSettle();
    expect(find.text('This backup has app settings, no collections.'), findsOneWidget);
    files.toPick = jsonEncode(await repo.exportBackup());
    await tapListed(tester, 'Restore app settings');
    await tester.pumpAndSettle();
    expect(find.text('This backup has no app settings.'), findsOneWidget);
  });

  testWidgets('app settings restore from a whole backup of before 0.38.0', (tester) async {
    await repo.createCollection('Binder');
    files.toPick = jsonEncode({...await repo.exportBackup(), 'settings': {'defaultView': 'binder'}});
    await repo.createCollection('Later');
    await pumpApp(tester);
    await openSettings(tester);
    await tapListed(tester, 'Restore app settings');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect((await settingsRepo.load()).defaultView, GalleryView.binder);
    expect(await repo.collections(), hasLength(2), reason: 'collections left alone');
  });

  testWidgets('no collections: nothing to back up', (tester) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tapListed(tester, 'Back up collections');
    await tester.pumpAndSettle();
    expect(find.text('No collections to back up'), findsOneWidget);
    expect(find.byType(SimpleDialog), findsNothing);
  });

  testWidgets('with "Offer Undo" off, removing says nothing and is final', (tester) async {
    await repo.createCollection('Binder');
    await repo.createCollection('Trades');
    await pumpApp(tester);
    await openSettings(tester);
    final tile = find.widgetWithText(SwitchListTile, 'Offer Undo');
    expect(tester.widget<SwitchListTile>(tile).value, isTrue, reason: 'on by default');
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect((await settingsRepo.load()).offerUndo, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapRemove(tester, 'Binder');
    expect((await repo.collections()).map((c) => c.name), ['Trades']);
    expect(find.text('Removed Binder'), findsNothing);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('removing a collection asks first when the setting is on', (tester) async {
    await settingsRepo.save(const AppSettings(confirmRemove: true));
    final a = await repo.createCollection('Binder');
    await repo.addCard(a, testCard(), CardVariant.normal, quantity: 2);
    await pumpApp(tester);
    await tapRemove(tester, 'Binder');
    expect(find.text('Remove Binder?'), findsOneWidget);
    expect(tester.widget<AlertDialog>(find.byType(AlertDialog)).title, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await repo.collections(), hasLength(1));
    expect(find.text('Undo'), findsNothing);

    await tapRemove(tester, 'Binder');
    await tester.tap(find.widgetWithText(TextButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(await repo.collections(), isEmpty);
    expect(find.text('Undo'), findsOneWidget, reason: 'Undo is still offered');
  });

  testWidgets('save and share export the collection', (tester) async {
    final c = await repo.createCollection('My Binder');
    await repo.addCard(c, testCard(), CardVariant.normal, quantity: 2);
    await pumpApp(tester);
    await openSettings(tester);
    await backUp(tester, 'Back up collections');
    expect(find.textContaining('Saved Kenjis-Card-Collection-My-Binder-backup-'), findsOneWidget);
    final json = jsonDecode(files.saved!) as Map<String, Object?>;
    expect((json['collections'] as List).single['name'], 'My Binder');
    expect(json.containsKey('settings'), isFalse, reason: 'a backup of their own (0.38.0)');
    await backUp(tester, 'Back up collections', share: true);
    expect(files.shared, isNotNull);
  });

  testWidgets('restore replaces the collection of the same name, after asking', (tester) async {
    final c = await repo.createCollection('Binder');
    await repo.addCard(c, testCard(), CardVariant.normal);
    files.toPick = jsonEncode({...await repo.exportBackup(), 'settings': {'defaultView': 'binder'}});
    await repo.addCard(c, testCard(), CardVariant.reverse, quantity: 3);
    await repo.createCollection('Local only');
    await pumpApp(tester);
    await openSettings(tester);

    for (final button in ['Cancel', 'Restore']) {
      await tapListed(tester, 'Restore collections');
      await tester.pumpAndSettle();
      expect(find.text('Are you sure?'), findsOneWidget);
      expect(
        find.text('Any existing collection(s) of the same name(s) will be overwritten from the backup.'),
        findsOneWidget,
      );
      expect((await repo.collections()).first.totalCards, 4, reason: 'nothing changed before confirming');
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }
    expect(find.text('Restored Binder'), findsOneWidget);
    final cols = await repo.collections();
    expect(cols.map((c) => c.name), ['Binder', 'Local only']);
    expect(cols.first.totalCards, 1);
    expect((await settingsRepo.load()).defaultView, GalleryView.grid, reason: 'collections only, though the old file has settings (0.38.0)');
  });

  Future<void> untick(WidgetTester tester, String name) async {
    await tester.tap(find.widgetWithText(CheckboxListTile, name));
    await tester.pumpAndSettle();
  }

  testWidgets('back up some collections, restore the file into an empty app', (tester) async {
    for (final (name, id) in [('Binder', 'sv1-1'), ('Trades/2', 'sv1-2'), ('Japan', 'sv1-3')]) {
      await repo.addCard(await repo.createCollection(name), testCard(id: id, localId: '1'), CardVariant.normal);
    }
    await pumpApp(tester);
    await openSettings(tester);
    await backUp(tester, 'Back up collections');
    await tester.tap(find.text('All collections')); // none: nothing to save
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save')).onPressed, isNull);
    await tester.tap(find.text('All collections'));
    await tester.pumpAndSettle();
    await untick(tester, 'Binder');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    List<Object?> names(String json) =>
        [for (final c in (jsonDecode(json) as Map)['collections'] as List) (c as Map)['name']];
    expect(names(files.saved!), ['Trades/2', 'Japan']);

    // An empty app: the names can only come from the file.
    for (final c in await repo.collections()) {
      await repo.deleteCollection(c.id);
    }
    files.toPick = files.saved;
    await tapListed(tester, 'Restore collections');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    expect(find.widgetWithText(CheckboxListTile, 'Binder'), findsNothing);
    await untick(tester, 'Japan');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Are you sure?'), findsOneWidget, reason: 'same question with nothing to overwrite');
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restored Trades/2'), findsOneWidget);
    expect((await repo.collections()).single.name, 'Trades/2');
  });

  testWidgets('restoring some of the collections leaves the rest alone', (tester) async {
    for (final n in ['A', 'B', 'C', 'D', 'E']) {
      await repo.createCollection(n);
    }
    files.toPick = jsonEncode(await repo.exportBackup());
    await pumpApp(tester);
    await openSettings(tester);
    await tapListed(tester, 'Restore collections');
    await tester.pumpAndSettle();
    await untick(tester, 'D');
    await untick(tester, 'E');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restored 3 collections'), findsOneWidget);
    expect(await repo.collections(), hasLength(5));
  });

  test('backup file names: the app, what is in it, then backup; no forbidden characters', () {
    final day = DateTime(2026, 12, 13);
    expect(SettingsScreen.fileName(day), 'Kenjis-Card-Collection-all-backup-2026-12-13.json');
    expect(SettingsScreen.fileName(day, some: 3), 'Kenjis-Card-Collection-3-collections-backup-2026-12-13.json');
    expect(SettingsScreen.settingsFileName(day), 'Kenjis-Card-Collection-settings-backup-2026-12-13.json');
    expect(SettingsScreen.fileName(day, only: 'A/B: ポケ?'), 'Kenjis-Card-Collection-A_B_-ポケ_-backup-2026-12-13.json');
  });

  testWidgets('restore rejects a file that is not a backup', (tester) async {
    await repo.createCollection('Keep');
    files.toPick = '{"hello": 1}';
    await pumpApp(tester);
    await openSettings(tester);
    await tapListed(tester, 'Restore collections');
    await tester.pumpAndSettle();
    expect(find.text('Not a backup file from this app.'), findsOneWidget);
    expect((await repo.collections()).single.name, 'Keep');
  });

  test('collection stats text', () {
    Collection c(int total, int distinct, int ja) => Collection(
      id: 1, name: 'x', createdAt: DateTime(2026), totalCards: total, distinctCards: distinct, japaneseCards: ja);
    expect(collectionStats(c(0, 0, 0)), 'Empty');
    expect(collectionStats(c(1, 1, 0)), '1 card');
    expect(collectionStats(c(12, 10, 4)), '12 cards · 10 different · EN 8 · JA 4');
  });

  test('errors in plain language', () {
    expect(describeError(CatalogException('TCGdex unreachable: SocketException')).title, contains('internet'));
    expect(describeError(CatalogException('TCGdex: HTTP 503 for x')).title, contains('busy'));
    expect(describeError(StateError('x')).detail, contains('x'));
  });
}
