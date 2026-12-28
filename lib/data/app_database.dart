import 'package:sqflite/sqflite.dart';

import 'display.dart';

/// Schema version; bump with a migration in [_onUpgrade].
const schemaVersion = 14;

/// Opens (and creates) the app database at [path] with [factory]; tests pass
/// the ffi factory and `inMemoryDatabasePath`.
Future<Database> openAppDatabase(DatabaseFactory factory, String path) {
  return factory.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: schemaVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    ),
  );
}

Future<void> _onCreate(Database db, int version) async {
  await db.execute('''
    CREATE TABLE collections(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )''');
  await _addGallerySettings(db);
  await _addSettings(db);
  await _addPrices(db);
  await _addAvg1(db);
  await _addDetailVariants(db);
  await _addPosition(db);
  await _addMinimized(db);
  await _addDisplay(db);
  await _addNotesAndSets(db);
  await db.execute('''
    CREATE TABLE owned_cards(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
      card_id TEXT NOT NULL,
      language TEXT NOT NULL,
      variant TEXT NOT NULL,
      quantity INTEGER NOT NULL CHECK (quantity > 0),
      name TEXT NOT NULL,
      local_id TEXT NOT NULL,
      set_id TEXT,
      set_name TEXT NOT NULL,
      set_official_count INTEGER,
      rarity TEXT,
      image_base TEXT,
      added_at INTEGER NOT NULL,
      UNIQUE(collection_id, card_id, language, variant)
    )''');
  await _addLastAdded(db);
  await db.execute(
    'CREATE INDEX owned_cards_collection ON owned_cards(collection_id)',
  );
  await db.execute('''
    CREATE TABLE image_misses(
      card_key TEXT PRIMARY KEY,
      checked_at INTEGER NOT NULL
    )''');
}

Future<void> _onUpgrade(Database db, int from, int to) async {
  if (from < 2) await _addGallerySettings(db);
  if (from < 3) await _addSettings(db);
  if (from < 4) await _addPrices(db);
  // v5 (0.5.1): "Show prices" now covers every view and defaults to on; 0.5.0
  // stored 0 meaning "no badges", which would now hide all prices.
  if (from == 4) await db.execute('UPDATE collections SET show_prices = 1');
  if (from < 6) await _addPosition(db);
  // v7 (0.8.0): some "no image" entries were only "offline", and TCGdex is
  // now asked in more ways: look every card up again. Only from
  // before v7 (it ran on every upgrade until v8).
  if (from < 7) await db.delete('image_misses');
  if (from < 8) await _addAvg1(db);
  if (from < 9) await _addDetailVariants(db);
  if (from < 10) await _addMinimized(db);
  if (from < 11) await _addDisplay(db);
  if (from < 12) await _addNotesAndSets(db);
  if (from < 13) await _dropOrphanNotes(db);
  if (from < 14) await _addLastAdded(db);
}

/// v13 (0.47.2): notes of cards no longer owned go, as they do from now on.
Future<void> _dropOrphanNotes(Database db) => db.execute(orphanNotesSql('DELETE'));

/// v14 (0.47.4): when copies were last added, saved for a later sort and not
/// used yet (user). The user's phone has the column from 0.47.2, but 0.47.3
/// didn't write it: rows without a date start from their first.
Future<void> _addLastAdded(Database db) async {
  final columns = await db.rawQuery('PRAGMA table_info(owned_cards)');
  if (!columns.any((c) => c['name'] == 'last_added_at')) {
    await db.execute('ALTER TABLE owned_cards ADD COLUMN last_added_at INTEGER NOT NULL DEFAULT 0');
  }
  await db.execute('UPDATE owned_cards SET last_added_at = added_at WHERE last_added_at < added_at');
}

/// The notes of cards in no collection: `DELETE` or `SELECT *`.
String orphanNotesSql(String verb) =>
    "$verb FROM card_notes WHERE card_key NOT IN (SELECT language || ':' || card_id FROM owned_cards)";

/// v12 (0.47.0): the user's note on a card, one for every collection; and what TCGdex says of a set (series, day
/// of release), asked once per set. Keys: `CardRef.key`, `<lang>:<set id>`.
Future<void> _addNotesAndSets(Database db) async {
  await db.execute('CREATE TABLE card_notes(card_key TEXT PRIMARY KEY, note TEXT NOT NULL)');
  await db.execute('''
    CREATE TABLE card_sets(
      set_key TEXT PRIMARY KEY,
      series TEXT,
      released TEXT,
      total_count INTEGER
    )''');
}

