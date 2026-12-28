import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/display.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';
import 'collection_repository_test.dart' show createV1;

void main() {
  test('a 0.1.0 (v1) database upgrades to the current schema', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    final v1 = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(version: 1, onCreate: (db, _) => createV1(db)),
    );
    await v1.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    expect(await db.getVersion(), schemaVersion);
    final col = (await CollectionRepository(db).collections()).single;
    expect(col.name, 'Old');
    expect(col.view, GalleryView.grid);
    expect(col.sort, CardSort.setNumber);
    expect(col.binderLayout, BinderLayout.nine);
    expect(await db.query('settings'), isEmpty, reason: 'v3 table exists');
    expect(col.display.toJson(), const Display().toJson(), reason: 'v11 column, everything shown');
    for (final t in ['card_prices', 'price_history', 'value_history', 'fx_rates']) {
      expect(await db.query(t), isEmpty, reason: 'v4 table $t exists');
    }
  });

  test('a 0.5.0 (v4) database opens and looks its pictures up again', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate4');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    // Same tables as v4; mark it v4 with 0.5.0's stored "badges off".
    final old = await openAppDatabase(factory, path);
    await CollectionRepository(old).createCollection('Phone');
    await old.execute('UPDATE collections SET show_prices = 0');
    await old.execute('ALTER TABLE collections DROP COLUMN position'); // v6
    await undoV8(old);
    await old.insert('image_misses', {'card_key': 'ja:SV-P-001', 'checked_at': 1});
    await old.execute('PRAGMA user_version = 4');
    await old.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    expect(await db.getVersion(), schemaVersion);
    expect((await CollectionRepository(db).collections()).single.name, 'Phone');
    expect(await db.query('image_misses'), isEmpty, reason: 'v7: every card is looked up again');
  });

  test('v6: collections keep their creation order, then follow the user\'s order', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate5');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    var t = 0;
    final old = await openAppDatabase(factory, path);
    final repoOld = CollectionRepository(old, clock: () => DateTime(2026, 1, 1, 0, t++));
    for (final n in ['A', 'B', 'C']) {
      await repoOld.createCollection(n);
    }
    await old.execute('ALTER TABLE collections DROP COLUMN position');
    await undoV8(old);
    await old.execute('PRAGMA user_version = 5');
    await old.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    final repo = CollectionRepository(db);
    var cols = await repo.collections();
    expect(cols.map((c) => c.name), ['A', 'B', 'C']);
    await repo.reorderCollections([cols[2].id, cols[0].id, cols[1].id]);
    await repo.createCollection('D');
    cols = await repo.collections();
    expect(cols.map((c) => c.name), ['C', 'A', 'B', 'D'], reason: 'new ones go last');

    // A backup keeps the order; merging adds new collections at the end.
    final backup = await repo.exportBackup();
    await repo.importBackup(backup);
    expect((await repo.collections()).map((c) => c.name), ['C', 'A', 'B', 'D']);
    final other = {
      ...backup,
      'collections': [
        {'name': 'E', 'cards': <Object>[]},
      ],
    };
    await repo.importBackup(other);
    expect((await repo.collections()).map((c) => c.name), ['C', 'A', 'B', 'D', 'E']);
  });

  test('v11 (0.39.0): a minimized collection shows only the cards, the others everything', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate10');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    final old = await openAppDatabase(factory, path);
    await CollectionRepository(old).createCollection('Clean');
    await CollectionRepository(old).createCollection('Full');
    await old.execute('ALTER TABLE collections DROP COLUMN display');
    await old.execute("UPDATE collections SET minimized = 1 WHERE name = 'Clean'");
    await undoV12(old);
    await old.execute('PRAGMA user_version = 10');
    await old.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    final cols = await CollectionRepository(db).collections();
    for (final v in GalleryView.values) {
      expect(cols.first.display.shown(v), isEmpty);
      expect(cols.last.display.shown(v), CardDetail.of(v));
    }
  });

  test('v12 (0.47.0): a 0.46 database gets notes and sets, its cards untouched', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate12');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    final old = await openAppDatabase(factory, path);
    final before = CollectionRepository(old, clock: () => DateTime(2026, 11, 3));
    await before.addCard(await before.createCollection('Binder'), testCard(), CardVariant.normal, quantity: 2);
    await undoV12(old);
    await old.execute('PRAGMA user_version = 11');
    await old.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    expect(await db.getVersion(), schemaVersion);
    final repo = CollectionRepository(db);
    final card = (await repo.allCards()).single;
    expect((card.quantity, card.addedAt), (2, DateTime(2026, 11, 3)));
    await repo.saveNote(card.ref.key, 'Hi');
    expect(await repo.note(card.ref.key), 'Hi');
    expect(await repo.setInfo('swsh3', CardLanguage.en), isNull);
  });

  test('v13 (0.47.2): notes of cards no longer owned are gone', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate13');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    final old = await openAppDatabase(factory, path);
    final before = CollectionRepository(old, clock: () => DateTime(2026, 11, 3));
    await before.addCard(await before.createCollection('Binder'), testCard(), CardVariant.normal);
    await before.saveNote('en:swsh3-136', 'kept');
    await before.saveNote('en:gone-1', 'left behind by 0.47.0');
    await old.execute('PRAGMA user_version = 12');
    await old.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    final repo = CollectionRepository(db);
    expect(await repo.note('en:swsh3-136'), 'kept');
    expect(await repo.note('en:gone-1'), isNull);
  });

  for (final had in [true, false]) {
    test('v14 (0.47.4): last added dates, ${had ? 'with' : 'without'} the column 0.47.2 left', () async {
      sqfliteFfiInit();
      final dir = Directory.systemTemp.createTempSync('migrate14');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'cards.db');
      final factory = databaseFactoryFfiNoIsolate;
      final old = await openAppDatabase(factory, path);
      var t = DateTime(2026, 11, 3);
      final before = CollectionRepository(old, clock: () => t);
      final c = await before.createCollection('Binder');
      await before.addCard(c, testCard(), CardVariant.normal);
      await before.addCard(c, testCard(), CardVariant.reverse);
      t = DateTime(2026, 12, 26);
      await before.addCard(c, testCard(), CardVariant.reverse);
      if (had) {
        // Added by 0.47.3, which didn't write the date.
        await old.update('owned_cards', {'last_added_at': 0}, where: "variant = 'normal'");
      } else {
        await old.execute('ALTER TABLE owned_cards DROP COLUMN last_added_at');
      }
      await old.execute('PRAGMA user_version = 13');
      await old.close();

      final db = await openAppDatabase(factory, path);
      addTearDown(db.close);
      final last = {for (final o in await CollectionRepository(db).allCards()) o.variant: o.lastAddedAt};
      expect(last, {
        CardVariant.normal: DateTime(2026, 11, 3),
        CardVariant.reverse: had ? DateTime(2026, 12, 26) : DateTime(2026, 11, 3),
      });
    });
  }

  test('v8 (0.17.3): yesterday\'s average and card details are kept; image misses stay', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('migrate7');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'cards.db');
    final factory = databaseFactoryFfiNoIsolate;
    final old = await openAppDatabase(factory, path);
    await undoV8(old);
    await old.insert('card_prices', {'card_key': 'en:a-1', 'checked_at': 1, 'trend': 2.0});
    await old.insert('image_misses', {'card_key': 'ja:SV-P-001', 'checked_at': 1});
    await old.execute('PRAGMA user_version = 7');
    await old.close();

    final db = await openAppDatabase(factory, path);
    addTearDown(db.close);
    expect(await db.getVersion(), schemaVersion);
    final prices = CollectionRepository(db).prices;
    expect((await prices.latest(['en:a-1']))['en:a-1']!.trend, 2.0, reason: 'prices kept');
    await prices.save('en:a-1', const CardPrices(trend: 2, avg1: 1.5));
    expect((await prices.latest(['en:a-1']))['en:a-1']!.avg1, 1.5);
    expect(await db.query('image_misses'), hasLength(1), reason: 'only cleared when coming from before v7');
    final card = CatalogCard.fromTcgdex(
      jsonDecode(File('test/fixtures/tcgdex_ja_card_SV2a-025_priced.json').readAsStringSync()) as Map<String, dynamic>,
      CardLanguage.ja,
    );
    await prices.saveDetails(card);
    final kept = (await prices.details([card.ref.key]))[card.ref.key]!;
    expect(kept.illustrator, card.illustrator);
    expect([for (final a in kept.text!.attacks) (a.name, a.cost.length, a.damage)], [('じゅうでん', 1, null), ('ピカパンチ', 3, '50')]);
    expect(kept.text!.hp, 60);
    expect(kept.variants, card.variants, reason: 'v9: the variants are kept too');
  });
}

/// Takes a current database back to v7's tables.
Future<void> undoV8(Database db) async {
  await undoV12(db);
  await db.execute('ALTER TABLE collections DROP COLUMN display'); // v11
  await db.execute('ALTER TABLE collections DROP COLUMN minimized');
  await db.execute('ALTER TABLE card_prices DROP COLUMN avg1');
  await db.execute('ALTER TABLE card_prices DROP COLUMN avg1_holo');
  await db.execute('DROP TABLE card_details');
}

/// Takes v12's tables and v14's column out again.
Future<void> undoV12(Database db) async {
  await db.execute('ALTER TABLE owned_cards DROP COLUMN last_added_at');
  await db.execute('DROP TABLE card_notes');
  await db.execute('DROP TABLE card_sets');
}
