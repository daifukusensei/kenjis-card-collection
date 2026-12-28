/// Backup file format: one JSON file with every collection, its
/// gallery settings and owned cards (catalog fields copied, so a restore
/// works offline). Catalog images are not included: they are fetched again from the card ids. The user's own photos are, under
/// `photos`. The app settings have a file of their own with the same
/// format and `settings` instead of `collections` (0.38.0); before, a file with
/// every collection carried them too.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Stays as it is whatever the app is called: old backups carry it.
const backupFormat = 'kenji-card-tracker-backup';
const backupVersion = 1;

/// The file is not a backup this app can read; [message] says why.
class BackupException implements Exception {
  BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _languages = {'en', 'ja'};

void _checkFormat(Map<String, Object?> backup) {
  if (backup['format'] != backupFormat) {
    throw BackupException('Not a backup file from this app.');
  }
  final version = backup['version'];
  if (version is! int || version > backupVersion) {
    throw BackupException(
      'Backup version $version is newer than this app understands ($backupVersion). Update the app.',
    );
  }
}

/// The app settings [settings] as a backup file of their own.
Map<String, Object?> settingsBackup(Map<String, String> settings, {required DateTime now}) => {
  'format': backupFormat,
  'version': backupVersion,
  'exportedAt': now.toUtc().toIso8601String(),
  'settings': settings,
};

/// The app settings in [backup]: a file of their own, or one with every
/// collection from before 0.38.0.
Map<String, String> settingsInBackup(Map<String, Object?> backup) {
  _checkFormat(backup);
  final settings = backup['settings'];
  final result = {
    if (settings is Map)
      for (final e in settings.entries)
        if (e.key is String && e.value is String) e.key as String: e.value as String,
  };
  if (result.isEmpty) throw BackupException('This backup has no app settings.');
  return result;
}

/// Checks [backup] before anything is written and returns its collections.
List<Map<String, Object?>> validateBackup(Map<String, Object?> backup) {
  _checkFormat(backup);
  final cols = backup['collections'];
  if (cols == null && backup['settings'] is Map) throw BackupException('This backup has app settings, no collections.');
  if (cols is! List) throw BackupException('Backup has no collections list.');
  for (final (i, c) in cols.indexed) {
    if (c is! Map || c['name'] is! String || (c['name'] as String).trim().isEmpty) {
      throw BackupException('Collection ${i + 1} has no name.');
    }
    final cards = c['cards'];
    if (cards is! List) throw BackupException('Collection "${c['name']}" has no cards list.');
    for (final o in cards) {
      if (o is! Map ||
          o['card_id'] is! String ||
          !_languages.contains(o['language']) ||
          o['variant'] is! String ||
          o['quantity'] is! num ||
          (o['quantity'] as num) < 1 ||
          o['name'] is! String ||
          o['local_id'] is! String ||
          o['set_name'] is! String ||
          o['added_at'] is! num) {
        throw BackupException('A card in "${c['name']}" is incomplete: $o');
      }
    }
  }
  return cols.cast<Map<String, Object?>>();
}

/// The card keys (`CardRef.key`) in a backup's [collections].
Set<String> backupCardKeys(List<Map<String, Object?>> collections) => {
  for (final c in collections)
    for (final o in (c['cards'] as List).cast<Map<String, Object?>>()) '${o['language']}:${o['card_id']}',
};

Map<String, String> encodePhotos(Map<String, Uint8List> photos) => {
  for (final e in photos.entries) e.key: base64Encode(e.value),
};

/// The photos of the cards in [keys] from a backup's `photos`. Missing in
/// older files; damaged ones are skipped rather than refusing the file.
Map<String, Uint8List> decodePhotos(Object? photos, Set<String> keys) {
  if (photos is! Map) return {};
  final result = <String, Uint8List>{};
  for (final e in photos.entries) {
    if (!keys.contains(e.key) || e.value is! String) continue;
    try {
      final bytes = base64Decode(e.value as String);
      if (bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8) result[e.key as String] = bytes;
    } on FormatException {
      continue;
    }
  }
  return result;
}
