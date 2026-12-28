import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

void main() {
  late Database db;
  late CollectionRepository repo;

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    repo = CollectionRepository(db);
  });
  tearDown(() => db.close());

  test('create, rename, list with counts, delete cascades', () async {
    final a = await repo.createCollection('  Binder 1 ');
    final b = await repo.createCollection('Trades');
    await repo.addCard(a, testCard(), CardVariant.normal, quantity: 2);
    await repo.addCard(a, testCard(id: 'sv1-2', localId: '2'), CardVariant.holo);
    await repo.renameCollection(b, 'For trade');

    var list = await repo.collections();
    expect(list.map((c) => c.name), ['Binder 1', 'For trade']);
    expect(list.first.distinctCards, 2);
    expect(list.first.totalCards, 3);
    expect(list.last.totalCards, 0);

    await repo.deleteCollection(a);
    list = await repo.collections();
    expect(list.map((c) => c.id), [b]);
    expect(await db.query('owned_cards'), isEmpty);
  });

  test('empty collection name is rejected', () {
    expect(() => repo.createCollection('   '), throwsArgumentError);
  });

  test('adding the same print+variant increments; other variant or language is a new row', () async {
    final c = await repo.createCollection('C');
    await repo.addCard(c, testCard(), CardVariant.normal);
    await repo.addCard(c, testCard(), CardVariant.normal, quantity: 2);
    await repo.addCard(c, testCard(), CardVariant.reverse);
    await repo.addCard(c, testCard(language: CardLanguage.ja, name: 'オオタチ'), CardVariant.normal);
    final cards = await repo.cards(c);
    expect(cards, hasLength(3));
    final normal = cards.firstWhere(
      (o) => o.variant == CardVariant.normal && o.ref.language == CardLanguage.en,
    );
    expect(normal.quantity, 3);
    expect(normal.ref.name, 'Furret');
    expect(normal.setName, 'Darkness Ablaze');
    expect(normal.numberLabel, '136/189');
  });

  test('takeBack (Undo of an add) takes the copies out again, the row at 0 (0.18.8)', () async {
    final c = await repo.createCollection('C');
    await repo.addCard(c, testCard(), CardVariant.normal);
    await repo.addCard(c, testCard(), CardVariant.normal, quantity: 2);
    await repo.takeBack(c, testCard().ref, CardVariant.normal, 2);
    expect((await repo.cards(c)).single.quantity, 1);
    await repo.takeBack(c, testCard().ref, CardVariant.normal, 1);
    expect(await repo.cards(c), isEmpty);
  });

  test('setQuantity changes, and 0 removes', () async {
    final c = await repo.createCollection('C');
    await repo.addCard(c, testCard(), CardVariant.normal);
    final id = (await repo.cards(c)).single.id;
    await repo.setQuantity(id, 5);
    expect((await repo.cards(c)).single.quantity, 5);
    await repo.setQuantity(id, 0);
    expect(await repo.cards(c), isEmpty);
  });

  test('restoreCard (Undo) brings back the same row; merges if re-added', () async {
    final c = await repo.createCollection('C');
    await repo.addCard(c, testCard(), CardVariant.normal, quantity: 3);
    final before = (await repo.cards(c)).single;
    await repo.removeCard(before.id);
    await repo.restoreCard(before);
    final after = (await repo.cards(c)).single;
    expect(after.id, before.id);
    expect(after.quantity, 3);
    expect(after.addedAt, before.addedAt);

    await repo.removeCard(before.id);
    await repo.addCard(c, testCard(), CardVariant.normal);
    await repo.restoreCard(before);
    expect((await repo.cards(c)).single.quantity, 4);
  });

  group('move and copy', () {
    late int a, b;
    Future<List<Object>> dump() async => [await db.query('owned_cards', orderBy: 'id')];
    setUp(() async {
      a = await repo.createCollection('A');
      b = await repo.createCollection('B');
      await repo.addCard(a, testCard(), CardVariant.normal, quantity: 3);
      await repo.addCard(a, testCard(id: 'sv1-2', localId: '2'), CardVariant.holo);
    });

    test('moving all copies takes the row out and keeps its date added', () async {
      final furret = (await repo.cards(a)).firstWhere((c) => c.ref.localId == '136');
      final undo = await repo.transferCards([(furret.id, null)], b, copy: false);
      expect(undo.copies, 3);
      expect((await repo.cards(a)).map((c) => c.ref.localId), ['2']);
      final moved = (await repo.cards(b)).single;
      expect((moved.ref.key, moved.variant, moved.quantity), (furret.ref.key, CardVariant.normal, 3));
      expect(moved.addedAt, furret.addedAt);
      expect(moved.setName, furret.setName);
    });

    test('moving some copies leaves the rest; copying leaves all', () async {
      final furret = (await repo.cards(a)).firstWhere((c) => c.ref.localId == '136');
      await repo.transferCards([(furret.id, 2)], b, copy: false);
      expect((await repo.cards(a)).firstWhere((c) => c.id == furret.id).quantity, 1);
      expect((await repo.cards(b)).single.quantity, 2);

      final both = [for (final c in await repo.cards(a)) (c.id, null)];
      final undo = await repo.transferCards(both, b, copy: true);
      expect(undo.copies, 2);
      String qty(List<OwnedCard> l) => [for (final c in l) '${c.ref.localId}×${c.quantity}'].join(' ');
      expect(qty(await repo.cards(a)), '2×1 136×1');
      expect(qty(await repo.cards(b)), '2×1 136×3', reason: 'merged into the row there');
    });

    test('a card already in the target collection is left alone', () async {
      final start = await dump();
      final furret = (await repo.cards(a)).first;
      final undo = await repo.transferCards([(furret.id, null)], a, copy: false);
      expect(undo.copies, 0);
      expect(await dump(), start);
    });

    test('undo puts both collections back exactly, ids included', () async {
      await repo.addCard(b, testCard(), CardVariant.normal);
      final start = await dump();
      final ids = [for (final c in await repo.cards(a)) (c.id, null)];
      final undo = await repo.transferCards(ids, b, copy: false);
      expect(await repo.cards(a), isEmpty);
      await repo.undoTransfer(undo);
      expect(await dump(), start);

      final copied = await repo.transferCards([(ids.first.$1, 1)], b, copy: true);
      await repo.undoTransfer(copied);
      expect(await dump(), start);
    });
  });

  test('restoreCollection (Undo) brings back every row unchanged', () async {
    final a = await repo.createCollection('A', view: GalleryView.binder);
    final b = await repo.createCollection('B');
    await repo.addCard(a, testCard(), CardVariant.normal, quantity: 3);
    await repo.addCard(b, testCard(), CardVariant.normal);
    await db.insert('value_history', {'collection_id': a, 'day': '2026-12-01', 'value_eur': 4.5});
    Future<List<Object>> dump() async => [
      for (final t in ['collections', 'owned_cards', 'value_history']) await db.query(t, orderBy: 'rowid'),
    ];
    final before = await dump();

    final deleted = (await repo.deleteCollection(a))!;
    expect((await repo.collections()).map((c) => c.id), [b]);
    expect(await repo.deleteCollection(a), isNull, reason: 'already gone');
    await repo.restoreCollection(deleted);
    await repo.restoreCollection(deleted); // a second tap changes nothing
    expect(await dump(), before);
    expect((await repo.collections()).map((c) => c.id), [a, b], reason: 'same place');
  });

  test('cards sort by set then collector number naturally', () async {
    final c = await repo.createCollection('C');
    for (final n in ['10', 'TG01', '2']) {
      await repo.addCard(c, testCard(id: 'swsh3-$n', localId: n), CardVariant.normal);
    }
    await repo.addCard(c, testCard(id: 'base1-4', localId: '4'), CardVariant.normal);
    expect((await repo.cards(c)).map((o) => o.ref.cardId),
        ['base1-4', 'swsh3-2', 'swsh3-10', 'swsh3-TG01']);
  });

  test('image miss log round-trips', () async {
    expect(await repo.lastMiss('ja:X-1'), isNull);
    await repo.recordMiss('ja:X-1');
    await repo.recordMiss('ja:X-1');
    expect(await repo.lastMiss('ja:X-1'), isNotNull);
  });

  test('gallery settings default and persist', () async {
    final c = await repo.createCollection('C');
    var col = (await repo.collections()).single;
    expect(col.view, GalleryView.grid);
    expect(col.sort, CardSort.setNumber);
    expect(col.binderLayout, BinderLayout.nine);
    await repo.updateGallerySettings(c, view: GalleryView.coverFlow);
    await repo.updateGallerySettings(c, sort: CardSort.name, binderLayout: BinderLayout.twelve);
    col = (await repo.collections()).single;
    expect(col.view, GalleryView.coverFlow);
    expect(col.sort, CardSort.name);
    expect(col.binderLayout, BinderLayout.twelve);
  });

  test('sortCards by number and by name', () async {
    var t = DateTime(2026, 1, 1);
    final clocked = CollectionRepository(db, clock: () => t = t.add(const Duration(minutes: 1)));
    final c = await clocked.createCollection('C');
    await clocked.addCard(c, testCard(id: 'a-1', localId: '1', name: 'zubat'), CardVariant.normal);
    await clocked.addCard(c, testCard(id: 'b-1', localId: '1', name: 'Abra'), CardVariant.normal);
    await clocked.addCard(c, testCard(id: 'a-2', localId: '2', name: 'Mew'), CardVariant.normal);
    final cards = await clocked.cards(c);
    List<String> ids(CardSort s) => sortCards(cards, s).map((o) => o.ref.cardId).toList();
    expect(ids(CardSort.setNumber), ['a-1', 'a-2', 'b-1']);
    expect(ids(CardSort.name), ['b-1', 'a-2', 'a-1']);
  });

  test('first added: kept by more copies, gone with the last one, new when added again (user, 0.47.0)', () async {
    var now = DateTime(2026, 11, 3);
    final clocked = CollectionRepository(db, clock: () => now);
    final c = await clocked.createCollection('C');
    Future<OwnedCard> only() async => (await clocked.cards(c)).single;
    await clocked.addCard(c, testCard(), CardVariant.normal);
    now = DateTime(2026, 12, 25);
    await clocked.addCard(c, testCard(), CardVariant.normal);
    expect((await only()).addedAt, DateTime(2026, 11, 3), reason: 'the first copy counts');
    await clocked.setQuantity((await only()).id, 1);
    expect((await only()).addedAt, DateTime(2026, 11, 3), reason: 'one is left');

    final removed = await only();
    await clocked.removeCard(removed.id);
    await clocked.restoreCard(removed);
    expect((await only()).addedAt, DateTime(2026, 11, 3), reason: 'Undo brings the date back');

    await clocked.removeCard((await only()).id);
    now = DateTime(2027, 5, 1);
    await clocked.addCard(c, testCard(), CardVariant.normal);
    expect((await only()).addedAt, DateTime(2027, 5, 1), reason: 'a new first copy');
  });

  test('the last added date is saved: adding moves it, Undo, moves, restores and backups keep it (user, 0.47.4)', () async {
    var t = DateTime(2026, 1, 1);
    final clocked = CollectionRepository(db, clock: () => t);
    final a = await clocked.createCollection('A'), b = await clocked.createCollection('B');
    Future<(DateTime, DateTime)> dates(int id) async {
      final row = (await clocked.cards(id)).single;
      return (row.addedAt, row.lastAddedAt);
    }

    final jan = DateTime(2026, 1, 1), feb = DateTime(2026, 2, 1), mar = DateTime(2026, 3, 1);
    expect(await clocked.addCard(a, testCard(), CardVariant.normal), isNull);
    expect(await dates(a), (jan, jan));
    t = feb;
    expect(await clocked.addCard(a, testCard(), CardVariant.normal), jan);
    expect(await dates(a), (jan, feb));
    t = mar;
    final before = await clocked.addCard(a, testCard(), CardVariant.normal);
    expect(await dates(a), (jan, mar));
    await clocked.takeBack(a, testCard().ref, CardVariant.normal, 1, lastAdded: before);
    expect(await dates(a), (jan, feb), reason: 'Undo of the add');

    final row = (await clocked.cards(a)).single;
    await clocked.removeCard(row.id);
    await clocked.restoreCard(row);
    expect(await dates(a), (jan, feb), reason: 'Undo of a removal');
    await clocked.transferCards([(row.id, 1)], b, copy: false);
    expect(await dates(b), (jan, feb), reason: 'moving is not adding');

    final backup = await clocked.exportBackup();
    await clocked.importBackup(backup);
    for (final c in await clocked.collections()) {
      expect(await dates(c.id), (jan, feb));
    }
  });

  test('dates in words', () {
    expect(dateText(DateTime(2026, 12, 4)), '4 Dec 2026');
  });

  test('a note goes with the last copy in any collection, and Undo brings it back (user, 0.47.2)', () async {
    const key = 'en:swsh3-136';
    final a = await repo.createCollection('A'), b = await repo.createCollection('B');
    await repo.addCard(a, testCard(), CardVariant.normal, quantity: 2);
    await repo.addCard(b, testCard(), CardVariant.reverse);
    await repo.saveNote(key, ' From Leo ');
    final inA = (await repo.cards(a)).single, inB = (await repo.cards(b)).single;
    expect(await repo.removeCard(inA.id), isEmpty);
    expect(await repo.note(key), 'From Leo', reason: 'still in B');
    final notes = await repo.setQuantity(inB.id, 0);
    expect(notes, {key: 'From Leo'});
    expect(await repo.note(key), isNull);
    await repo.restoreCard(inB, notes: notes);
    expect(await repo.note(key), 'From Leo');

    final gone = (await repo.deleteCollection(b))!;
    expect(await repo.note(key), isNull);
    await repo.restoreCollection(gone);
    expect(await repo.note(key), 'From Leo');

    await repo.transferCards([(inB.id, null)], a, copy: false);
    expect(await repo.note(key), 'From Leo', reason: 'moving is not removing');
    await repo.saveNote(key, '  ');
    expect(await repo.note(key), isNull);
  });
}

/// v1 schema exactly as shipped in 0.1.0, to test the upgrade path.
Future<void> createV1(Database db) async {
  await db.execute(
    'CREATE TABLE collections(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at INTEGER NOT NULL)',
  );
  await db.execute('''
    CREATE TABLE owned_cards(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
      card_id TEXT NOT NULL, language TEXT NOT NULL, variant TEXT NOT NULL,
      quantity INTEGER NOT NULL CHECK (quantity > 0), name TEXT NOT NULL,
      local_id TEXT NOT NULL, set_id TEXT, set_name TEXT NOT NULL,
      set_official_count INTEGER, rarity TEXT, image_base TEXT,
      added_at INTEGER NOT NULL,
      UNIQUE(collection_id, card_id, language, variant))''');
  await db.execute('CREATE TABLE image_misses(card_key TEXT PRIMARY KEY, checked_at INTEGER NOT NULL)');
  await db.insert('collections', {'name': 'Old', 'created_at': 1});
}
