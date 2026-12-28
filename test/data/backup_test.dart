import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/display.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

void main() {
  late Database db;
  late CollectionRepository repo;

  /// A second, empty app. Not `inMemoryDatabasePath`: sqflite hands back the
  /// already-open database for the same path, so it would be the same app.
  Future<CollectionRepository> freshRepo() async {
    final dir = Directory.systemTemp.createTempSync('fresh');
    final d = await openAppDatabase(databaseFactoryFfiNoIsolate, '${dir.path}/cards.db');
    addTearDown(() async {
      await d.close();
      dir.deleteSync(recursive: true);
    });
    return CollectionRepository(d);
  }

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
  });
  tearDown(() => db.close());

  Future<Map<String, Object?>> sampleBackup() async {
    final a = await repo.createCollection('Binder');
    final b = await repo.createCollection('Japan');
    await repo.addCard(a, testCard(), CardVariant.reverse, quantity: 3);
    await repo.addCard(a, testCard(id: 'base1-4', localId: '4', name: 'Charizard'), CardVariant.holo);
    await repo.addCard(
      b,
      testCard(id: 'SV4a-045', localId: '045', name: 'ウミトリオ', language: CardLanguage.ja),
      CardVariant.normal,
    );
    final display = const Display(listSize: ListSize.large, gridSize: GridSize.small).withShown(GalleryView.coverFlow, {CardDetail.price});
    await repo.updateGallerySettings(b, view: GalleryView.coverFlow, binderLayout: BinderLayout.twelve, display: display);
    // Through real JSON text, as the file on the phone.
    final text = jsonEncode(await repo.exportBackup());
    return jsonDecode(text) as Map<String, Object?>;
  }

  test('a backup from before 0.39.0 with Minimize on shows only the cards', () async {
    final backup = await sampleBackup();
    for (final c in (backup['collections'] as List).cast<Map<String, Object?>>()) {
      c.remove('display');
      c['minimized'] = c['name'] == 'Japan';
    }
    final other = await freshRepo();
    await other.importBackup(backup);
    final cols = await other.collections();
    for (final v in GalleryView.values) {
      expect(cols.first.display.shown(v), CardDetail.of(v));
      expect(cols.last.display.shown(v), isEmpty);
    }
  });

  test('display choices of a newer version are skipped, not an error', () {
    final d = Display.decode('{"listSize":"huge","shown":{"grid":["price","holo"],"globe":[]}}');
    expect(d.listSize, ListSize.medium);
    expect(d.shown(GalleryView.grid), {CardDetail.price});
    expect(Display.decode('not json').shown(GalleryView.list), CardDetail.of(GalleryView.list));
  });

  test('notes: in the backup with their cards, restored over the phone\'s; older files have none', () async {
    final all = await sampleBackup();
    expect(all['notes'], isEmpty);
    await repo.saveNote('en:swsh3-136', 'From Leo');
    await repo.saveNote('ja:SV4a-045', 'Tokyo');
    final binder = (await repo.collections()).first;
    final one = jsonDecode(jsonEncode(await repo.exportBackup(only: {binder.id}))) as Map<String, Object?>;
    expect(one['notes'], {'en:swsh3-136': 'From Leo'}, reason: 'only its own cards');

    final other = await freshRepo();
    await other.saveNote('en:swsh3-136', 'old');
    final mine = await other.createCollection('Mine');
    await other.addCard(mine, testCard(id: 'sv1-1', localId: '1'), CardVariant.normal);
    await other.saveNote('en:sv1-1', 'mine');
    await other.importBackup(one);
    expect(await other.note('en:swsh3-136'), 'From Leo');
    expect(await other.note('en:sv1-1'), 'mine');
    await other.importBackup({...one, 'notes': {'en:swsh3-136': 3}});
    await other.importBackup({...one}..remove('notes'));
    expect(await other.note('en:swsh3-136'), 'From Leo');
  });

  test('export → import into an empty app restores everything', () async {
    final backup = await sampleBackup();
    expect(backup['format'], 'kenji-card-tracker-backup');
    expect(backup.containsKey('settings'), isFalse, reason: 'a file of their own (0.38.0)');

    final other = await freshRepo();
    await other.importBackup(backup);

    final cols = await other.collections();
    expect(cols.map((c) => c.name), ['Binder', 'Japan']);
    expect(cols.first.totalCards, 4);
    expect(cols.last.view, GalleryView.coverFlow);
    expect(cols.last.binderLayout, BinderLayout.twelve);
    expect(cols.last.display.listSize, ListSize.large);
    expect(cols.last.display.gridSize, GridSize.small);
    expect(cols.last.display.shown(GalleryView.coverFlow), {CardDetail.price});
    expect(cols.last.display.shown(GalleryView.single), CardDetail.of(GalleryView.single), reason: 'each view its own');
    expect(cols.first.display.toJson(), const Display().toJson());
    expect(cols.last.japaneseCards, 1);
    final cards = await other.cards(cols.first.id);
    final furret = cards.firstWhere((c) => c.ref.cardId == 'swsh3-136');
    expect(furret.quantity, 3);
    expect(furret.variant, CardVariant.reverse);
    expect(furret.setName, 'Darkness Ablaze');
    expect(furret.numberLabel, '136/189');
  });

  test('a collection the phone has is replaced, by name; others are untouched', () async {
    final backup = await sampleBackup();
    final before = await repo.collections();
    await db.insert('value_history', {'collection_id': before.first.id, 'day': '2026-12-01', 'value_eur': 1.0});
    final furret = (await repo.cards(before.first.id)).firstWhere((c) => c.ref.cardId == 'swsh3-136');
    await repo.setQuantity(furret.id, 5);
    await repo.addCard(before.first.id, testCard(id: 'sv1-9', localId: '9', name: 'New'), CardVariant.normal);
    final trades = await repo.createCollection('Trades');
    await repo.addCard(trades, testCard(), CardVariant.normal);
    await repo.renameCollection(before.first.id, 'BINDER');

    await repo.importBackup(backup);
    await repo.importBackup(backup); // again: no doubles
    final cols = await repo.collections();
    expect(cols.map((c) => c.name), ['Binder', 'Japan', 'Trades'], reason: 'same places in the list');
    expect(cols.map((c) => c.id), [before.first.id, before.last.id, trades]);
    expect(cols.map((c) => c.totalCards), [4, 1, 1], reason: 'as in the file, not the higher quantity');
    expect(await repo.prices.valueHistory(before.first.id), isEmpty);
  });

  test('two collections with the same name do not replace each other', () async {
    for (final q in [1, 2]) {
      await repo.addCard(await repo.createCollection('Same'), testCard(), CardVariant.normal, quantity: q);
    }
    final backup = await repo.exportBackup();
    for (final target in [repo, await freshRepo()]) {
      await target.importBackup(backup);
      expect((await target.collections()).map((c) => c.totalCards), [1, 2]);
    }
  });

  test('a backup of some collections holds only those, and only their prices', () async {
    await sampleBackup();
    for (final key in ['en:swsh3-136', 'ja:SV4a-045']) {
      await db.insert('card_prices', {'card_key': key, 'checked_at': 1, 'trend': 2.0});
      await db.insert('price_history', {'card_key': key, 'day': '2026-12-01', 'trend': 2.0});
    }
    final cols = await repo.collections();
    final some = await repo.exportBackup(only: {cols.last.id});
    expect((some['collections'] as List).single['name'], 'Japan');
    final prices = some['prices'] as Map;
    expect([for (final r in prices['latest'] as List) (r as List).first], ['ja:SV4a-045']);
    expect([for (final r in prices['history'] as List) (r as List).first], ['ja:SV4a-045']);

    final all = await repo.exportBackup(only: {for (final c in cols) c.id});
    expect((all['prices'] as Map)['latest'], hasLength(2));
  });

  test('bad files are rejected before anything changes', () async {
    await repo.createCollection('Keep me');
    Future<void> bad(Object? json, String message) async {
      await expectLater(
        repo.importBackup(json as Map<String, Object?>),
        throwsA(isA<BackupException>().having((e) => e.message, 'message', contains(message))),
      );
    }

    await bad({'format': 'other'}, 'Not a backup file');
    await bad({'format': 'kenji-card-tracker-backup', 'version': 99, 'collections': []}, 'newer');
    await bad({
      'format': 'kenji-card-tracker-backup',
      'version': 1,
      'collections': [
        {'name': 'X', 'cards': [{'card_id': 'a-1', 'language': 'fr'}]},
      ],
    }, 'incomplete');
    expect((await repo.collections()).single.name, 'Keep me');
  });

  test('new collections get the default view; settings round-trip', () async {
    final id = await repo.createCollection('C', view: GalleryView.binder);
    expect((await repo.collections()).firstWhere((c) => c.id == id).view, GalleryView.binder);
    final settings = SettingsRepository(db);
    expect((await settings.load()).defaultView, GalleryView.grid);
    await settings.save(const AppSettings(defaultView: GalleryView.coverFlow));
    final loaded = await settings.load();
    expect(loaded.defaultView, GalleryView.coverFlow);
  });
}
