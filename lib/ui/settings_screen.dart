import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app_info.dart';
import '../data/backup.dart';
import '../data/models.dart';
import '../data/name_order.dart';
import '../prices/price_providers.dart';
import '../providers.dart';
import '../settings/app_settings.dart';
import '../settings/backup_files.dart';
import 'home_screen.dart' show collectionStats;
import 'tour/tour.dart';
import 'widgets/messages.dart';
import 'widgets/pick_collections.dart';

/// Theme, default view, confirms and Undo, currency, and backup / restore of
/// collections and of these settings.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Appearance', style: text.titleSmall),
          ),
          // Light or dark regardless of the phone (user, 0.19.6); wallpaper
          // colours either way.
          ListTile(
            title: const Text('Theme'),
            trailing: DropdownButton<AppThemeMode>(
              key: const ValueKey('theme-mode'),
              value: settings.themeMode,
              onChanged: (v) {
                if (v != null) notifier.update(settings.copyWith(themeMode: v));
              },
              items: [
                // Same as phone first, then A–Z (user, 0.20.3).
                for (final t in [AppThemeMode.system, ...sortedByName(AppThemeMode.values.where((t) => t != AppThemeMode.system), (t) => t.label)])
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Cards and Collections', style: text.titleSmall),
          ),
          ListTile(
            title: const Text('Default view for new collections'),
            trailing: DropdownButton<GalleryView>(
              value: settings.defaultView,
              onChanged: (v) {
                if (v != null) notifier.update(settings.copyWith(defaultView: v));
              },
              items: [
                for (final v in sortedByName(GalleryView.values, (v) => v.label)) DropdownMenuItem(value: v, child: Text(v.label)),
              ],
            ),
          ),
          // Two confirms, one Undo for all (user, 0.38.0).
          SwitchListTile(
            title: const Text('Confirm before adding or moving'),
            subtitle: const Text('Copying too'),
            value: settings.confirmAddMove,
            onChanged: (v) => notifier.update(settings.copyWith(confirmAddMove: v)),
          ),
          SwitchListTile(
            title: const Text('Confirm before removing'),
            subtitle: const Text('Cards, photos and collections'),
            value: settings.confirmRemove,
            onChanged: (v) => notifier.update(settings.copyWith(confirmRemove: v)),
          ),
          SwitchListTile(
            title: const Text('Offer Undo'),
            subtitle: const Text('After adding, moving, copying or removing'),
            value: settings.offerUndo,
            onChanged: (v) => notifier.update(settings.copyWith(offerUndo: v)),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Prices', style: text.titleSmall),
          ),
          _CurrencyTile(settings: settings),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'Cardmarket trend prices from TCGdex (in euros), converted with the '
              'European Central Bank daily rates.',
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Backup', style: text.titleSmall),
          ),
          // Collections and app settings apart (user's pick B, 0.38.0).
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: const Text('Back up collections'),
            subtitle: const Text('Cards, price history and your own photos'),
            onTap: () => _export(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.restore),
            title: const Text('Restore collections'),
            onTap: () => _import(context, ref),
          ),
          const Divider(indent: 16, endIndent: 16),
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: const Text('Back up app settings'),
            // The card page's: section order, folded ones, last Price tab.
            subtitle: const Text('Everything configured on this page, plus your card page layout'),
            onTap: () => _exportSettings(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.restore),
            title: const Text('Restore app settings'),
            onTap: () => _importSettings(context, ref),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.tour_outlined),
            title: const Text('Repeat tour'),
            subtitle: const Text('Adding, viewing, moving and removing cards'),
            onTap: () async {
              final cols = await ref.read(collectionRepositoryProvider).collections();
              if (!context.mounted) return;
              ref.read(tourProvider.notifier).start(repeat: cols.isNotEmpty);
              Navigator.of(context).popUntil((r) => r.isFirst);
            },
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('About'),
            subtitle: const Text('Version $appVersion'),
            onTap: () => showAppAbout(context),
          ),
        ],
      ),
    );
  }

  /// What a backup holds comes before "backup" (user, 0.44.0): "all", the
  /// one collection's name ([only], also when there is just one), or how many when [some] were ticked.
  static String fileName(DateTime now, {String? only, int? some}) {
    // Characters that file systems refuse; then spaces (user, 0.44.1).
    final name = only?.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim().replaceAll(RegExp(r'\s+'), '-');
    return _backupName(name ?? (some == null ? 'all' : '$some-collections'), now);
  }

  static String settingsFileName(DateTime now) => _backupName('settings', now);

  /// The app's name first, without its apostrophe and spaces: some apps
  /// handle those badly in a file name.
  static String _backupName(String what, DateTime now) =>
      '${appName.replaceAll("'", '').replaceAll(' ', '-')}-$what-backup-${now.toIso8601String().substring(0, 10)}.json';

  /// Where a backup goes: true to share it, false to save it; null when
  /// cancelled.
  static Future<bool?> _askShare(BuildContext context, String title) => showDialog<bool>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final (share, icon, label) in const [
          (false, Icons.save_alt, 'Save to device'),
          (true, Icons.share, 'Share to Drive, email, another app…'),
        ])
          SimpleDialogOption(
            // 48 dp or more, as the collection list below.
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            onPressed: () => Navigator.pop(context, share),
            child: Row(children: [Icon(icon), const SizedBox(width: 16), Expanded(child: Text(label))]),
          ),
      ],
    ),
  );

  Future<void> _exportSettings(BuildContext context, WidgetRef ref) async {
    final messages = ref.read(messagesProvider.notifier);
    final files = ref.read(backupFilesProvider);
    final settings = ref.read(settingsProvider).toMap();
    final share = await _askShare(context, 'Back up app settings');
    if (share == null) return;
    try {
      final now = DateTime.now();
      final json = const JsonEncoder.withIndent(' ').convert(settingsBackup(settings, now: now));
      await _deliver(files, messages, settingsFileName(now), json, share: share);
    } catch (e) {
      messages.show('Backup failed: $e');
    }
  }

  static Future<void> _deliver(BackupFiles files, Messages messages, String name, String json, {required bool share}) async {
    if (share) {
      await files.share(name, json);
    } else if (await files.save(name, json)) {
      messages.show('Saved $name');
    }
  }

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final messages = ref.read(messagesProvider.notifier);
    final repo = ref.read(collectionRepositoryProvider);
    final files = ref.read(backupFilesProvider);
    final ownPhotos = ref.read(ownPhotosProvider);
    try {
      final cols = await repo.collections();
      if (cols.isEmpty) return messages.show('No collections to back up');
      if (!context.mounted) return;
      final share = await _askShare(context, 'Back up collections');
      if (share == null) return;
      var chosen = cols;
      if (cols.length > 1) {
        if (!context.mounted) return;
        final ticked = await pickCollections(
          context,
          title: 'Back up which collections?',
          action: share ? 'Share' : 'Save',
          collections: [for (final c in cols) (c.name, collectionStats(c))],
        );
        if (ticked == null) return;
        chosen = [
          for (final (i, c) in cols.indexed)
            if (ticked.contains(i)) c,
        ];
      }
      final backup = await repo.exportBackup(only: {for (final c in chosen) c.id});
      final keys = backupCardKeys((backup['collections'] as List).cast());
      final photos = {
        for (final e in ownPhotos.entries)
          if (keys.contains(e.key)) e.key: await e.value.readAsBytes(),
      };
      final json = const JsonEncoder.withIndent(' ').convert({
        ...backup,
        if (photos.isNotEmpty) 'photos': encodePhotos(photos),
      });
      final name = fileName(
        DateTime.now(),
        only: chosen.length == 1 ? chosen.single.name : null,
        some: chosen.length < cols.length ? chosen.length : null,
      );
      await _deliver(files, messages, name, json, share: share);
    } catch (e) {
      messages.show('Backup failed: $e');
    }
  }

  /// The same question for every restore (user, 0.9.4).
  Future<bool> _confirmRestore(BuildContext context, String what) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Are you sure?'),
        content: Text(what),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
        ],
      ),
    );
    return ok ?? false;
  }

  /// The backup file the user picks, as [read] returns it; null when
  /// cancelled or when it can't be used (the message says why).
  Future<T?> _pick<T>(WidgetRef ref, T Function(Map<String, Object?> backup) read) async {
    final messages = ref.read(messagesProvider.notifier);
    final String? text;
    try {
      text = await ref.read(backupFilesProvider).pick();
    } catch (e) {
      messages.show('Could not open the file: $e');
      return null;
    }
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, Object?>) throw BackupException('Not a backup file from this app.');
      return read(decoded);
    } on FormatException {
      messages.show('Not a backup file from this app.');
    } on BackupException catch (e) {
      messages.show(e.message);
    }
    return null;
  }

  Future<void> _importSettings(BuildContext context, WidgetRef ref) async {
    final messages = ref.read(messagesProvider.notifier);
    final notifier = ref.read(settingsProvider.notifier);
    final saved = await _pick(ref, settingsInBackup);
    if (saved == null || !context.mounted) return;
    if (!await _confirmRestore(context, 'Your app settings will be overwritten from the backup.')) return;
    try {
      await notifier.update(AppSettings.fromMap(saved));
      messages.show('Restored app settings');
    } catch (e) {
      messages.show('Restore failed: $e');
    }
  }

  /// Collections only, also from a file that has app settings (before 0.38.0).
  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final messages = ref.read(messagesProvider.notifier);
    final picked = await _pick(ref, (backup) => (backup, validateBackup(backup)));
    if (picked == null || !context.mounted) return;
    var (backup, cols) = picked;
    if (cols.isEmpty) return messages.show('This backup has no collections.');

    // The names come from the file: the phone may have no collections at all.
    if (cols.length > 1) {
      final ticked = await pickCollections(
        context,
        title: 'Restore which collections?',
        action: 'Next',
        collections: [for (final c in cols) ((c['name'] as String).trim(), _statsOf(c))],
      );
      if (ticked == null || !context.mounted) return;
      cols = [
        for (final (i, c) in cols.indexed)
          if (ticked.contains(i)) c,
      ];
      backup = {...backup, 'collections': cols};
    }

    if (!await _confirmRestore(
      context,
      'Any existing collection(s) of the same name(s) will be overwritten from the backup.',
    )) {
      return;
    }
    final ownPhotos = ref.read(ownPhotosProvider.notifier);
    final what = cols.length == 1 ? (cols.single['name'] as String).trim() : '${cols.length} collections';
    try {
      await ref.read(collectionRepositoryProvider).importBackup(backup);
      invalidateCollections(ref);
      ref.invalidate(collectionCardsProvider);
      ref.invalidate(cardNoteProvider);
    } catch (e) {
      messages.show('Restore failed, nothing changed: $e');
      return;
    }
    try {
      // Like the collections, the file's photos replace the phone's.
      for (final e in decodePhotos(backup['photos'], backupCardKeys(cols)).entries) {
        await ownPhotos.save(e.key, e.value);
      }
      messages.show('Restored $what');
    } catch (e) {
      messages.show('Restored $what, but not all photos: $e');
    }
  }
}

