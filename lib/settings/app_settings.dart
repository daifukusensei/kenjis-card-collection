import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../data/models.dart';

/// User settings (P4).
class AppSettings {
  const AppSettings({
    this.defaultView = GalleryView.grid,
    this.currency = autoCurrency,
    this.confirmAddMove = false,
    this.confirmRemove = false,
    this.offerUndo = true,
    this.collapsedSections = const {},
    this.sectionOrder = const [],
    this.hiddenSections = const {},
    this.priceHistoryTab = false,
    this.themeMode = AppThemeMode.system,
  });

  /// [currency] value meaning "the phone's region currency".
  static const autoCurrency = 'auto';

  /// View given to new collections.
  final GalleryView defaultView;

  /// Display currency code (`CAD`), or [autoCurrency].
  final String currency;

  /// Ask once more after the dialog ("Add 2 × Pikachu to Binder?") before
  /// cards are added, moved or copied. Off by default. One setting for all
  /// three (user, 0.38.0; adding and moving had their own since 0.18.8).
  final bool confirmAddMove;

  /// Ask before a card, photo or collection is removed. Off by default:
  /// removal offers Undo unless [offerUndo] is off too (user 0.7.0).
  final bool confirmRemove;

  /// Show Undo after adding, moving, copying and removing (user, 0.38.0: one
  /// switch). Off: removals are final and say nothing; the others' messages
  /// have no Undo.
  final bool offerUndo;

  /// Card page sections the user folded ([CardSection] names); all open by
  /// default, kept across launches (user, 0.18.8).
  final Set<String> collapsedSections;

  /// Card page section names in the user's order (dragged in the Edit
  /// sections sheet); empty: the default order. Names not listed go
  /// last.
  final List<String> sectionOrder;

  /// Card page sections the user hid, on every card and the scan result;
  /// a section added to the app later shows.
  final Set<String> hiddenSections;

  /// The card page's Price section shows "Since you added it" rather than
  /// "Market, last 30 days": the last tab picked, kept (user, 0.19.6).
  final bool priceHistoryTab;

  /// Light, dark or the phone's setting (default; user, 0.19.6).
  final AppThemeMode themeMode;

  AppSettings copyWith({
    GalleryView? defaultView,
    String? currency,
    bool? confirmAddMove,
    bool? confirmRemove,
    bool? offerUndo,
    Set<String>? collapsedSections,
    List<String>? sectionOrder,
    Set<String>? hiddenSections,
    bool? priceHistoryTab,
    AppThemeMode? themeMode,
  }) => AppSettings(
    defaultView: defaultView ?? this.defaultView,
    currency: currency ?? this.currency,
    confirmAddMove: confirmAddMove ?? this.confirmAddMove,
    confirmRemove: confirmRemove ?? this.confirmRemove,
    offerUndo: offerUndo ?? this.offerUndo,
    collapsedSections: collapsedSections ?? this.collapsedSections,
    sectionOrder: sectionOrder ?? this.sectionOrder,
    hiddenSections: hiddenSections ?? this.hiddenSections,
    priceHistoryTab: priceHistoryTab ?? this.priceHistoryTab,
    themeMode: themeMode ?? this.themeMode,
  );

  Map<String, String> toMap() => {
    'defaultView': defaultView.name,
    'currency': currency,
    'confirmAddMove': '$confirmAddMove',
    'confirmRemove': '$confirmRemove',
    'undo': '$offerUndo',
    'collapsedSections': (collapsedSections.toList()..sort()).join(','),
    'sectionOrder': sectionOrder.join(','),
    'hiddenSections': (hiddenSections.toList()..sort()).join(','),
    'priceHistoryTab': '$priceHistoryTab',
    'themeMode': themeMode.name,
  };

  factory AppSettings.fromMap(Map<String, String> m) => AppSettings(
    defaultView: GalleryView.fromName(m['defaultView']),
    currency: m['currency'] ?? autoCurrency,
    // New keys, as the rows (and backups) of before 0.38.0 stay: without
    // them, on if adding or moving asked, and Undo off only if all three were.
    confirmAddMove: (m['confirmAddMove'] ?? '${m['confirmAdd'] == 'true' || m['confirmMove'] == 'true'}') == 'true',
    confirmRemove: m['confirmRemove'] == 'true',
    offerUndo: m.containsKey('undo')
        ? m['undo'] != 'false'
        // Before 0.18.8 moves followed the removal Undo.
        : [m['undoAdd'], m['undoMove'] ?? m['offerUndo'], m['offerUndo']].any((v) => v != 'false'),
    collapsedSections: {...?m['collapsedSections']?.split(',').where((s) => s.isNotEmpty)},
    sectionOrder: [...?m['sectionOrder']?.split(',').where((s) => s.isNotEmpty)],
    hiddenSections: {...?m['hiddenSections']?.split(',').where((s) => s.isNotEmpty)},
    priceHistoryTab: m['priceHistoryTab'] == 'true',
    themeMode: AppThemeMode.values.where((t) => t.name == m['themeMode']).firstOrNull ?? AppThemeMode.system,
  );
}

/// The app's light or dark look. [system] follows the phone, as before 0.19.6.
enum AppThemeMode {
  system('Same as phone'),
  light('Light'),
  dark('Dark');

  const AppThemeMode(this.label);

  final String label;
}

/// Settings in the `settings` table (schema v3).
class SettingsRepository {
  SettingsRepository(this._db);

  final Database _db;

  Future<AppSettings> load() async {
    final rows = await _db.query('settings');
    return AppSettings.fromMap({
      for (final r in rows) r['key'] as String: r['value'] as String,
    });
  }

  /// The first-run tour ([Tour.encode]), apart from [AppSettings]: a settings
  /// backup neither has it nor changes it. Null: never started.
  Future<String?> loadTour() async =>
      (await _db.query('settings', where: 'key = ?', whereArgs: [_tourKey])).firstOrNull?['value'] as String?;

  Future<void> saveTour(String tour) =>
      _db.insert('settings', {'key': _tourKey, 'value': tour}, conflictAlgorithm: ConflictAlgorithm.replace);

  static const _tourKey = 'tour';

  Future<void> save(AppSettings s) => _db.transaction((txn) async {
    for (final e in s.toMap().entries) {
      await txn.insert(
        'settings',
        {'key': e.key, 'value': e.value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  });
}

/// Loaded in `main` before the first frame; overridden there and in tests.
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => throw UnimplementedError('override in main'),
);
final initialSettingsProvider = Provider<AppSettings>((ref) => const AppSettings());

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(initialSettingsProvider);

  Future<void> update(AppSettings next) async {
    state = next;
    await ref.read(settingsRepositoryProvider).save(next);
  }
}
