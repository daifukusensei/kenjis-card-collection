import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../catalog/catalog_models.dart';
import '../images/image_store.dart';
import '../prices/price_repository.dart';
import 'app_database.dart' show orphanNotesSql;
import 'backup.dart';
import 'display.dart';
import 'models.dart';

export 'backup.dart' show BackupException;

/// Raw rows of a deleted collection, kept in memory while Undo is offered.
class DeletedCollection {
  const DeletedCollection._(this._collection, this._children, this._notes);

  final Map<String, Object?> _collection;

  /// Rows that went with it, by table.
  final Map<String, List<Map<String, Object?>>> _children;

  /// Notes of cards that were in no other collection, by card key.
  final Map<String, String> _notes;
}

/// The rows a move or copy touched, as they were, kept in memory while Undo
/// is offered. Null: the row did not exist.
class TransferUndo {
  const TransferUndo._(this._before, this.copies);

  final Map<String, Map<String, Object?>?> _before;

  /// Copies moved or copied in all.
  final int copies;
}

/// All reads and writes of collections and owned cards.
class CollectionRepository implements ImageMissLog {
  CollectionRepository(this._db, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;

  /// Prices live in the same database (schema v4).
  late final prices = PriceRepository(_db, clock: _now);

  Future<List<Collection>> collections() async {
    final rows = await _db.rawQuery('''
      SELECT c.id, c.name, c.created_at, c.view_mode, c.sort_mode, c.binder_layout, c.display,
             COUNT(o.id) AS distinct_cards,
             COALESCE(SUM(o.quantity), 0) AS total_cards,
             COALESCE(SUM(CASE WHEN o.language = 'ja' THEN o.quantity END), 0) AS ja_cards
      FROM collections c LEFT JOIN owned_cards o ON o.collection_id = c.id
      GROUP BY c.id ORDER BY c.position, c.created_at, c.id''');
    return [
      for (final r in rows)
        Collection(
          id: r['id'] as int,
          name: r['name'] as String,
          createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
          distinctCards: r['distinct_cards'] as int,
          totalCards: r['total_cards'] as int,
          japaneseCards: r['ja_cards'] as int,
          view: GalleryView.fromName(r['view_mode'] as String?),
          sort: CardSort.fromName(r['sort_mode'] as String?),
          binderLayout: BinderLayout.fromName(r['binder_layout'] as String?),
          display: Display.decode(r['display'] as String?),
        ),
    ];
  }

  /// [view]: the user's default view for new collections (Settings).
  /// New collections go to the end of the list.
  Future<int> createCollection(String name, {GalleryView? view}) async =>
      _db.insert('collections', {
        'name': _cleanName(name),
        'created_at': _now().millisecondsSinceEpoch,
        'view_mode': ?view?.name,
        'position': await _nextPosition(_db),
      });

  Future<int> _nextPosition(DatabaseExecutor db) async {
    final r = await db.rawQuery('SELECT COALESCE(MAX(position), -1) + 1 AS p FROM collections');
    return r.first['p'] as int;
  }

  /// Stores the user's order: [ids] from top to bottom.
  Future<void> reorderCollections(List<int> ids) => _db.transaction((txn) async {
    for (final (i, id) in ids.indexed) {
      await txn.update('collections', {'position': i}, where: 'id = ?', whereArgs: [id]);
    }
  });

  Future<void> renameCollection(int id, String name) => _db.update(
    'collections',
    {'name': _cleanName(name)},
    where: 'id = ?',
    whereArgs: [id],
  );

  /// Stores the gallery settings; null leaves a setting unchanged.
  Future<void> updateGallerySettings(
    int id, {
    GalleryView? view,
    CardSort? sort,
    BinderLayout? binderLayout,
    Display? display,
  }) async {
    final values = {
      'view_mode': ?view?.name,
      'sort_mode': ?sort?.name,
      'binder_layout': ?binderLayout?.name,
      'display': ?display?.encode(),
    };
    if (values.isEmpty) return;
    await _db.update('collections', values, where: 'id = ?', whereArgs: [id]);
  }

  /// Deletes the collection with its cards and value history (ON DELETE
  /// CASCADE). Returns what was deleted, for [restoreCollection]; null if it
  /// no longer existed.
  Future<DeletedCollection?> deleteCollection(int id) => _db.transaction((txn) async {
    final rows = await txn.query('collections', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    final children = {
      for (final table in const ['owned_cards', 'value_history'])
        table: await txn.query(table, where: 'collection_id = ?', whereArgs: [id]),
    };
    await txn.delete('collections', where: 'id = ?', whereArgs: [id]);
    return DeletedCollection._(rows.single, children, await _dropNotes(txn));
  });

  /// Puts a deleted collection back exactly as it was (ids, place in the
  /// list, cards, value history): the Undo after a removal.
  Future<void> restoreCollection(DeletedCollection deleted) => _db.transaction((txn) async {
    // Undo tapped twice: already back.
    final id = deleted._collection['id'];
    if ((await txn.query('collections', where: 'id = ?', whereArgs: [id])).isNotEmpty) return;
    await txn.insert('collections', deleted._collection);
    final batch = txn.batch();
    for (final MapEntry(key: table, value: rows) in deleted._children.entries) {
      for (final r in rows) {
        batch.insert(table, r);
      }
    }
    await batch.commit(noResult: true);
    await _putNotesBack(txn, deleted._notes);
  });

  String _cleanName(String name) {
    final n = name.trim();
    if (n.isEmpty) throw ArgumentError('Collection name is empty');
    return n;
  }

  /// Cards in a collection, by set then collector number.
  Future<List<OwnedCard>> cards(int collectionId) async {
    final rows = await _db.query(
      'owned_cards',
      where: 'collection_id = ?',
      whereArgs: [collectionId],
    );
    final list = rows.map(_ownedFromRow).toList()..sort(compareOwned);
    return list;
  }

  /// Every owned card in every collection (for collection values).
  Future<List<OwnedCard>> allCards() async =>
      (await _db.query('owned_cards')).map(_ownedFromRow).toList();

  /// Adds [quantity] copies; an existing row for the same print and variant
  /// is incremented instead of duplicated. Returns when copies were last
  /// added to it before, for [takeBack]; null for a new row.
  Future<DateTime?> addCard(
    int collectionId,
    CatalogCard card,
    CardVariant variant, {
    int quantity = 1,
  }) async {
    if (quantity < 1) throw ArgumentError.value(quantity, 'quantity');
    final now = _now().millisecondsSinceEpoch;
    final before = await _db.transaction((txn) async {
      const row = 'collection_id = ? AND card_id = ? AND language = ? AND variant = ?';
      final key = [collectionId, card.ref.cardId, card.ref.language.name, variant.id];
      final there = await txn.query('owned_cards', columns: ['last_added_at'], where: row, whereArgs: key);
      if (there.isNotEmpty) {
        await txn.rawUpdate(
          'UPDATE owned_cards SET quantity = quantity + ?, last_added_at = ? WHERE $row',
          [quantity, now, ...key],
        );
        return DateTime.fromMillisecondsSinceEpoch(there.single['last_added_at'] as int);
      }
      await txn.insert('owned_cards', {
        'collection_id': collectionId,
        'card_id': card.ref.cardId,
        'language': card.ref.language.name,
        'variant': variant.id,
        'quantity': quantity,
        'name': card.ref.name,
        'local_id': card.ref.localId,
        'set_id': card.ref.effectiveSetId,
        'set_name': card.setName,
        'set_official_count': card.setOfficialCount,
        'rarity': card.rarity,
        'image_base': card.ref.imageBase,
        'added_at': now,
        'last_added_at': now,
      });
      return null;
    });
    // Keep what TCGdex said about it (schema v8); not from a card built from
    // the phone's data alone, which has none.
    if (card.text != null || card.illustrator != null) await prices.saveDetails(card);
    return before;
  }

  /// Takes [quantity] copies of a print and variant out of [collectionId]
  /// again, removing the row at 0: the Undo after [addCard] (user, 0.18.8),
  /// which returned [lastAdded]. Returns the notes that went, as [removeCard].
  Future<Map<String, String>> takeBack(int collectionId, CardRef ref, CardVariant variant, int quantity, {DateTime? lastAdded}) =>
      _db.transaction((txn) async {
        final key = [collectionId, ref.cardId, ref.language.name, variant.id];
        // Delete first: the schema checks quantity > 0, so the row never
        // passes through 0.
        await txn.delete(
          'owned_cards',
          where: 'collection_id = ? AND card_id = ? AND language = ? AND variant = ? AND quantity <= ?',
          whereArgs: [...key, quantity],
        );
        await txn.rawUpdate(
          'UPDATE owned_cards SET quantity = quantity - ? '
          'WHERE collection_id = ? AND card_id = ? AND language = ? AND variant = ?',
          [quantity, ...key],
        );
        if (lastAdded != null) {
          await txn.update(
            'owned_cards',
            {'last_added_at': lastAdded.millisecondsSinceEpoch},
            where: 'collection_id = ? AND card_id = ? AND language = ? AND variant = ?',
            whereArgs: key,
          );
        }
        return _dropNotes(txn);
      });

  /// Sets the quantity of an owned row; 0 or less removes it ([removeCard]).
  Future<Map<String, String>> setQuantity(int ownedId, int quantity) async {
    if (quantity <= 0) {
      return removeCard(ownedId);
    } else {
      await _db.update(
        'owned_cards',
        {'quantity': quantity},
        where: 'id = ?',
        whereArgs: [ownedId],
      );
      return const {};
    }
  }

  /// Removes an owned row. Its card's note goes with the last one in any
  /// collection (user, 0.47.2) and is returned, by card key, for [restoreCard].
  Future<Map<String, String>> removeCard(int ownedId) => _db.transaction((txn) async {
    await txn.delete('owned_cards', where: 'id = ?', whereArgs: [ownedId]);
    return _dropNotes(txn);
  });

  /// Deletes and returns the notes of cards no longer owned, by card key.
  static Future<Map<String, String>> _dropNotes(DatabaseExecutor txn) async {
    final rows = await txn.rawQuery(orphanNotesSql('SELECT *'));
    if (rows.isNotEmpty) await txn.execute(orphanNotesSql('DELETE'));
    return {for (final r in rows) r['card_key'] as String: r['note'] as String};
  }

  /// A note written since stays.
  static Future<void> _putNotesBack(DatabaseExecutor txn, Map<String, String> notes) async {
    for (final e in notes.entries) {
      await txn.insert('card_notes', {'card_key': e.key, 'note': e.value}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  /// Puts a removed card back exactly as it was (same id, quantity and date
  /// added): the Undo after a removal. If the same print and variant was
  /// added again meanwhile, the copies are added to that row instead. [notes]:
  /// what the removals returned.
  Future<void> restoreCard(OwnedCard card, {Map<String, String> notes = const {}}) => _db.transaction((txn) async {
    if (notes[card.ref.key] case final note?) await _putNotesBack(txn, {card.ref.key: note});
    final updated = await txn.rawUpdate(
      'UPDATE owned_cards SET quantity = quantity + ? '
      'WHERE collection_id = ? AND card_id = ? AND language = ? AND variant = ?',
      [card.quantity, card.collectionId, card.ref.cardId, card.ref.language.name, card.variant.id],
    );
    if (updated > 0) return;
    await txn.insert('owned_cards', {
      'id': card.id,
      'collection_id': card.collectionId,
      'card_id': card.ref.cardId,
      'language': card.ref.language.name,
      'variant': card.variant.id,
      'quantity': card.quantity,
      'name': card.ref.name,
      'local_id': card.ref.localId,
      'set_id': card.ref.effectiveSetId,
      'set_name': card.setName,
      'set_official_count': card.setOfficialCount,
      'rarity': card.rarity,
      'image_base': card.ref.imageBase,
      'added_at': card.addedAt.millisecondsSinceEpoch,
      'last_added_at': card.lastAddedAt.millisecondsSinceEpoch,
    });
  });

  // ---- Move and copy between collections ----

  /// Moves (or with [copy], copies) owned rows to collection [targetId].
  /// [items]: owned row id and how many copies, null for all of them. A
  /// print and variant the target already has gets the copies added, like
  /// [addCard]; a new row keeps the card's date added. Rows already in
  /// [targetId] are left alone. Returns what [undoTransfer] needs.
  Future<TransferUndo> transferCards(
    List<(int, int?)> items,
    int targetId, {
    required bool copy,
  }) => _db.transaction((txn) async {
    final before = <String, Map<String, Object?>?>{};
    var copies = 0;

    /// The row of this print and variant in [collectionId], remembered as it
    /// was before the first change.
    Future<Map<String, Object?>?> rowAt(int collectionId, Map<String, Object?> card) async {
      final key = [collectionId, card['card_id'], card['language'], card['variant']];
      final rows = await txn.query(
        'owned_cards',
        where: 'collection_id = ? AND card_id = ? AND language = ? AND variant = ?',
        whereArgs: key,
      );
      before.putIfAbsent(key.join('\u0000'), () => rows.firstOrNull);
      return rows.firstOrNull;
    }

    for (final (id, wanted) in items) {
      final found = await txn.query('owned_cards', where: 'id = ?', whereArgs: [id]);
      final row = found.firstOrNull;
      if (row == null || row['collection_id'] == targetId) continue;
      final have = row['quantity'] as int;
      final n = (wanted ?? have).clamp(0, have);
      if (n == 0) continue;
      await rowAt(row['collection_id'] as int, row);
      final there = await rowAt(targetId, row);
      if (there != null) {
        await txn.update(
          'owned_cards',
          {
            'quantity': (there['quantity'] as int) + n,
            // Moving is not adding: the later of the two.
            'last_added_at': math.max(there['last_added_at'] as int, row['last_added_at'] as int),
          },
          where: 'id = ?',
          whereArgs: [there['id']],
        );
      } else {
        await txn.insert('owned_cards', {
          ...row,
          'collection_id': targetId,
          'quantity': n,
        }..remove('id'));
      }
      if (!copy) {
        if (n == have) {
          await txn.delete('owned_cards', where: 'id = ?', whereArgs: [id]);
        } else {
          await txn.update('owned_cards', {'quantity': have - n}, where: 'id = ?', whereArgs: [id]);
        }
      }
      copies += n;
    }
    return TransferUndo._(before, copies);
  });

  /// Puts every row [transferCards] touched back as it was, in both
  /// collections. Changes made to those rows since are lost with it.
  Future<void> undoTransfer(TransferUndo undo) => _db.transaction((txn) async {
    for (final MapEntry(:key, :value) in undo._before.entries) {
      await txn.delete(
        'owned_cards',
        where: 'collection_id = ? AND card_id = ? AND language = ? AND variant = ?',
        whereArgs: _transferKey(key),
      );
      if (value == null) continue;
      // Same id when it is still free, so an open card view stays on it.
      final put = await txn.insert(
        'owned_cards',
        value,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      if (put == 0) await txn.insert('owned_cards', {...value}..remove('id'));
    }
  });

  static List<Object?> _transferKey(String key) {
    final [collection, card, language, variant] = key.split('\u0000');
    return [int.parse(collection), card, language, variant];
  }

  // ---- Backup ----

  /// Everything the user owns, as backup JSON (see backup.dart for format).
  /// [only]: just the collections with these ids.
  Future<Map<String, Object?>> exportBackup({Set<int>? only}) async {
    final everyCol = await _db.query('collections', orderBy: 'position, created_at, id');
    final cols = [
      for (final c in everyCol)
        if (only == null || only.contains(c['id'])) c,
    ];
    final partial = cols.length < everyCol.length;
    final ids = {for (final c in cols) c['id']};
    final cards = [
      for (final o in await _db.query('owned_cards', orderBy: 'collection_id, id'))
        if (ids.contains(o['collection_id'])) o,
    ];
    final values = {for (final c in cols) c['id']: await exportValueHistory(_db, c['id'] as int)};
    final keys = {for (final o in cards) '${o['language']}:${o['card_id']}'};
    return {
      'format': backupFormat,
      'version': backupVersion,
      'exportedAt': _now().toUtc().toIso8601String(),
      'prices': await exportPriceData(
        _db,
        cardKeys: partial ? keys : null,
      ),
      'notes': {
        for (final r in await _db.query('card_notes', orderBy: 'card_key'))
          if (!partial || keys.contains(r['card_key'])) r['card_key']: r['note'],
      },
      'collections': [
        for (final c in cols)
          {
            'name': c['name'],
            'createdAt': c['created_at'],
            'view': c['view_mode'],
            'sort': c['sort_mode'],
            'binderLayout': c['binder_layout'],
            'display': Display.decode(c['display'] as String?).toJson(),
            'valueHistory': values[c['id']],
            'cards': [
              for (final o in cards.where((o) => o['collection_id'] == c['id']))
                {for (final k in _cardColumns) k: o[k]},
            ],
          },
      ],
    };
  }

  /// Restores the collections in [backup]. One the phone already has (same
  /// name, case-insensitive) is replaced: its cards, view settings and value
  /// history, not its place in the list. Other collections stay as they are.
  /// All-or-nothing: one transaction.
  Future<void> importBackup(Map<String, Object?> backup) async {
    final cols = validateBackup(backup);
    await _db.transaction((txn) async {
      // Lists, because names need not be unique: two with the same name in the
      // file must not replace each other.
      final existing = <String, List<int>>{};
      for (final r in await txn.query('collections', orderBy: 'position, created_at, id')) {
        (existing[(r['name'] as String).toLowerCase()] ??= []).add(r['id'] as int);
      }
      for (final c in cols) {
        final name = (c['name'] as String).trim();
        final values = {
          'name': name,
          'created_at': (c['createdAt'] as num?)?.toInt() ?? _now().millisecondsSinceEpoch,
          'view_mode': GalleryView.fromName(c['view'] as String?).name,
          'sort_mode': CardSort.fromName(c['sort'] as String?).name,
          'binder_layout': BinderLayout.fromName(c['binderLayout'] as String?).name,
          // Files from before 0.39.0 have Minimize instead.
          'display': (c['minimized'] == true ? Display.minimized : Display.fromJson(c['display'])).encode(),
        };
        final same = existing[name.toLowerCase()] ?? const [];
        final int id;
        if (same.isEmpty) {
          id = await txn.insert('collections', {...values, 'position': await _nextPosition(txn)});
        } else {
          id = same.removeAt(0);
          await txn.update('collections', values, where: 'id = ?', whereArgs: [id]);
          for (final table in const ['owned_cards', 'value_history']) {
            await txn.delete(table, where: 'collection_id = ?', whereArgs: [id]);
          }
        }
        await importValueHistory(txn, id, c['valueHistory']);
        for (final o in (c['cards'] as List).cast<Map<String, Object?>>()) {
          final qty = (o['quantity'] as num).toInt();
          // A card listed twice (an edited file) keeps the higher quantity.
          final updated = await txn.rawUpdate(
            'UPDATE owned_cards SET quantity = MAX(quantity, ?) '
            'WHERE collection_id = ? AND card_id = ? AND language = ? AND variant = ?',
            [qty, id, o['card_id'], o['language'], o['variant']],
          );
          if (updated == 0) {
            await txn.insert('owned_cards', {
              for (final k in _cardColumns) k: o[k],
              'collection_id': id,
              'quantity': qty,
              // Not in files from before 0.47.4.
              'last_added_at': o['last_added_at'] is num ? o['last_added_at'] : o['added_at'],
            });
          }
        }
      }
      // The file's notes replace the phone's; the others stay.
      if (backup['notes'] case final Map<Object?, Object?> notes) {
        for (final e in notes.entries) {
          if (e.key case final String key) {
            if (e.value case final String note when note.trim().isNotEmpty) {
              await txn.insert('card_notes', {'card_key': key, 'note': note}, conflictAlgorithm: ConflictAlgorithm.replace);
            }
          }
        }
      }
      // Of cards the restored collections no longer have.
      await _dropNotes(txn);
      await importPriceData(txn, backup['prices']);
    });
  }

  // ---- Notes and sets ----

  /// The user's note on the card [cardKey], null without one.
  Future<String?> note(String cardKey) async {
    final rows = await _db.query('card_notes', where: 'card_key = ?', whereArgs: [cardKey]);
    return rows.firstOrNull?['note'] as String?;
  }

  /// Saves [note]; an empty one removes it.
  Future<void> saveNote(String cardKey, String note) async {
    final text = note.trim();
    if (text.isEmpty) {
      await _db.delete('card_notes', where: 'card_key = ?', whereArgs: [cardKey]);
    } else {
      await _db.insert('card_notes', {'card_key': cardKey, 'note': text}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// What the phone keeps of a set; null until TCGdex was asked.
  Future<SetInfo?> setInfo(String setId, CardLanguage language) async {
    final rows = await _db.query('card_sets', where: 'set_key = ?', whereArgs: ['${language.name}:$setId']);
    if (rows.isEmpty) return null;
    final r = rows.single;
    return SetInfo(
      series: r['series'] as String?,
      released: DateTime.tryParse(r['released'] as String? ?? ''),
      totalCount: r['total_count'] as int?,
    );
  }

  Future<void> saveSetInfo(String setId, CardLanguage language, SetInfo info) => _db.insert('card_sets', {
    'set_key': '${language.name}:$setId',
    'series': info.series,
    'released': info.released?.toIso8601String(),
    'total_count': info.totalCount,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  static const _cardColumns = [
    'card_id', 'language', 'variant', 'quantity', 'name', 'local_id', 'set_id',
    'set_name', 'set_official_count', 'rarity', 'image_base', 'added_at', 'last_added_at',
  ];

  @override
  Future<DateTime?> lastMiss(String cardKey) async {
    final rows = await _db.query(
      'image_misses',
      where: 'card_key = ?',
      whereArgs: [cardKey],
    );
    if (rows.isEmpty) return null;
    return DateTime.fromMillisecondsSinceEpoch(rows.first['checked_at'] as int);
  }

  @override
  Future<void> recordMiss(String cardKey) => _db.insert('image_misses', {
    'card_key': cardKey,
    'checked_at': _now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  OwnedCard _ownedFromRow(Map<String, Object?> r) => OwnedCard(
    id: r['id'] as int,
    collectionId: r['collection_id'] as int,
    ref: CardRef(
      cardId: r['card_id'] as String,
      language: CardLanguage.fromName(r['language'] as String),
      name: r['name'] as String,
      localId: r['local_id'] as String,
      setId: r['set_id'] as String?,
      imageBase: r['image_base'] as String?,
    ),
    variant: CardVariant.byId(r['variant'] as String),
    quantity: r['quantity'] as int,
    setName: r['set_name'] as String,
    setOfficialCount: r['set_official_count'] as int?,
    rarity: r['rarity'] as String?,
    addedAt: DateTime.fromMillisecondsSinceEpoch(r['added_at'] as int),
    lastAddedAt: DateTime.fromMillisecondsSinceEpoch(r['last_added_at'] as int),
  );
}

/// [cards] in the order [sort] asks for. Ties fall back to set and number.
/// [priceOf] (EUR or null) is needed for [CardSort.price]; unpriced cards go
/// last.
List<OwnedCard> sortCards(
  List<OwnedCard> cards,
  CardSort sort, {
  double? Function(OwnedCard)? priceOf,
}) {
  final list = [...cards];
  switch (sort) {
    case CardSort.setNumber:
      list.sort(compareOwned);
    case CardSort.name:
      list.sort((a, b) {
        final c = a.ref.name.toLowerCase().compareTo(b.ref.name.toLowerCase());
        return c != 0 ? c : compareOwned(a, b);
      });
    case CardSort.price:
      final price = {for (final c in list) c.id: priceOf?.call(c)};
      list.sort((a, b) {
        final pa = price[a.id], pb = price[b.id];
        final c = pa == null
            ? (pb == null ? 0 : 1)
            : (pb == null ? -1 : pb.compareTo(pa));
        return c != 0 ? c : compareOwned(a, b);
      });
  }
  return list;
}

/// Set id, then collector number in natural order (`2` < `10` < `TG01`),
/// then language and variant.
int compareOwned(OwnedCard a, OwnedCard b) {
  var c = (a.ref.setId ?? '').compareTo(b.ref.setId ?? '');
  if (c != 0) return c;
  c = compareCollectorNumbers(a.ref.localId, b.ref.localId);
  if (c != 0) return c;
  c = a.ref.language.index - b.ref.language.index;
  if (c != 0) return c;
  return a.variant.id.compareTo(b.variant.id);
}

/// Numbers before letters; numbers numerically.
int compareCollectorNumbers(String a, String b) {
  final ia = int.tryParse(a), ib = int.tryParse(b);
  if (ia != null && ib != null) return ia.compareTo(ib);
  if (ia != null) return -1;
  if (ib != null) return 1;
  return a.compareTo(b);
}