/// [collectionStats] of a collection in a (validated) backup file.
String _statsOf(Map<String, Object?> c) {
  var total = 0, japanese = 0;
  final cards = (c['cards'] as List).cast<Map<String, Object?>>();
  for (final o in cards) {
    final n = (o['quantity'] as num).toInt();
    total += n;
    if (o['language'] == 'ja') japanese += n;
  }
  return collectionStats(
    Collection(
      id: 0,
      name: '',
      createdAt: DateTime(0),
      distinctCards: cards.length,
      totalCards: total,
      japaneseCards: japanese,
    ),
  );
}

/// Display currency: the phone's region (default) or one the ECB lists.
class _CurrencyTile extends ConsumerWidget {
  const _CurrencyTile({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rates = ref.watch(rateHistoryProvider).value ?? const [];
    final region = localeCurrency(ref.watch(deviceLocaleProvider));
    final shown = ref.watch(moneyProvider).currency;
    final wanted = settings.currency == AppSettings.autoCurrency ? region : settings.currency;
    final codes = {
      'EUR',
      if (rates.isNotEmpty) ...rates.last.currencies,
      if (settings.currency != AppSettings.autoCurrency) settings.currency,
    }.toList()..sort();
    return ListTile(
      title: const Text('Currency'),
      // Only when it isn't the one picked (user, 0.38.1: redundant otherwise).
      subtitle: wanted == null || wanted == shown ? null : Text('Showing $shown until $wanted rates are downloaded'),
      trailing: DropdownButton<String>(
        value: settings.currency,
        onChanged: (v) {
          if (v != null) ref.read(settingsProvider.notifier).update(settings.copyWith(currency: v));
        },
        items: [
          DropdownMenuItem(
            value: AppSettings.autoCurrency,
            child: Text('Phone region${region == null ? '' : ' ($region)'}'),
          ),
          for (final c in codes) DropdownMenuItem(value: c, child: Text(c)),
        ],
      ),
    );
  }
}
