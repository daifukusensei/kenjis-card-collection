import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app_info.dart';
import 'settings/app_settings.dart';
import 'ui/home_screen.dart';
import 'ui/tour/tour_host.dart';
import 'ui/widgets/messages.dart';

/// Used before Android 12, where the system offers no wallpaper colours.
const fallbackSeed = Colors.red;

/// Root widget. Follows the device theme everywhere (user rule): Material You
/// colours from the wallpaper and the system light/dark setting, unless
/// Settings › Theme picks light or dark.
class CardTrackerApp extends ConsumerWidget {
  const CardTrackerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // Material 3's small top app bar is 64 dp (Flutter's default 56):
        // room under a two-line title (user, 0.26.12: the value line sat
        // too close to the content).
        const appBar = AppBarTheme(toolbarHeight: toolbarHeight);
        final light = ThemeData(
          appBarTheme: appBar,
          colorScheme:
              lightDynamic?.harmonized() ??
              ColorScheme.fromSeed(seedColor: fallbackSeed),
        );
        final dark = ThemeData(
          appBarTheme: appBar,
          colorScheme:
              darkDynamic?.harmonized() ??
              ColorScheme.fromSeed(
                seedColor: fallbackSeed,
                brightness: Brightness.dark,
              ),
        );
        return AppDarkTheme(
          data: dark,
          child: MaterialApp(
            title: appName,
            debugShowCheckedModeBanner: false,
            themeMode: switch (ref.watch(settingsProvider.select((s) => s.themeMode))) {
              AppThemeMode.system => ThemeMode.system,
              AppThemeMode.light => ThemeMode.light,
              AppThemeMode.dark => ThemeMode.dark,
            },
            theme: light,
            darkTheme: dark,
            navigatorObservers: [ref.watch(popupWatcherProvider)],
            builder: (context, child) => TourHost(child: systemBarFit(context, MessageHost(child: child!))),
            home: const HomeScreen(),
          ),
        );
      },
    );
  }
}

/// Keeps the app clear of the navigation bar. Edge to edge
/// (Android 15) the app drew under the 3-button bar: on one side in landscape
/// (user, 0.6.0) and over the bottom of every view in portrait (user, 0.6.1).
/// So the system insets beside and below the app are kept free and filled
/// with the surface colour; in landscape the title bar also took a third of
/// the height, so it is compact there. The full-screen picture lays its own
/// colour over that surface ([behindSystemBars]).
Widget systemBarFit(BuildContext context, Widget child) {
  final theme = Theme.of(context);
  return ValueListenableBuilder(
    valueListenable: behindSystemBars,
    builder: (_, over, child) {
      final color = over == null ? theme.colorScheme.surface : Color.alphaBlend(over, theme.colorScheme.surface);
      return AnnotatedRegion(
        // No shade of Android's behind its three buttons: it follows the
        // phone's dark mode, not the app's, and goes in one frame when the
        // full-screen picture hides the bars (user, 0.35.0).
        value: SystemUiOverlayStyle(
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarContrastEnforced: false,
          systemNavigationBarIconBrightness: ThemeData.estimateBrightnessForColor(color) == Brightness.dark
              ? Brightness.light
              : Brightness.dark,
        ),
        child: ColoredBox(color: color, child: child),
      );
    },
    child: SafeArea(
      top: false,
      child: child,
    ),
  );
}

/// What the full-screen picture lays over the surface behind Android's
/// navigation bar, as opaque as its page has faded in; null without it.
/// Android's shade there goes and comes back in one frame: over the plain
/// surface the strip flashed as the bars hid (0.33.0, on the phone).
final behindSystemBars = ValueNotifier<Color?>(null);

/// App bar height, in portrait and landscape: Material 3's small top app bar,
/// with room for the value line, and as tall as the bottom bar (user, 0.35.0:
/// landscape had a compact one of 44).
const toolbarHeight = 64.0;

/// The device's dark theme, for screens that always sit on black (camera,
/// full-screen viewer): in light mode they would otherwise get dark-on-black
/// controls.
class AppDarkTheme extends InheritedWidget {
  const AppDarkTheme({super.key, required this.data, required super.child});

  final ThemeData data;

  /// Keeps the surrounding app bar size.
  /// [always] false: only when the app is dark anyway; in a light app the
  /// screen is light too (user, 0.19.7: cover flow and full-screen picture
  /// follow Settings › Theme; the camera stays dark).
  static Widget wrap(BuildContext context, Widget child, {bool always = true}) {
    if (!always && Theme.of(context).brightness == Brightness.light) return child;
    final dark =
        context.dependOnInheritedWidgetOfExactType<AppDarkTheme>()?.data ??
        ThemeData(brightness: Brightness.dark, colorSchemeSeed: fallbackSeed);
    final outer = Theme.of(context).appBarTheme;
    return Theme(
      data: dark.copyWith(
        appBarTheme: dark.appBarTheme.copyWith(
          toolbarHeight: outer.toolbarHeight,
        ),
      ),
      child: child,
    );
  }

  @override
  bool updateShouldNotify(AppDarkTheme old) => old.data != data;
}
