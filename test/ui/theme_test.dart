import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/data/app_database.dart';
import 'package:kenjis_card_collection/data/collection_repository.dart';
import 'package:kenjis_card_collection/providers.dart';
import 'package:kenjis_card_collection/settings/app_settings.dart';
import 'package:kenjis_card_collection/ui/home_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// User rule: the app follows the device theme (light/dark, system colours).
void main() {
  for (final brightness in Brightness.values) {
    testWidgets('follows system $brightness', (tester) async {
      sqfliteFfiInit();
      final db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
      addTearDown(db.close);
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(ProviderScope(
        overrides: [collectionRepositoryProvider.overrideWithValue(CollectionRepository(db))],
        child: const CardTrackerApp(),
      ));
      await tester.pumpAndSettle();
      final theme = Theme.of(tester.element(find.byType(HomeScreen)));
      expect(theme.brightness, brightness);
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.system);
    });
  }

  // Settings › Theme overrides the phone (user, 0.19.6).
  for (final (mode, want) in [(AppThemeMode.light, Brightness.light), (AppThemeMode.dark, Brightness.dark)]) {
    testWidgets('Theme $mode wins over the phone', (tester) async {
      sqfliteFfiInit();
      final db = await openAppDatabase(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
      addTearDown(db.close);
      final phone = want == Brightness.light ? Brightness.dark : Brightness.light;
      tester.platformDispatcher.platformBrightnessTestValue = phone;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          collectionRepositoryProvider.overrideWithValue(CollectionRepository(db)),
          initialSettingsProvider.overrideWithValue(AppSettings(themeMode: mode)),
        ],
        child: const CardTrackerApp(),
      ));
      await tester.pumpAndSettle();
      expect(Theme.of(tester.element(find.byType(HomeScreen))).brightness, want);
    });
  }

  test('theme and price tab are saved', () {
    const s = AppSettings(themeMode: AppThemeMode.dark, priceHistoryTab: true);
    final back = AppSettings.fromMap(s.toMap());
    expect(back.themeMode, AppThemeMode.dark);
    expect(back.priceHistoryTab, isTrue);
    expect(AppSettings.fromMap(const {}).themeMode, AppThemeMode.system, reason: 'follows the phone by default');
  });

  testWidgets('always-dark screens get the dark device theme', (tester) async {
    late ThemeData inner;
    await tester.pumpWidget(AppDarkTheme(
      data: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
      child: MaterialApp(
        home: Builder(
          builder: (context) => AppDarkTheme.wrap(
            context,
            Builder(builder: (context) {
              inner = Theme.of(context);
              return const SizedBox();
            }),
          ),
        ),
      ),
    ));
    expect(inner.brightness, Brightness.dark);
  });

  // User, 0.19.7: cover flow and the full-screen picture follow the theme;
  // the camera (always: true) stays dark.
  for (final always in [true, false]) {
    testWidgets('in a light app, wrap(always: $always)', (tester) async {
      late ThemeData inner;
      await tester.pumpWidget(AppDarkTheme(
        data: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
        child: MaterialApp(
          theme: ThemeData(colorSchemeSeed: Colors.teal),
          home: Builder(
            builder: (context) => AppDarkTheme.wrap(
              context,
              Builder(builder: (context) {
                inner = Theme.of(context);
                return const SizedBox();
              }),
              always: always,
            ),
          ),
        ),
      ));
      expect(inner.brightness, always ? Brightness.dark : Brightness.light);
    });
  }
}
