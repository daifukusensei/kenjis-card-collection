import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../catalog/catalog_models.dart';

import 'price_models.dart';

/// Stored prices, price history, collection value history and exchange rates
/// (schema v4). Amounts are EUR.
class PriceRepository {
  PriceRepository(this._db, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;

  /// Latest prices for [cardKeys] (a key with no row is missing; a row with no
  /// prices maps to null). Unknown keys are left out.
  Future<Map<String, CardPrices?>> latest(Iterable<String> cardKeys) async {
    final keys = cardKeys.toSet().toList();
    final out = <String, CardPrices?>{};
    // SQLite caps bound variables; 500 per query is safe everywhere.
    for (var i = 0; i < keys.length; i += 500) {
      final chunk = keys.sublist(i, (i + 500).clamp(0, keys.length));
      final rows = await _db.query(
        'card_prices',
        where: 'card_key IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final r in rows) {
        final p = _fromRow(r);
        out[r['card_key'] as String] = p.isEmpty ? null : p;
      }
    }
    return out;
  }

  /// When each of [cardKeys] was last checked; missing keys were never.
  Future<Map<String, DateTime>> checkedAt(Iterable<String> cardKeys) async {
    final keys = cardKeys.toSet().toList();
    final out = <String, DateTime>{};
    for (var i = 0; i < keys.length; i += 500) {
      final chunk = keys.sublist(i, (i + 500).clamp(0, keys.length));
      final rows = await _db.query(
        'card_prices',
        columns: ['card_key', 'checked_at'],
        where: 'card_key IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final r in rows) {
        out[r['card_key'] as String] = DateTime.fromMillisecondsSinceEpoch(
          r['checked_at'] as int,
        );
      }
    }
    return out;
  }

  /// Keeps [card]'s illustrator and game text on the phone (schema v8).
  Future<void> saveDetails(CatalogCard card) => _db.insert('card_details', {
    'card_key': card.ref.key,
    'illustrator': card.illustrator,
    'text_json': card.text == null ? null : jsonEncode(card.text!.toJson()),
    'variants': card.variants.map((v) => v.id).join(','),
    'updated_at': _now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The kept details of [cardKeys]; keys never saved are left out.
  Future<Map<String, CardDetails>> details(Iterable<String> cardKeys) async {
    final keys = cardKeys.toSet().toList();
    final out = <String, CardDetails>{};
    for (var i = 0; i < keys.length; i += 500) {
      final chunk = keys.sublist(i, (i + 500).clamp(0, keys.length));
      final rows = await _db.query(
        'card_details',
        where: 'card_key IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final r in rows) {
        CardText? text;
        try {
          final j = r['text_json'] as String?;
          text = j == null ? null : CardText.fromJson((jsonDecode(j) as Map).cast<String, Object?>());
        } on Object {
          text = null; // a bad row only loses its text
        }
        final ids = r['variants'] as String?;
        out[r['card_key'] as String] = (
          illustrator: r['illustrator'] as String?,
          text: text,
          variants: ids == null || ids.isEmpty ? null : [for (final id in ids.split(',')) CardVariant.byId(id)],
        );
      }
    }
    return out;
  }

  /// Stores the latest [prices] for [cardKey] (null: TCGdex has none) and,
  /// when there are prices, today's history point.
  Future<void> save(String cardKey, CardPrices? prices) async {
    final now = _now();
    await _db.transaction((txn) async {
      await txn.insert('card_prices', {
        'card_key': cardKey,
        'checked_at': now.millisecondsSinceEpoch,
        'trend': prices?.trend,
        'avg1': prices?.avg1,
        'avg7': prices?.avg7,
        'avg30': prices?.avg30,
        'low': prices?.low,
        'trend_holo': prices?.trendHolo,
        'avg1_holo': prices?.avg1Holo,
        'avg7_holo': prices?.avg7Holo,
        'avg30_holo': prices?.avg30Holo,
        'low_holo': prices?.lowHolo,
        'source_updated': prices?.updated?.millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (prices != null) {
        await txn.insert('price_history', {
          'card_key': cardKey,
          'day': dayKey(now),
          'trend': prices.trend ?? prices.avg30,
          'trend_holo': prices.trendHolo ?? prices.avg30Holo,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  /// Daily history of [cardKey], oldest first.
  Future<List<PricePoint>> history(String cardKey) async {
    final rows = await _db.query(
      'price_history',
      where: 'card_key = ?',
      whereArgs: [cardKey],
      orderBy: 'day',
    );
    return [
      for (final r in rows)
        PricePoint(
          parseDay(r['day'] as String),
          (r['trend'] as num?)?.toDouble(),
          (r['trend_holo'] as num?)?.toDouble(),
        ),
    ];
  }

  /// Today's value of a collection (replaces an earlier one from today).
  Future<void> saveValue(int collectionId, double eur) => _db.insert(
    'value_history',
    {'collection_id': collectionId, 'day': dayKey(_now()), 'value_eur': eur},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  Future<List<ValuePoint>> valueHistory(int collectionId) async {
    final rows = await _db.query(
      'value_history',
      where: 'collection_id = ?',
      whereArgs: [collectionId],
      orderBy: 'day',
    );
    return [
      for (final r in rows)
        ValuePoint(
          parseDay(r['day'] as String),
          (r['value_eur'] as num).toDouble(),
        ),
    ];
  }

  Future<void> saveRates(FxRates rates) async {
    final now = _now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      for (final e in rates.perEur.entries) {
        await txn.insert('fx_rates', {
          'day': dayKey(rates.day),
          'currency': e.key,
          'per_eur': e.value,
          'fetched_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  /// When rates were last fetched; null if never.
  Future<DateTime?> ratesFetchedAt() async {
    final r = await _db.rawQuery('SELECT MAX(fetched_at) AS t FROM fx_rates');
    final t = r.first['t'] as int?;
    return t == null ? null : DateTime.fromMillisecondsSinceEpoch(t);
  }

  /// Every stored day of rates, oldest first.
  Future<List<FxRates>> rateHistory() async {
    final rows = await _db.query('fx_rates', orderBy: 'day');
    final byDay = <String, Map<String, double>>{};
    for (final r in rows) {
      (byDay[r['day'] as String] ??= {})[r['currency'] as String] =
          (r['per_eur'] as num).toDouble();
    }
    return [for (final e in byDay.entries) FxRates(parseDay(e.key), e.value)];
  }

  CardPrices _fromRow(Map<String, Object?> r) {
    double? d(String k) => (r[k] as num?)?.toDouble();
    final u = r['source_updated'] as int?;
    return CardPrices(
      trend: d('trend'),
      avg1: d('avg1'),
      avg7: d('avg7'),
      avg30: d('avg30'),
      low: d('low'),
      trendHolo: d('trend_holo'),
      avg1Holo: d('avg1_holo'),
      avg7Holo: d('avg7_holo'),
      avg30Holo: d('avg30_holo'),
      lowHolo: d('low_holo'),
      updated: u == null ? null : DateTime.fromMillisecondsSinceEpoch(u),
    );
  }
}

// ---- Backup (prices added in 0.5.2) ----
// Compact rows (arrays) keep the file small: ~150 cards × 365 days is about
// 55k history rows a year.

/// Prices, history and rates for the backup file's `prices` section.
/// [cardKeys]: only these cards' prices (a backup of some collections).
Future<Map<String, Object?>> exportPriceData(DatabaseExecutor db, {Set<String>? cardKeys}) async {
  bool wanted(Map<String, Object?> r) => cardKeys == null || cardKeys.contains(r['card_key']);
  final latest = await db.query('card_prices', orderBy: 'card_key');
  final history = await db.query('price_history', orderBy: 'card_key, day');
  final rates = await db.query('fx_rates', orderBy: 'day, currency');
  return {
    'latest': [
      for (final r in latest)
        if (wanted(r)) [for (final c in _latestColumns) r[c]],
    ],
    'history': [
      for (final r in history)
        if (wanted(r)) [r['card_key'], r['day'], r['trend'], r['trend_holo']],
    ],
    'rates': [
      for (final r in rates)
        [r['day'], r['currency'], r['per_eur'], r['fetched_at']],
    ],
  };
}

const _latestColumns = [
  'card_key',
  'checked_at',
  'trend',
  'avg7',
  'avg30',
  'low',
  'trend_holo',
  'avg7_holo',
  'avg30_holo',
  'low_holo',
  'source_updated',
];

/// Restores a backup's `prices` section. What the phone already has wins for
/// history and rates (same day, same card); the newer latest price wins.
/// Malformed rows are skipped: prices are secondary to the collection.
Future<void> importPriceData(DatabaseExecutor db, Object? data) async {
  if (data is! Map) return;
  final history = data['history'],
      latest = data['latest'],
      rates = data['rates'];
  // One batch: a row-by-row insert crosses the platform channel per row.
  final batch = db.batch();
  if (history is List) {
    for (final r in history) {
      if (r is List &&
          r.length == 4 &&
          r[0] is String &&
          _isDay(r[1]) &&
          _isNum(r[2]) &&
          _isNum(r[3])) {
        batch.insert('price_history', {
          'card_key': r[0],
          'day': r[1],
          'trend': r[2],
          'trend_holo': r[3],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }
  if (rates is List) {
    for (final r in rates) {
      if (r is List &&
          r.length == 4 &&
          _isDay(r[0]) &&
          r[1] is String &&
          r[2] is num &&
          r[3] is int) {
        batch.insert('fx_rates', {
          'day': r[0],
          'currency': r[1],
          'per_eur': r[2],
          'fetched_at': r[3],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }
  if (latest is List) {
    final mine = {
      for (final r in await db.query(
        'card_prices',
        columns: ['card_key', 'checked_at'],
      ))
        r['card_key'] as String: r['checked_at'] as int,
    };
    for (final r in latest) {
      if (r is! List ||
          r.length != _latestColumns.length ||
          r[0] is! String ||
          r[1] is! int) {
        continue;
      }
      if (!r.skip(2).every(_isNum)) continue;
      if ((mine[r[0]] ?? -1) >= (r[1] as int)) continue;
      batch.insert('card_prices', {
        for (final (i, c) in _latestColumns.indexed) c: r[i],
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
  await batch.commit(noResult: true);
}

/// A collection's value history for its backup entry: `[day, eur]` rows.
Future<List<List<Object?>>> exportValueHistory(
  DatabaseExecutor db,
  int collectionId,
) async => [
  for (final r in await db.query(
    'value_history',
    where: 'collection_id = ?',
    whereArgs: [collectionId],
    orderBy: 'day',
  ))
    [r['day'], r['value_eur']],
];

/// Restores [rows] for [collectionId]; days the phone already has are kept.
Future<void> importValueHistory(
  DatabaseExecutor db,
  int collectionId,
  Object? rows,
) async {
  if (rows is! List) return;
  final batch = db.batch();
  for (final r in rows) {
    if (r is List && r.length == 2 && _isDay(r[0]) && r[1] is num) {
      batch.insert('value_history', {
        'collection_id': collectionId,
        'day': r[0],
        'value_eur': r[1],
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }
  await batch.commit(noResult: true);
}

bool _isNum(Object? v) => v == null || v is num;
bool _isDay(Object? v) =>
    v is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v);