/// v11 (0.39.0): what each view shows and its size, as JSON ([Display]);
/// null: all of it. A minimized collection shows nothing but the
/// cards; `minimized` is unused since then.
Future<void> _addDisplay(Database db) async {
  await db.execute('ALTER TABLE collections ADD COLUMN display TEXT');
  await db.update('collections', {'display': Display.minimized.encode()}, where: 'minimized = 1');
}

/// v10 (0.28.0): views without their text; every view since
/// 0.30.0. `show_prices` is unused since then: SQLite before 3.35
/// (Android 13 and older) can't drop a column.
Future<void> _addMinimized(Database db) =>
    db.execute('ALTER TABLE collections ADD COLUMN minimized INTEGER NOT NULL DEFAULT 0');

/// v9 (0.18.1): the card's variants (TCGdex ids, comma-separated) with its
/// details, so its page lists them all before TCGdex answers (user saw the
/// list grow). Null until the next price update or page open saves them.
Future<void> _addDetailVariants(Database db) =>
    db.execute('ALTER TABLE card_details ADD COLUMN variants TEXT');

/// v8 (0.17.3): yesterday's average with the stored prices, so an owned
/// card's page draws its "Yesterday" bar at once. Filled by the next
/// price update; not in backups (it comes back with the next update).
Future<void> _addAvg1(Database db) async {
  await db.execute('ALTER TABLE card_prices ADD COLUMN avg1 REAL');
  await db.execute('ALTER TABLE card_prices ADD COLUMN avg1_holo REAL');
  // Also v8: a card's illustrator and game text (CardText as JSON), saved with
  // each price update, so the cover flow back and the card page have them at
  // once and offline. A card without a row is updated at the next open.
  await db.execute('''
    CREATE TABLE card_details(
      card_key TEXT PRIMARY KEY,
      illustrator TEXT,
      text_json TEXT,
      updated_at INTEGER NOT NULL
    )''');
}

/// v6 (P6): user order of collections (drag to rearrange); existing ones
/// keep their creation order.
Future<void> _addPosition(Database db) async {
  await db.execute(
    'ALTER TABLE collections ADD COLUMN position INTEGER NOT NULL DEFAULT 0',
  );
  await db.execute('''
    UPDATE collections SET position = (
      SELECT COUNT(*) FROM collections c2
      WHERE c2.created_at < collections.created_at
         OR (c2.created_at = collections.created_at AND c2.id < collections.id)
    )''');
}

/// v4: prices (P5). All amounts in EUR; days are local `yyyy-MM-dd`.
Future<void> _addPrices(Database db) async {
  await db.execute(
    'ALTER TABLE collections ADD COLUMN show_prices INTEGER NOT NULL DEFAULT 1',
  );
  // Latest Cardmarket prices per card print; a row with no prices means
  // "checked, TCGdex has none" so it is not asked again for a day.
  await db.execute('''
    CREATE TABLE card_prices(
      card_key TEXT PRIMARY KEY,
      checked_at INTEGER NOT NULL,
      trend REAL, avg7 REAL, avg30 REAL, low REAL,
      trend_holo REAL, avg7_holo REAL, avg30_holo REAL, low_holo REAL,
      source_updated INTEGER
    )''');
  await db.execute('''
    CREATE TABLE price_history(
      card_key TEXT NOT NULL,
      day TEXT NOT NULL,
      trend REAL, trend_holo REAL,
      PRIMARY KEY(card_key, day)
    )''');
  await db.execute('''
    CREATE TABLE value_history(
      collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
      day TEXT NOT NULL,
      value_eur REAL NOT NULL,
      PRIMARY KEY(collection_id, day)
    )''');
  await db.execute('''
    CREATE TABLE fx_rates(
      day TEXT NOT NULL,
      currency TEXT NOT NULL,
      per_eur REAL NOT NULL,
      fetched_at INTEGER NOT NULL,
      PRIMARY KEY(day, currency)
    )''');
}

/// v3: app settings as key/value text (P4).
Future<void> _addSettings(Database db) => db.execute(
  'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
);

/// v2: per-collection gallery view, sort and binder size (P2).
Future<void> _addGallerySettings(Database db) async {
  await db.execute(
    "ALTER TABLE collections ADD COLUMN view_mode TEXT NOT NULL DEFAULT 'grid'",
  );
  await db.execute(
    "ALTER TABLE collections ADD COLUMN sort_mode TEXT NOT NULL DEFAULT 'setNumber'",
  );
  await db.execute(
    "ALTER TABLE collections ADD COLUMN binder_layout TEXT NOT NULL DEFAULT 'nine'",
  );
}
